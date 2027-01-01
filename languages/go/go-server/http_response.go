package arriserver

import (
	"bytes"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// See "Error Codes to HTTP Status Codes" in the HTTP binding spec. Client error codes are never
// sent by servers, so they have no mapping.
var errorCodeToHttpStatus = map[arri.ErrorCode]int{
	arri.CodeProtocolError:          400,
	arri.CodeProcedureNotFound:      404,
	arri.CodeInvalidInput:           400,
	arri.CodeUnsupportedContentType: 415,
	arri.CodeNotAcceptable:          406,
	arri.CodeMessageTooLarge:        413,
	arri.CodeOutputEncodingError:    500,
	arri.CodeBadRequest:             400,
	arri.CodeUnauthenticated:        401,
	arri.CodePermissionDenied:       403,
	arri.CodeNotFound:               404,
	arri.CodeConflict:               409,
	arri.CodeFailedPrecondition:     412,
	arri.CodeRateLimited:            429,
	arri.CodeInternal:               500,
	arri.CodeUnimplemented:          501,
	arri.CodeUnavailable:            503,
	arri.CodeTimeout:                504,
	arri.CodeUnknown:                500,
}

// HttpStatusForErrorCode is the HTTP status an error with code is sent with. Unknown codes are 500.
func HttpStatusForErrorCode(code arri.ErrorCode) int {
	if status, ok := errorCodeToHttpStatus[code]; ok {
		return status
	}
	return 500
}

// Header names that have special meaning in HTTP or in this binding. Never copied between Arri
// headers and HTTP headers in either direction.
var protectedHttpHeaders = map[string]bool{
	"connection":          true,
	"content-encoding":    true,
	"content-length":      true,
	"expect":              true,
	"host":                true,
	"keep-alive":          true,
	"last-event-id":       true,
	"proxy-authenticate":  true,
	"proxy-authorization": true,
	"proxy-connection":    true,
	"te":                  true,
	"trailer":             true,
	"transfer-encoding":   true,
	"upgrade":             true,
}

func writeErrorResponse(w http.ResponseWriter, err *arri.Error) {
	writeMessageResponse(w, err.ToMessage(""))
}

// Writes an OK or ERROR message as a complete HTTP response
func writeMessageResponse(w http.ResponseWriter, msg arri.ServerMessage) {
	var headers arri.Headers
	var contentType string
	var body []byte
	status := 200
	switch m := msg.(type) {
	case *arri.OkMessage:
		headers, contentType, body = m.Headers, m.ContentType, m.Body
	case *arri.ErrorMessage:
		headers, contentType, body = m.Headers, m.ContentType, m.Body
		status = 500
		if decoded, ok := arri.DecodeErrorBody(m.Body); ok {
			status = HttpStatusForErrorCode(decoded.Code)
		}
	default:
		return
	}
	copyHeaders(w.Header(), headers)
	if contentType == "" {
		contentType = arri.DefaultContentType
	}
	w.Header().Set("Content-Type", contentType)
	w.WriteHeader(status)
	if len(body) > 0 {
		w.Write(body)
	}
}

func copyHeaders(target http.Header, headers arri.Headers) {
	for key, value := range headers.All() {
		if protectedHttpHeaders[key] {
			continue
		}
		target.Set(key, value)
	}
}

type responseState int

const (
	responsePending responseState = iota
	responseStreaming
	responseDone
)

// The HTTP response for one call. Core's messages for the call go in through write and come out
// as a plain response (OK, or ERROR before the stream starts) or as a Server-Sent Events stream.
//
// The request's goroutine calls wait, and must not return from ServeHTTP before it does.
type callResponse struct {
	w                 http.ResponseWriter
	controller        *http.ResponseController
	heartbeatInterval time.Duration
	mu                sync.Mutex
	state             responseState
	done              chan struct{}
	// set when the call may still be running and should be stopped
	abandonReason string
	stopHeartbeat chan struct{}
	// reused for every event, so a stream doesn't allocate a buffer per item. Guarded by mu.
	chunk []byte
}

// heartbeatInterval of 0 sends no heartbeats
func newCallResponse(w http.ResponseWriter, heartbeatInterval time.Duration) *callResponse {
	return &callResponse{
		w:                 w,
		controller:        http.NewResponseController(w),
		heartbeatInterval: heartbeatInterval,
		done:              make(chan struct{}),
	}
}

func (r *callResponse) isDone() bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.state == responseDone
}

// Waits until the response is complete, or the client goes away. Returns why the response was
// abandoned, or "" if it completed.
func (r *callResponse) wait(request *http.Request) string {
	select {
	case <-r.done:
	case <-request.Context().Done():
		r.abandon("client disconnected")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.abandonReason
}

// Writes one of core's messages. Returns an error when the client can't be written to.
func (r *callResponse) write(msg arri.ServerMessage) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.state == responseDone {
		return nil
	}
	switch m := msg.(type) {
	case *arri.OkMessage:
		if r.state == responseStreaming {
			// only reachable if core sent OK for a streaming call
			r.finishLocked("")
			return nil
		}
		writeMessageResponse(r.w, m)
		r.finishLocked("")
	case *arri.ErrorMessage:
		if r.state == responseStreaming {
			err := r.writeEventLocked("ERROR", m.Body)
			r.finishLocked("")
			return err
		}
		writeMessageResponse(r.w, m)
		r.finishLocked("")
	case *arri.StreamStartMessage:
		return r.startStreamLocked(m.Headers)
	case *arri.StreamDataMessage:
		if err := r.startStreamLocked(arri.Headers{}); err != nil {
			return err
		}
		if bytes.IndexByte(m.Body, '\n') != -1 || bytes.IndexByte(m.Body, '\r') != -1 {
			// SSE is line based. Writing these bytes would corrupt the stream.
			body := arri.NewError(arri.CodeOutputEncodingError, "stream item contains a line break and cannot be sent over SSE").EncodeBody()
			err := r.writeEventLocked("ERROR", body)
			r.finishLocked("output cannot be sent over SSE")
			return err
		}
		return r.writeDataLocked(m.MsgId, m.Body)
	case *arri.StreamEndMessage:
		if err := r.startStreamLocked(arri.Headers{}); err != nil {
			return err
		}
		var reason []byte
		if m.Reason != "" {
			reason = []byte(singleLine(m.Reason))
		}
		err := r.writeEventLocked("STREAM_END", reason)
		r.finishLocked("")
		return err
	case *arri.HeartbeatMessage:
		if r.state == responseStreaming {
			return r.writeEventLocked("HEARTBEAT", nil)
		}
	}
	// CONNECTION_START and GOAWAY: HTTP has no use for these. A GOAWAY is followed by UNAVAILABLE for
	// any new call.
	return nil
}

// The call ended without a final message (e.g. the app stopped)
func (r *callResponse) abort(err *arri.Error) {
	r.write(err.ToMessage(""))
}

// The client is gone. Nothing more is written.
func (r *callResponse) abandon(reason string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.state == responseDone {
		return
	}
	if r.state == responsePending {
		// Usually nobody reads this. CANCELLED is a client-side code that servers never send, so
		// this is a bare 499 (nginx's "client closed request") rather than an Arri error.
		r.w.WriteHeader(499)
	}
	r.finishLocked(reason)
}

func (r *callResponse) finishLocked(abandonReason string) {
	if r.state == responseDone {
		return
	}
	r.state = responseDone
	r.abandonReason = abandonReason
	if r.stopHeartbeat != nil {
		close(r.stopHeartbeat)
	}
	close(r.done)
}

func (r *callResponse) startStreamLocked(headers arri.Headers) error {
	if r.state != responsePending {
		return nil
	}
	r.state = responseStreaming
	h := r.w.Header()
	copyHeaders(h, headers)
	h.Set("Content-Type", "text/event-stream")
	h.Set("Cache-Control", "no-cache")
	// stops nginx from buffering the stream
	h.Set("X-Accel-Buffering", "no")
	if r.heartbeatInterval > 0 {
		h.Set("heartbeat-interval", strconv.FormatInt(r.heartbeatInterval.Milliseconds(), 10))
	}
	// streams stay open for as long as the call runs, which a server's WriteTimeout would cut short
	_ = r.controller.SetWriteDeadline(time.Time{})
	r.w.WriteHeader(200)
	if err := r.controller.Flush(); err != nil {
		r.finishLocked("client closed the stream")
		return err
	}
	if r.heartbeatInterval > 0 {
		r.stopHeartbeat = make(chan struct{})
		go r.sendHeartbeats(r.stopHeartbeat)
	}
	return nil
}

func (r *callResponse) sendHeartbeats(stop chan struct{}) {
	ticker := time.NewTicker(r.heartbeatInterval)
	defer ticker.Stop()
	for {
		select {
		case <-stop:
			return
		case <-ticker.C:
			// skipped while a write is in progress: data is on its way, which keeps the client's
			// timer alive
			if !r.mu.TryLock() {
				continue
			}
			if r.state == responseStreaming {
				r.writeEventLocked("HEARTBEAT", nil)
			}
			r.mu.Unlock()
		}
	}
}

// Largest event buffer kept between writes. A stream of bigger items allocates one per item, rather
// than holding on to that much memory for as long as it stays open.
const maxKeptChunkBytes = 64 * 1024

func (r *callResponse) writeDataLocked(msgId string, body []byte) error {
	chunk := r.chunk[:0]
	if msgId != "" {
		chunk = append(chunk, "id: "...)
		chunk = append(chunk, singleLine(msgId)...)
		chunk = append(chunk, '\n')
	}
	chunk = append(chunk, "data: "...)
	chunk = append(chunk, body...)
	chunk = append(chunk, "\n\n"...)
	return r.writeChunkLocked(chunk)
}

// An event needs a data line, even an empty one, or EventSource never dispatches it
func (r *callResponse) writeEventLocked(name string, data []byte) error {
	chunk := append(r.chunk[:0], "event: "...)
	chunk = append(chunk, name...)
	chunk = append(chunk, "\ndata: "...)
	chunk = append(chunk, data...)
	chunk = append(chunk, "\n\n"...)
	return r.writeChunkLocked(chunk)
}

func (r *callResponse) writeChunkLocked(chunk []byte) error {
	if cap(chunk) <= maxKeptChunkBytes {
		// Write doesn't keep the slice, so it can be reused once Write returns
		r.chunk = chunk[:0]
	} else {
		r.chunk = nil
	}
	if r.state != responseStreaming {
		return nil
	}
	if _, err := r.w.Write(chunk); err != nil {
		r.finishLocked("client closed the stream")
		return err
	}
	if err := r.controller.Flush(); err != nil {
		r.finishLocked("client closed the stream")
		return err
	}
	return nil
}

func singleLine(value string) string {
	return strings.Join(strings.FieldsFunc(value, func(r rune) bool { return r == '\n' || r == '\r' }), " ")
}
