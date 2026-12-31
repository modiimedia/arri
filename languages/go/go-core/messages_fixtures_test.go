package arri

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
)

const testFilesDir = "../../../tests/test-files"

type fixtureManifest struct {
	Valid []struct {
		Name      string         `json:"name"`
		File      string         `json:"file"`
		Canonical bool           `json:"canonical"`
		Message   map[string]any `json:"message"`
	} `json:"valid"`
	Invalid []struct {
		Name  string `json:"name"`
		File  string `json:"file"`
		ReqId string `json:"reqId"`
	} `json:"invalid"`
}

func loadManifest(t *testing.T) fixtureManifest {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(testFilesDir, "Messages.json"))
	if err != nil {
		t.Fatal(err)
	}
	var manifest fixtureManifest
	if err := json.Unmarshal(raw, &manifest); err != nil {
		t.Fatal(err)
	}
	return manifest
}

func readFixture(t *testing.T, file string) []byte {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(testFilesDir, file))
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

// messageFromManifest builds the message a fixture's manifest entry describes
func messageFromManifest(t *testing.T, input map[string]any) Message {
	t.Helper()
	str := func(key string) string {
		value, _ := input[key].(string)
		return value
	}
	headers := Headers{}
	if pairs, ok := input["headers"].([]any); ok {
		for _, pair := range pairs {
			kv := pair.([]any)
			if err := headers.Append(kv[0].(string), kv[1].(string)); err != nil {
				t.Fatal(err)
			}
		}
	}
	var body []byte
	if value, ok := input["body"].(string); ok && value != "" {
		body = []byte(value)
	}
	if value, ok := input["bodyBase64"].(string); ok {
		decoded, err := base64.StdEncoding.DecodeString(value)
		if err != nil {
			t.Fatal(err)
		}
		body = decoded
	}
	var interval *uint64
	if value, ok := input["heartbeatInterval"].(float64); ok {
		v := uint64(value)
		interval = &v
	}
	switch MessageType(str("type")) {
	case TypeInvocation:
		return &InvocationMessage{RpcName: str("rpcName"), ReqId: str("reqId"), ContentType: str("contentType"), Accept: str("accept"), ClientVersion: str("clientVersion"), LastMsgId: str("lastMsgId"), Headers: headers, Body: body}
	case TypeOk:
		return &OkMessage{ReqId: str("reqId"), ContentType: str("contentType"), Headers: headers, Body: body}
	case TypeError:
		return &ErrorMessage{ReqId: str("reqId"), ContentType: str("contentType"), Headers: headers, Body: body}
	case TypeStreamStart:
		return &StreamStartMessage{ReqId: str("reqId"), ContentType: str("contentType"), Headers: headers}
	case TypeStreamData:
		return &StreamDataMessage{ReqId: str("reqId"), MsgId: str("msgId"), Body: body}
	case TypeStreamEnd:
		return &StreamEndMessage{ReqId: str("reqId"), Reason: str("reason")}
	case TypeCancel:
		return &CancelMessage{ReqId: str("reqId"), Reason: str("reason")}
	case TypeConnectionStart:
		return &ConnectionStartMessage{HeartbeatIntervalMs: interval}
	case TypeHeartbeat:
		return &HeartbeatMessage{HeartbeatIntervalMs: interval}
	case TypeGoAway:
		return &GoAwayMessage{Reason: str("reason")}
	}
	t.Fatalf("unknown message type %q", str("type"))
	return nil
}

func TestManifestListsEveryFixtureOnce(t *testing.T) {
	manifest := loadManifest(t)
	listed := []string{}
	for _, fixture := range manifest.Valid {
		listed = append(listed, fixture.File)
	}
	for _, fixture := range manifest.Invalid {
		listed = append(listed, fixture.File)
	}
	entries, err := os.ReadDir(filepath.Join(testFilesDir, "messages"))
	if err != nil {
		t.Fatal(err)
	}
	onDisk := []string{}
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), ".arrimsg") {
			onDisk = append(onDisk, "messages/"+entry.Name())
		}
	}
	slices.Sort(listed)
	slices.Sort(onDisk)
	if !slices.Equal(listed, onDisk) {
		t.Fatalf("manifest and fixture files differ.\nlisted: %v\non disk: %v", listed, onDisk)
	}
}

func TestEveryMessageTypeHasACanonicalFixture(t *testing.T) {
	manifest := loadManifest(t)
	covered := map[MessageType]bool{}
	for _, fixture := range manifest.Valid {
		if fixture.Canonical {
			covered[MessageType(fixture.Message["type"].(string))] = true
		}
	}
	for _, msgType := range append(slices.Clone(ClientMessageTypes), ServerMessageTypes...) {
		if !covered[msgType] {
			t.Errorf("no canonical fixture for %s", msgType)
		}
	}
}

func TestValidFixtures(t *testing.T) {
	manifest := loadManifest(t)
	for _, fixture := range manifest.Valid {
		t.Run(fixture.Name, func(t *testing.T) {
			input := readFixture(t, fixture.File)
			expected := messageFromManifest(t, fixture.Message)
			expectedReqId, _ := fixture.Message["reqId"].(string)

			parsed, err := ParseMessage(input)
			if err != nil {
				t.Fatalf("failed to parse: %s", err.Message)
			}
			if !reflect.DeepEqual(parsed, expected) {
				t.Fatalf("parsed message differs.\nexpected: %#v\nreceived: %#v", expected, parsed)
			}

			if fixture.Canonical {
				encoded, encodeErr := EncodeMessage(expected)
				if encodeErr != nil {
					t.Fatal(encodeErr)
				}
				if !bytes.Equal(encoded, input) {
					t.Fatalf("encoding differs from the fixture.\nexpected: %q\nreceived: %q", input, encoded)
				}
			} else {
				canonical, encodeErr := EncodeMessage(parsed)
				if encodeErr != nil {
					t.Fatal(encodeErr)
				}
				if bytes.Equal(canonical, input) {
					t.Fatal("expected a non-canonical fixture to re-encode differently")
				}
				reparsed, parseErr := ParseMessage(canonical)
				if parseErr != nil {
					t.Fatal(parseErr.Message)
				}
				if !reflect.DeepEqual(reparsed, expected) {
					t.Fatalf("re-parsed message differs.\nexpected: %#v\nreceived: %#v", expected, reparsed)
				}
				again, _ := EncodeMessage(reparsed)
				if !bytes.Equal(again, canonical) {
					t.Fatal("canonical encoding is not stable")
				}
			}

			isClient := slices.Contains(ClientMessageTypes, expected.Type())
			_, clientErr := ParseClientMessage(input)
			if (clientErr == nil) != isClient {
				t.Errorf("ParseClientMessage accepted=%v, want %v", clientErr == nil, isClient)
			}
			if clientErr != nil && clientErr.ReqId != expectedReqId {
				t.Errorf("ParseClientMessage recovered req-id %q, want %q", clientErr.ReqId, expectedReqId)
			}
			isServer := slices.Contains(ServerMessageTypes, expected.Type())
			_, serverErr := ParseServerMessage(input)
			if (serverErr == nil) != isServer {
				t.Errorf("ParseServerMessage accepted=%v, want %v", serverErr == nil, isServer)
			}
			if serverErr != nil && serverErr.ReqId != expectedReqId {
				t.Errorf("ParseServerMessage recovered req-id %q, want %q", serverErr.ReqId, expectedReqId)
			}

			headEnd := bytes.Index(input, []byte("\n\n"))
			if headEnd <= 0 {
				t.Fatal("fixture has no head")
			}
			for i := 0; i <= headEnd+1; i++ {
				if _, err := ParseMessage(input[:i]); err == nil {
					t.Fatalf("parsed when truncated to %d bytes", i)
				}
			}
		})
	}
}

func TestInvalidFixtures(t *testing.T) {
	manifest := loadManifest(t)
	parsers := map[string]func([]byte) *ParseError{
		"ParseMessage": func(input []byte) *ParseError {
			_, err := ParseMessage(input)
			return err
		},
		"ParseClientMessage": func(input []byte) *ParseError {
			_, err := ParseClientMessage(input)
			return err
		},
		"ParseServerMessage": func(input []byte) *ParseError {
			_, err := ParseServerMessage(input)
			return err
		},
	}
	for _, fixture := range manifest.Invalid {
		t.Run(fixture.Name, func(t *testing.T) {
			input := readFixture(t, fixture.File)
			for name, parse := range parsers {
				err := parse(input)
				if err == nil {
					t.Fatalf("%s accepted an invalid message", name)
				}
				if err.Message == "" {
					t.Errorf("%s returned an empty error message", name)
				}
				if err.ReqId != fixture.ReqId {
					t.Errorf("%s recovered req-id %q, want %q", name, err.ReqId, fixture.ReqId)
				}
			}
		})
	}
}
