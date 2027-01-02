package arriserver

import (
	"sync"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// Middleware runs once per call, before the call's input is decoded. Middleware wraps everything
// after it like an onion: next() runs the remaining middleware, decodes the input, runs the
// handler, and (for output streams) sends every stream item. It returns the call's error once that
// work is done, or nil if the call succeeded. It never panics, so code after it always runs:
//
//		arriserver.Use(app, func(call *MyCall, next func() *arri.Error) error {
//			start := time.Now()
//			err := next()
//			outcome := "OK"
//			if err != nil {
//				outcome = string(err.Code)
//			}
//			log.Printf("%s %s in %v", call.RpcName, outcome, time.Since(start))
//			return nil
//		})
//
//	  - Return an error (e.g. an *arri.Error) before calling next() to reject the call. The handler
//	    never runs and the input is never decoded.
//	  - Return an error after next() to fail a call that succeeded, or to replace the error of one
//	    that failed. The call's final message is sent only after every middleware has returned.
//	  - Returning nil passes on what next() returned, so a failed call can't be turned into a
//	    success.
//	  - A middleware that returns nil without calling next() fails the call with INTERNAL.
//	  - Errors that aren't an *arri.Error become INTERNAL, with the original as the Cause. To map a
//	    library's errors to codes, check the Cause after next():
//
//		arriserver.Use(app, func(call *MyCall, next func() *arri.Error) error {
//			err := next()
//			if err != nil && errors.Is(err.Cause, sql.ErrNoRows) {
//				return &arri.Error{Code: arri.CodeNotFound, Message: "not found", Cause: err.Cause}
//			}
//			return nil
//		})
//
// Pass data to handlers by setting fields on the app's call type.
type Middleware[T any] func(call *T, next func() *arri.Error) error

// Use adds middleware that runs for every call to every procedure, including built-in arri.*
// procedures. Middleware runs in the order it was added.
func Use[T any](app *App[T], middleware Middleware[T]) {
	app.mu.Lock()
	defer app.mu.Unlock()
	app.middlewares = append(app.middlewares, middleware)
}

// Runs inner inside every middleware, and returns what the call should send: nil on success.
func runMiddlewareChain[T any](middlewares []Middleware[T], call *T, inner func() error) *arri.Error {
	if len(middlewares) == 0 {
		return errorFromResult(recoverCall(inner))
	}
	var dispatch func(index int) *arri.Error
	dispatch = func(index int) *arri.Error {
		if index == len(middlewares) {
			return errorFromResult(recoverCall(inner))
		}
		var once sync.Once
		var downstream *arri.Error
		wasCalled := false
		// calling next() again returns the same result rather than running the call twice
		next := func() *arri.Error {
			once.Do(func() {
				wasCalled = true
				downstream = dispatch(index + 1)
			})
			return downstream
		}
		err := recoverCall(func() error { return middlewares[index](call, next) })
		if result := errorFromResult(err); result != nil {
			return result
		}
		if !wasCalled {
			return arri.NewError(arri.CodeInternal, "a middleware returned without calling next() or returning an error")
		}
		return downstream
	}
	return dispatch(0)
}

// Like arri.ErrorFrom, but a nil *arri.Error inside a non-nil error interface also counts as success
func errorFromResult(err error) *arri.Error {
	if err == nil {
		return nil
	}
	if arriErr, ok := err.(*arri.Error); ok {
		return arriErr
	}
	return arri.ErrorFrom(err)
}
