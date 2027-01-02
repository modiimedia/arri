package arriserver

import (
	"context"
	"net/http"
	"sync"
	"time"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

type bufferedInput struct {
	msg arri.ClientMessage
	// receives nil once the message is handed to core, or why it was rejected
	result chan *arri.Error
}

// The input side of one split call
type inputSequence struct {
	// the sequence number of the next message to hand to core
	nextSeq int64
	// the call has started, so its input can be handed to core
	isCallStarted bool
	isDraining    bool
	buffered      map[int64]bufferedInput
	// rejects the buffered input if the call never starts
	pendingTimer *time.Timer
}

// A core connection that spans many HTTP requests. Each call's output goes to the request that
// started it, and its input arrives in separate requests that may arrive in any order.
type logicalConnection struct {
	adapter *HttpAdapter
	// what GetConnectionIdentity returned for the request that opened it
	identity string
	conn     Connection

	mu          sync.Mutex
	goingAway   bool
	outputs     map[string]*callResponse
	inputs      map[string]*inputSequence
	endedReqIds map[string]bool
	// oldest first. req-ids can't be reused on a logical connection
	endedOrder    []string
	bufferedCount int
	idleTimer     *time.Timer
}

func newLogicalConnection(adapter *HttpAdapter, identity string, host TransportHost) *logicalConnection {
	l := &logicalConnection{
		adapter:     adapter,
		identity:    identity,
		outputs:     map[string]*callResponse{},
		inputs:      map[string]*inputSequence{},
		endedReqIds: map[string]bool{},
	}
	l.conn = host.OpenConnection(&logicalSink{l})
	l.conn.OnClose(func(event ConnectionCloseEvent) { l.cleanUp(event.Reason) })
	l.mu.Lock()
	l.scheduleIdleTimeoutLocked()
	l.mu.Unlock()
	return l
}

func (l *logicalConnection) isGoingAway() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.goingAway
}

type logicalSink struct {
	l *logicalConnection
}

// Sends a message from core to the request waiting on its call
func (s *logicalSink) Send(_ context.Context, msg arri.ServerMessage) error {
	l := s.l
	switch msg.(type) {
	case *arri.GoAwayMessage:
		l.mu.Lock()
		l.goingAway = true
		l.mu.Unlock()
		return nil
	case *arri.ConnectionStartMessage, *arri.HeartbeatMessage:
		// each output request sends its own heartbeats
		return nil
	}
	reqId := arri.ReqIdOf(msg)
	// an ERROR without a req-id is connection-level. HTTP has nowhere to put it.
	if reqId == "" {
		return nil
	}
	l.mu.Lock()
	output := l.outputs[reqId]
	l.mu.Unlock()
	if output == nil {
		return nil
	}
	// only this call waits for its client: each call has its own response. A failed write ends the
	// response, which cancels the call, rather than failing the whole connection.
	output.write(msg)
	return nil
}

func (s *logicalSink) Close(string) {}

func (l *logicalConnection) invoke(w http.ResponseWriter, r *http.Request, invocation *arri.InvocationMessage) {
	reqId := invocation.ReqId
	l.mu.Lock()
	if l.endedReqIds[reqId] {
		l.mu.Unlock()
		writeErrorResponse(w, arri.Errorf(arri.CodeProtocolError, "req-id %q was already used on this connection. Calls on a logical connection need a new req-id each time.", reqId))
		return
	}
	if _, exists := l.outputs[reqId]; exists {
		l.mu.Unlock()
		// core would reject this too, but its error would be routed to the call already using the id
		writeErrorResponse(w, arri.Errorf(arri.CodeProtocolError, "req-id %q is already in use on this connection", reqId))
		return
	}
	output := newCallResponse(w, l.adapter.heartbeatInterval)
	l.outputs[reqId] = output
	l.clearIdleTimerLocked()
	l.mu.Unlock()

	l.conn.Receive(invocation)
	l.mu.Lock()
	// the INVOCATION may have been rejected, in which case the call is already over
	isStarted := l.outputs[reqId] == output && !output.isDone()
	l.mu.Unlock()
	if isStarted {
		l.startInput(reqId)
	}

	abandonReason := output.wait(r)
	l.mu.Lock()
	if l.outputs[reqId] == output {
		delete(l.outputs, reqId)
	}
	l.markEndedLocked(reqId)
	l.endInputLocked(reqId, "the call has ended", arri.CodeNotFound)
	l.scheduleIdleTimeoutLocked()
	l.mu.Unlock()
	if abandonReason != "" {
		l.conn.Receive(&arri.CancelMessage{ReqId: reqId, Reason: abandonReason})
	}
}

// Cancellation skips the input queue: it shouldn't wait for input that may never arrive.
func (l *logicalConnection) cancel(msg *arri.CancelMessage) {
	reason := msg.Reason
	if reason == "" {
		reason = "cancelled by client"
	}
	l.mu.Lock()
	l.scheduleIdleTimeoutLocked()
	output := l.outputs[msg.ReqId]
	if output == nil {
		// input sent ahead of a call that hasn't started
		l.endInputLocked(msg.ReqId, reason, arri.CodeNotFound)
		l.markEndedLocked(msg.ReqId)
		l.mu.Unlock()
		return
	}
	l.mu.Unlock()
	// ends the output request, whose handler then sends the CANCEL to core
	output.abandon(reason)
}

// Queues an input message, and waits until it's handed to core or rejected
func (l *logicalConnection) input(msg arri.ClientMessage, seq int64) *arri.Error {
	reqId := arri.ReqIdOf(msg)
	l.mu.Lock()
	l.scheduleIdleTimeoutLocked()
	if l.endedReqIds[reqId] {
		l.mu.Unlock()
		return arri.Errorf(arri.CodeNotFound, "the call with req-id %q has ended", reqId)
	}
	queue := l.inputs[reqId]
	if queue == nil {
		queue = &inputSequence{buffered: map[int64]bufferedInput{}}
		created := queue
		created.pendingTimer = time.AfterFunc(l.adapter.pendingInputTimeout, func() {
			l.mu.Lock()
			defer l.mu.Unlock()
			if !created.isCallStarted && l.inputs[reqId] == created {
				l.endInputLocked(reqId, "no call with req-id \""+reqId+"\" was started on this connection", arri.CodeNotFound)
			}
		})
		l.inputs[reqId] = queue
	}
	if _, exists := queue.buffered[seq]; seq < queue.nextSeq || exists {
		l.mu.Unlock()
		return arri.Errorf(arri.CodeConflict, "%s %d was already received for req-id %q", SequenceHeader, seq, reqId)
	}
	if l.bufferedCount >= l.adapter.maxBufferedInputMessages {
		next := queue.nextSeq
		l.mu.Unlock()
		return arri.Errorf(arri.CodeRateLimited, "Too many input messages are waiting on earlier ones. Retry once %s %d for req-id %q has been sent.", SequenceHeader, next, reqId)
	}
	result := make(chan *arri.Error, 1)
	queue.buffered[seq] = bufferedInput{msg: msg, result: result}
	l.bufferedCount++
	l.mu.Unlock()
	l.drain(queue)
	return <-result
}

func (l *logicalConnection) markEndedLocked(reqId string) {
	if l.endedReqIds[reqId] {
		return
	}
	l.endedReqIds[reqId] = true
	l.endedOrder = append(l.endedOrder, reqId)
	if len(l.endedOrder) > maxEndedReqIds {
		oldest := l.endedOrder[0]
		l.endedOrder = l.endedOrder[1:]
		delete(l.endedReqIds, oldest)
	}
}

func (l *logicalConnection) startInput(reqId string) {
	l.mu.Lock()
	queue := l.inputs[reqId]
	if queue == nil {
		queue = &inputSequence{buffered: map[int64]bufferedInput{}}
		l.inputs[reqId] = queue
	}
	queue.isCallStarted = true
	if queue.pendingTimer != nil {
		queue.pendingTimer.Stop()
	}
	l.mu.Unlock()
	l.drain(queue)
}

// Hands buffered input to core in sequence order, stopping at the first gap
func (l *logicalConnection) drain(queue *inputSequence) {
	l.mu.Lock()
	if !queue.isCallStarted || queue.isDraining {
		l.mu.Unlock()
		return
	}
	queue.isDraining = true
	for queue.isCallStarted {
		next, ok := queue.buffered[queue.nextSeq]
		if !ok {
			break
		}
		delete(queue.buffered, queue.nextSeq)
		l.bufferedCount--
		queue.nextSeq++
		l.mu.Unlock()
		l.conn.Receive(next.msg)
		next.result <- nil
		l.mu.Lock()
	}
	queue.isDraining = false
	l.mu.Unlock()
}

// The call is over, or never started. Rejects any input still waiting.
func (l *logicalConnection) endInputLocked(reqId string, reason string, code arri.ErrorCode) {
	queue := l.inputs[reqId]
	if queue == nil {
		return
	}
	delete(l.inputs, reqId)
	queue.isCallStarted = false
	if queue.pendingTimer != nil {
		queue.pendingTimer.Stop()
	}
	for _, input := range queue.buffered {
		input.result <- arri.NewError(code, reason)
	}
	l.bufferedCount -= len(queue.buffered)
	queue.buffered = map[int64]bufferedInput{}
}

func (l *logicalConnection) cleanUp(reason string) {
	if reason == "" {
		reason = "connection closed"
	}
	l.mu.Lock()
	l.clearIdleTimerLocked()
	outputs := make([]*callResponse, 0, len(l.outputs))
	for _, output := range l.outputs {
		outputs = append(outputs, output)
	}
	for reqId := range l.inputs {
		l.endInputLocked(reqId, reason, arri.CodeUnavailable)
	}
	l.mu.Unlock()
	for _, output := range outputs {
		output.abort(arri.NewError(arri.CodeUnavailable, reason))
	}
}

// Restarts the idle timer, unless a call is in progress
func (l *logicalConnection) scheduleIdleTimeoutLocked() {
	l.clearIdleTimerLocked()
	if l.conn == nil || l.conn.IsClosed() || len(l.outputs) > 0 {
		return
	}
	l.idleTimer = time.AfterFunc(l.adapter.connectionIdleTimeout, func() {
		l.conn.Close("idle timeout")
	})
}

func (l *logicalConnection) clearIdleTimerLocked() {
	if l.idleTimer != nil {
		l.idleTimer.Stop()
		l.idleTimer = nil
	}
}
