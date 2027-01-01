package arriserver

import (
	"context"
	"errors"
	"sync"
)

var errInputEnded = errors.New("input ended")

// A single consumer queue of input stream items. The connection limits how many items may wait
// in it (MaxQueuedInputItems).
type inputQueue struct {
	mu      sync.Mutex
	items   []any
	ended   bool
	failure error
	// signalled whenever an item arrives or the queue ends
	notify chan struct{}
}

func newInputQueue() *inputQueue {
	return &inputQueue{notify: make(chan struct{}, 1)}
}

func (q *inputQueue) signal() {
	select {
	case q.notify <- struct{}{}:
	default:
	}
}

// Items pushed that the consumer hasn't read yet
func (q *inputQueue) queuedCount() int {
	q.mu.Lock()
	defer q.mu.Unlock()
	return len(q.items)
}

func (q *inputQueue) push(item any) {
	q.mu.Lock()
	if q.ended {
		q.mu.Unlock()
		return
	}
	q.items = append(q.items, item)
	q.mu.Unlock()
	q.signal()
}

// No more input. Items already queued can still be read.
func (q *inputQueue) end() {
	q.mu.Lock()
	q.ended = true
	q.mu.Unlock()
	q.signal()
}

// The call was terminated. Queued items are dropped, and the consumer gets err.
func (q *inputQueue) fail(err error) {
	q.mu.Lock()
	if q.ended && q.failure == nil && len(q.items) == 0 {
		q.mu.Unlock()
		return
	}
	q.ended = true
	q.failure = err
	q.items = nil
	q.mu.Unlock()
	q.signal()
}

// The next item, errInputEnded once the input is over, or the error the call failed with
func (q *inputQueue) next(ctx context.Context) (any, error) {
	for {
		q.mu.Lock()
		if len(q.items) > 0 {
			item := q.items[0]
			q.items[0] = nil
			q.items = q.items[1:]
			q.mu.Unlock()
			return item, nil
		}
		if q.failure != nil {
			err := q.failure
			q.mu.Unlock()
			return nil, err
		}
		if q.ended {
			q.mu.Unlock()
			return nil, errInputEnded
		}
		q.mu.Unlock()
		select {
		case <-q.notify:
		case <-ctx.Done():
			return nil, context.Cause(ctx)
		}
	}
}
