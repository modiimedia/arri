package main

import (
	"fmt"
	"iter"
	"math/rand"
	"strconv"
	"sync"
	"time"

	"github.com/google/uuid"
	arri "github.com/modiimedia/arri/languages/go/go-core"
	arriserver "github.com/modiimedia/arri/languages/go/go-server"
	"gopkg.in/loremipsum.v1"
)

func registerProcedures(app *arriserver.App[Call]) {
	// the TS server marks the type itself deprecated, not only its field
	app.RegisterDefinition(DeprecatedRpcParams{}, arriserver.DefinitionOptions{IsDeprecated: true})
	arriserver.Rpc(app, "tests.nested.emptyParamsRequest", EmptyParamsRequest, arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.nested.emptyResponseRequest", EmptyResponseRequest, arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.callInfo", CallInfoRpc, arriserver.RpcOptions{
		Description: "Responds with what the server knows about the call: its custom headers, client version, transport and connection.",
	})
	arriserver.Rpc(app, "tests.deprecatedRpc", DeprecatedRpc, arriserver.RpcOptions{
		IsDeprecated: true,
		Description:  "If the target language supports it. Generated code should mark this procedure as deprecated.",
	})
	arriserver.DuplexStreamRpc(app, "tests.echoObjectStream", EchoObjectStream, arriserver.RpcOptions{
		Description: "Sends back every object it receives, as it receives it",
	})
	arriserver.DuplexStreamRpc(app, "tests.echoThenFail", EchoThenFail, arriserver.RpcOptions{
		Description: "Sends back every item it receives, failing with FAILED_PRECONDITION on the first item marked fail, while the client may still be sending.",
	})
	arriserver.DuplexStreamRpc(app, "tests.echoUntilCancelled", EchoUntilCancelled, arriserver.RpcOptions{
		Description: "Sends back every item it receives until the input ends. Tracked by its x-tracking-id header.",
	})
	arriserver.Rpc(app, "tests.getCallStatus", GetCallStatus, arriserver.RpcOptions{
		Description: "Reports what happened to a tracked call's handler on the server. Tests use it to check that cancelling a call stops its handler.",
	})
	arriserver.Rpc(app, "tests.sendDiscriminatorWithEmptyObject", Echo[DiscriminatorWithEmptyObject], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendError", SendError, arriserver.RpcOptions{
		Description: "Responds with an error made from the input. Use it to test how clients surface errors.",
	})
	arriserver.Rpc(app, "tests.sendObject", Echo[ObjectWithEveryType], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendObjectWithKebabCaseKeys", Echo[ObjectWithKebabCaseKeys], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendObjectWithNullableFields", Echo[ObjectWithEveryNullableType], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendObjectWithPascalCaseKeys", Echo[ObjectWithPascalCaseKeys], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendObjectWithSnakeCaseKeys", Echo[ObjectWithSnakeCaseKeys], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendPartialObject", Echo[ObjectWithEveryOptionalType], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendRecursiveObject", Echo[RecursiveObject], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendRecursiveUnionAdjacent", Echo[RecursiveUnionAdjacent], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendRecursiveUnionExternal", Echo[RecursiveUnionExternal], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendRecursiveUnionInternal", Echo[RecursiveUnionInternal], arriserver.RpcOptions{})
	arriserver.Rpc(app, "tests.sendUnionInternalGetRequest", Echo[UnionInternalGetRequest], arriserver.RpcOptions{
		Description: "Echoes an internally tagged union with an empty variant",
	})
	arriserver.Rpc(app, "tests.sendUnionVariantShapes", Echo[UnionVariantShapes], arriserver.RpcOptions{
		Description: "Union variants with no fields, only optional fields, a mix of required, optional, and nullable fields, and nested fields.",
	})
	arriserver.Rpc(app, "tests.sendUnionVariantTypes", Echo[UnionVariantTypes], arriserver.RpcOptions{
		Description: "Union variants of every value type, nested unions, and names that are reserved words in many languages.",
	})
	arriserver.OutStreamRpc(app, "tests.streamAutoReconnect", StreamAutoReconnect, arriserver.RpcOptions{
		Description: "Sends messageCount messages, then fails with UNAVAILABLE, as a server that is restarting would. Clients should reconnect, which starts the count over.",
	})
	arriserver.OutStreamRpc(app, "tests.streamLargeObjects", StreamLargeObjects, arriserver.RpcOptions{
		Description: "Test to ensure that the client can handle receiving streams of large objects. When objects are large messages will sometimes get sent in chunks. Meaning you have to handle receiving a partial message",
	})
	arriserver.OutStreamRpc(app, "tests.streamMessages", StreamMessages, arriserver.RpcOptions{
		Description: "Streams random chat messages until the client cancels",
	})
	arriserver.OutStreamRpc(app, "tests.streamResumable", StreamResumable, arriserver.RpcOptions{
		Description: "Sends items 0 to total - 1, each with its index as its msgId, failing with UNAVAILABLE after every perConnection items. A client that reconnects with the last msgId it received gets every item exactly once.",
	})
	arriserver.OutStreamRpc(app, "tests.streamRetryWithNewCredentials", StreamRetryWithNewCredentials, arriserver.RpcOptions{
		Description: "Each x-test-header value works once. Sends 10 messages, then fails with UNAVAILABLE. A client that reconnects has to send a new value, so it must resolve its headers again.",
	})
	arriserver.OutStreamRpc(app, "tests.streamTenEventsThenEnd", StreamTenEventsThenEnd, arriserver.RpcOptions{
		Description: "Sends ten messages, then ends the stream",
	})
	arriserver.OutStreamRpc(app, "tests.streamThenFail", StreamThenFail, arriserver.RpcOptions{
		Description: "Sends itemCount items, then fails with FAILED_PRECONDITION. Clients should not reconnect.",
	})
	arriserver.OutStreamRpc(app, "tests.streamUntilCancelled", StreamUntilCancelled, arriserver.RpcOptions{
		Description: "Sends an item every 10ms until the call is cancelled. Tracked by its x-tracking-id header.",
	})
	arriserver.OutStreamRpc(app, "tests.streamWithPause", StreamWithPause, arriserver.RpcOptions{
		Description: "Sends one message, waits pauseMs, then sends another and ends. With a pause several heartbeat intervals long, it checks that heartbeats keep an idle stream open.",
	})
	arriserver.InStreamRpc(app, "tests.uploadChatMessages", UploadChatMessages, arriserver.RpcOptions{
		Description: "Collects a stream of chat messages and responds with all of them once the input ends",
	})
	arriserver.InStreamRpc(app, "tests.uploadThenFail", UploadThenFail, arriserver.RpcOptions{
		Description: "Counts the items it receives, failing with FAILED_PRECONDITION on the first item marked fail, while the client may still be sending.",
	})
	arriserver.InStreamRpc(app, "tests.uploadUntilCancelled", UploadUntilCancelled, arriserver.RpcOptions{
		Description: "Counts the items it receives until the input ends. Tracked by its x-tracking-id header.",
	})
	arriserver.Rpc(app, "tests.waitUntilCancelled", WaitUntilCancelled, arriserver.RpcOptions{
		Description: "Never responds: waits until the call is cancelled. Tracked by its x-tracking-id header. Use it to test timeouts.",
	})
	arriserver.OutStreamRpc(app, "users.watchUser", WatchUser, arriserver.RpcOptions{
		Description: "Sends the user ten times, then ends the stream",
	})
	app.RegisterDefinition(ManuallyAddedModel{}, arriserver.DefinitionOptions{})
}

func Echo[T any](input T, _ *Call) (T, error) {
	return input, nil
}

func EmptyParamsRequest(_ arri.EmptyMessage, _ *Call) (DefaultPayload, error) {
	return DefaultPayload{Message: "ok"}, nil
}

func EmptyResponseRequest(_ DefaultPayload, _ *Call) (arri.EmptyMessage, error) {
	return arri.EmptyMessage{}, nil
}

func DeprecatedRpc(_ DeprecatedRpcParams, _ *Call) (arri.EmptyMessage, error) {
	return arri.EmptyMessage{}, nil
}

type CallInfo struct {
	Transport     string
	ConnectionId  string
	ClientVersion arri.Nullable[string]
	Headers       map[string]string
}

func CallInfoRpc(_ arri.EmptyMessage, call *Call) (CallInfo, error) {
	clientVersion := arri.Null[string]()
	if call.ClientVersion != "" {
		clientVersion = arri.NotNull(call.ClientVersion)
	}
	return CallInfo{
		Transport:     call.Connection.Transport,
		ConnectionId:  call.Connection.Id,
		ClientVersion: clientVersion,
		Headers:       call.Headers.ToMap(),
	}, nil
}

func SendError(input SendErrorParams, _ *Call) (arri.EmptyMessage, error) {
	if !arri.IsErrorCode(input.Code) {
		return arri.EmptyMessage{}, arri.Errorf(arri.CodeInvalidInput, "%s is not a valid error code", input.Code)
	}
	err := arri.NewError(arri.ErrorCode(input.Code), input.Message)
	if input.Data.IsSome() {
		err.Data = input.Data.Unwrap()
	}
	return arri.EmptyMessage{}, err
}

// Records calls under their x-tracking-id header so tests can ask the server, through
// tests.getCallStatus, whether the handler finished or was aborted.
var callStatuses = struct {
	sync.Mutex
	values map[string]string
}{values: map[string]string{}}

// Call the returned function when the handler is done
func trackCall(call *Call) (func(), error) {
	trackingId, ok := call.Headers.Get("x-tracking-id")
	if !ok || trackingId == "" {
		return nil, arri.NewError(arri.CodeBadRequest, "Missing 'x-tracking-id' header")
	}
	callStatuses.Lock()
	callStatuses.values[trackingId] = "running"
	callStatuses.Unlock()
	return func() {
		status := "completed"
		if call.Context().Err() != nil {
			status = "aborted"
		}
		callStatuses.Lock()
		callStatuses.values[trackingId] = status
		callStatuses.Unlock()
	}, nil
}

type GetCallStatusParams struct {
	TrackingId string
}

type GetCallStatusResponse struct {
	Status string `enum:"unknown,running,aborted,completed"`
}

func GetCallStatus(input GetCallStatusParams, _ *Call) (GetCallStatusResponse, error) {
	callStatuses.Lock()
	defer callStatuses.Unlock()
	status, ok := callStatuses.values[input.TrackingId]
	if !ok {
		status = "unknown"
	}
	return GetCallStatusResponse{Status: status}, nil
}

func WaitUntilCancelled(_ arri.EmptyMessage, call *Call) (arri.EmptyMessage, error) {
	finish, err := trackCall(call)
	if err != nil {
		return arri.EmptyMessage{}, err
	}
	defer finish()
	<-call.Context().Done()
	return arri.EmptyMessage{}, nil
}

type FailingStreamItem struct {
	Index uint32
	Fail  bool
}

func EchoObjectStream(input iter.Seq2[ObjectWithEveryType, error], stream *arriserver.OutStream[ObjectWithEveryType], _ *Call) error {
	for item, err := range input {
		if err != nil {
			return err
		}
		if err := stream.Send(item); err != nil {
			return err
		}
	}
	return nil
}

func EchoThenFail(input iter.Seq2[FailingStreamItem, error], stream *arriserver.OutStream[FailingStreamItem], _ *Call) error {
	for item, err := range input {
		if err != nil {
			return err
		}
		if item.Fail {
			return &arri.Error{
				Code:    arri.CodeFailedPrecondition,
				Message: fmt.Sprintf("item %d was marked to fail", item.Index),
				Data:    map[string]uint32{"index": item.Index},
			}
		}
		if err := stream.Send(item); err != nil {
			return err
		}
	}
	return nil
}

type EchoUntilCancelledItem struct {
	Index uint32
}

func EchoUntilCancelled(input iter.Seq2[EchoUntilCancelledItem, error], stream *arriserver.OutStream[EchoUntilCancelledItem], call *Call) error {
	finish, err := trackCall(call)
	if err != nil {
		return err
	}
	defer finish()
	for item, err := range input {
		if err != nil {
			return err
		}
		if err := stream.Send(item); err != nil {
			return err
		}
	}
	return nil
}

type UploadChatMessagesResult struct {
	Count    uint32
	Messages []ChatMessage
}

func UploadChatMessages(input iter.Seq2[ChatMessage, error], _ *Call) (UploadChatMessagesResult, error) {
	messages := []ChatMessage{}
	for message, err := range input {
		if err != nil {
			return UploadChatMessagesResult{}, err
		}
		messages = append(messages, message)
	}
	return UploadChatMessagesResult{Count: uint32(len(messages)), Messages: messages}, nil
}

type UploadThenFailResponse struct {
	Count uint32
}

func UploadThenFail(input iter.Seq2[FailingStreamItem, error], _ *Call) (UploadThenFailResponse, error) {
	count := uint32(0)
	for item, err := range input {
		if err != nil {
			return UploadThenFailResponse{}, err
		}
		if item.Fail {
			return UploadThenFailResponse{}, &arri.Error{
				Code:    arri.CodeFailedPrecondition,
				Message: fmt.Sprintf("item %d was marked to fail", item.Index),
				Data:    map[string]uint32{"index": item.Index},
			}
		}
		count++
	}
	return UploadThenFailResponse{Count: count}, nil
}

type UploadUntilCancelledItem struct {
	Index uint32
}

type UploadUntilCancelledResponse struct {
	Count uint32
}

func UploadUntilCancelled(input iter.Seq2[UploadUntilCancelledItem, error], call *Call) (UploadUntilCancelledResponse, error) {
	finish, err := trackCall(call)
	if err != nil {
		return UploadUntilCancelledResponse{}, err
	}
	defer finish()
	count := uint32(0)
	for _, err := range input {
		if err != nil {
			return UploadUntilCancelledResponse{}, err
		}
		count++
	}
	return UploadUntilCancelledResponse{Count: count}, nil
}

func StreamAutoReconnect(input AutoReconnectParams, stream *arriserver.OutStream[AutoReconnectResponse], _ *Call) error {
	for count := uint8(1); count <= input.MessageCount; count++ {
		if err := stream.Send(AutoReconnectResponse{Count: count, Message: fmt.Sprintf("Hello World %d", count)}); err != nil {
			return err
		}
		if count == 255 {
			break
		}
	}
	return arri.NewError(arri.CodeUnavailable, "the server is restarting")
}

func StreamLargeObjects(_ arri.EmptyMessage, stream *arriserver.OutStream[StreamLargeObjectsResponse], call *Call) error {
	for call.Context().Err() == nil {
		if err := stream.Send(randomLargeObjectResponse()); err != nil {
			return err
		}
		sleep(call, time.Millisecond)
	}
	return nil
}

func randomLargeObjectResponse() StreamLargeObjectsResponse {
	result := StreamLargeObjectsResponse{}
	lorem := loremipsum.New()
	for i := 0; i < 10000; i++ {
		// whole numbers, like the TS test server's, so both servers send messages of a similar size
		result.Numbers = append(result.Numbers, float64(rand.Intn(10000)))
		result.Objects = append(result.Objects, struct {
			Id    string
			Name  string
			Email string
		}{
			Id:    uuid.NewString(),
			Name:  lorem.Words(2),
			Email: lorem.Word() + "@example.com",
		})
	}
	return result
}

func randomChatMessage(channelId string) ChatMessage {
	now := time.Now()
	lorem := loremipsum.New()
	switch rand.Intn(3) {
	case 0:
		return ChatMessage{ChatMessageText: &ChatMessageText{Id: uuid.NewString(), ChannelId: channelId, UserId: uuid.NewString(), Date: now, Text: lorem.Words(5)}}
	case 1:
		return ChatMessage{ChatMessageImage: &ChatMessageImage{Id: uuid.NewString(), ChannelId: channelId, UserId: uuid.NewString(), Date: now, Image: "https://picsum.photos/seed/" + uuid.NewString() + "/640/480"}}
	default:
		return ChatMessage{ChatMessageUrl: &ChatMessageUrl{Id: uuid.NewString(), ChannelId: channelId, UserId: uuid.NewString(), Date: now, Url: "https://example.com/" + lorem.Word()}}
	}
}

func StreamMessages(input ChatMessageParams, stream *arriserver.OutStream[ChatMessage], call *Call) error {
	for call.Context().Err() == nil {
		if err := stream.Send(randomChatMessage(input.ChannelId)); err != nil {
			return err
		}
		sleep(call, time.Millisecond)
	}
	return nil
}

type StreamResumableParams struct {
	Total         uint16
	PerConnection uint16
}

type StreamResumableResponse struct {
	Index uint16
}

func StreamResumable(input StreamResumableParams, stream *arriserver.OutStream[StreamResumableResponse], call *Call) error {
	index := 0
	if call.LastMsgId != "" {
		last, err := strconv.Atoi(call.LastMsgId)
		if err != nil {
			return arri.Errorf(arri.CodeBadRequest, "invalid last msg id %q", call.LastMsgId)
		}
		index = last + 1
	}
	for sent := 0; index < int(input.Total); index, sent = index+1, sent+1 {
		if sent == int(input.PerConnection) {
			return arri.NewError(arri.CodeUnavailable, "the server is restarting")
		}
		if err := stream.SendWithMsgId(StreamResumableResponse{Index: uint16(index)}, strconv.Itoa(index)); err != nil {
			return err
		}
	}
	return nil
}

var usedTokens = struct {
	sync.Mutex
	values map[string]bool
}{values: map[string]bool{}}

func StreamRetryWithNewCredentials(_ arri.EmptyMessage, stream *arriserver.OutStream[StreamRetryWithNewCredentialsResponse], call *Call) error {
	token, _ := call.Headers.Get("x-test-header")
	if token == "" {
		return arri.NewError(arri.CodeUnauthenticated, "UNAUTHENTICATED")
	}
	usedTokens.Lock()
	wasUsed := usedTokens.values[token]
	usedTokens.values[token] = true
	usedTokens.Unlock()
	if wasUsed {
		return arri.NewError(arri.CodePermissionDenied, "Token has expired")
	}
	for i := 0; i < 10; i++ {
		if err := stream.Send(StreamRetryWithNewCredentialsResponse{Message: "ok"}); err != nil {
			return err
		}
	}
	return arri.NewError(arri.CodeUnavailable, "the server is restarting")
}

func StreamTenEventsThenEnd(_ arri.EmptyMessage, stream *arriserver.OutStream[ChatMessage], _ *Call) error {
	for i := 0; i < 10; i++ {
		err := stream.Send(ChatMessage{ChatMessageText: &ChatMessageText{
			Id:        uuid.NewString(),
			ChannelId: "1",
			UserId:    uuid.NewString(),
			Date:      time.Now(),
			Text:      "hello world",
		}})
		if err != nil {
			return err
		}
	}
	return nil
}

type StreamThenFailParams struct {
	ItemCount uint8
}

type StreamThenFailResponse struct {
	Index uint8
}

func StreamThenFail(input StreamThenFailParams, stream *arriserver.OutStream[StreamThenFailResponse], _ *Call) error {
	for index := 0; index < int(input.ItemCount); index++ {
		if err := stream.Send(StreamThenFailResponse{Index: uint8(index)}); err != nil {
			return err
		}
	}
	return &arri.Error{
		Code:    arri.CodeFailedPrecondition,
		Message: "failed partway through the stream",
		Data:    map[string]uint8{"sent": input.ItemCount},
	}
}

type StreamUntilCancelledResponse struct {
	Index uint32
}

func StreamUntilCancelled(_ arri.EmptyMessage, stream *arriserver.OutStream[StreamUntilCancelledResponse], call *Call) error {
	finish, err := trackCall(call)
	if err != nil {
		return err
	}
	defer finish()
	for index := uint32(0); call.Context().Err() == nil; index++ {
		if err := stream.Send(StreamUntilCancelledResponse{Index: index}); err != nil {
			return err
		}
		sleep(call, 10*time.Millisecond)
	}
	return nil
}

type StreamWithPauseParams struct {
	PauseMs uint32
}

type StreamWithPauseResponse struct {
	Index uint8
}

func StreamWithPause(input StreamWithPauseParams, stream *arriserver.OutStream[StreamWithPauseResponse], call *Call) error {
	if err := stream.Send(StreamWithPauseResponse{Index: 0}); err != nil {
		return err
	}
	sleep(call, time.Duration(input.PauseMs)*time.Millisecond)
	if call.Context().Err() != nil {
		return nil
	}
	return stream.Send(StreamWithPauseResponse{Index: 1})
}

func WatchUser(input UsersWatchUserParams, stream *arriserver.OutStream[UsersWatchUserResponse], call *Call) error {
	user := UsersWatchUserResponse{
		Id:                  input.UserId,
		Role:                "standard",
		Photo:               arri.Null[UserPhoto](),
		CreatedAt:           time.Now(),
		NumFollowers:        0,
		Settings:            UserSettings{NotificationsEnabled: false, PreferredTheme: "dark-mode"},
		RecentNotifications: []UsersWatchUserResponseRecentNotificationsElement{},
		Bookmarks: map[string]struct {
			PostId string
			UserId string
		}{},
		Bio:        arri.Some("Hello world"),
		Metadata:   map[string]any{},
		RandomList: []any{},
	}
	for i := 0; i < 10; i++ {
		if i > 0 {
			sleep(call, 10*time.Millisecond)
		}
		if err := stream.Send(user); err != nil {
			return err
		}
	}
	return nil
}

// Waits for duration, or until the call is over
func sleep(call *Call, duration time.Duration) {
	timer := time.NewTimer(duration)
	defer timer.Stop()
	select {
	case <-timer.C:
	case <-call.Context().Done():
	}
}
