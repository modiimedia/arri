package arri_test

import (
	"reflect"
	"strings"
	"testing"
	"time"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

type strictObject struct {
	Name  string
	Count int32
	Tags  []string
}

func decodeErrors[T any](t *testing.T, input string) []arri.ValidationError {
	t.Helper()
	var target T
	err := arri.DecodeJSON([]byte(input), &target, arri.EncodingOptions{})
	if err == nil {
		return nil
	}
	return err.Errors
}

func assertDecodeError[T any](t *testing.T, input string, message string, instancePath string) {
	t.Helper()
	errors := decodeErrors[T](t, input)
	for _, e := range errors {
		if strings.Contains(e.Message, message) && e.InstancePath == instancePath {
			return
		}
	}
	t.Fatalf("decoding %s: expected an error containing %q at %q. got %+v", input, message, instancePath, errors)
}

func TestDecodeRejectsMalformedJSON(t *testing.T) {
	inputs := []string{
		`{"name":"a","count":1,"tags":[]`,
		`{"name":"a","count":1,"tags":[],}`,
		`{"name":"a" "count":1,"tags":[]}`,
		`{"name":"a,"count":1,"tags":[]}`,
		`{"name":"a","count":01,"tags":[]}`,
		`{"name":"a","count":1,"tags":[],"other":tru}`,
		`{"name":"a\q","count":1,"tags":[]}`,
		"{\"name\":\"a\tb\",\"count\":1,\"tags\":[]}",
	}
	for _, input := range inputs {
		errors := decodeErrors[strictObject](t, input)
		if len(errors) != 1 || !strings.HasPrefix(errors[0].Message, "invalid JSON") {
			t.Fatalf("decoding %s: expected one invalid JSON error. got %+v", input, errors)
		}
	}
}

func TestDecodeRejectsTrailingData(t *testing.T) {
	assertDecodeError[strictObject](t, `{"name":"a","count":1,"tags":[]} {}`, "unexpected data after the JSON value", "")
	if errors := decodeErrors[strictObject](t, " {\"name\":\"a\",\"count\":1,\"tags\":[]}\n "); errors != nil {
		t.Fatalf("surrounding whitespace should be allowed. got %+v", errors)
	}
}

func TestDecodeReportsEveryError(t *testing.T) {
	errors := decodeErrors[strictObject](t, `{"name":1,"count":"1","tags":["a",2]}`)
	paths := []string{}
	for _, e := range errors {
		paths = append(paths, e.InstancePath+" "+e.SchemaPath)
	}
	expected := []string{"/name /properties/name", "/count /properties/count", "/tags/1 /properties/tags/elements"}
	if !reflect.DeepEqual(paths, expected) {
		t.Fatalf("expected errors at %v. got %v", expected, paths)
	}
}

func TestDecodeMissingProperties(t *testing.T) {
	type withNullable struct {
		Value arri.Nullable[string]
		Other arri.Option[string]
		Ref   *string
	}
	assertDecodeError[withNullable](t, `{}`, "missing required property", "/value")
	errors := decodeErrors[strictObject](t, `{}`)
	if len(errors) != 3 {
		t.Fatalf("expected an error for each missing property. got %+v", errors)
	}
}

func TestDecodeIntegers(t *testing.T) {
	type ints struct {
		Small    int8
		Large    int64
		Unsigned uint16
	}
	var result ints
	if err := arri.DecodeJSON([]byte(`{"small":-12.0,"large":"-9007199254740993","unsigned":1e3}`), &result, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if result.Small != -12 || result.Large != -9007199254740993 || result.Unsigned != 1000 {
		t.Fatalf("unexpected result %+v", result)
	}
	assertDecodeError[ints](t, `{"small":1.5,"large":"1","unsigned":1}`, "expected an integer got 1.5", "/small")
	assertDecodeError[ints](t, `{"small":128,"large":"1","unsigned":1}`, "expected number between -128 and 127 got 128", "/small")
	assertDecodeError[ints](t, `{"small":1,"large":"1","unsigned":-1}`, "expected number between 0 and 65535 got -1", "/unsigned")
	assertDecodeError[ints](t, `{"small":99999999999999999999,"large":"1","unsigned":1}`, "expected number between -128 and 127 got 99999999999999999999", "/small")
	assertDecodeError[ints](t, `{"small":1,"large":1,"unsigned":1}`, "expected stringified number", "/large")
}

func TestDecodeStringEscapes(t *testing.T) {
	var result string
	input := `"a\"b\\c\/d\b\f\n\r\t\u00e9\ud83d\ude00\ud83d"`
	if err := arri.DecodeJSON([]byte(input), &result, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	expected := "a\"b\\c/d\b\f\n\r\té😀\uFFFD"
	if result != expected {
		t.Fatalf("expected %q. got %q", expected, result)
	}
	// decoded strings must not share memory with the input
	data := []byte(`"hello"`)
	arri.DecodeJSON(data, &result, arri.EncodingOptions{})
	data[1] = 'j'
	if result != "hello" {
		t.Fatalf("decoded string changed with its input: %q", result)
	}
}

func TestDecodeSkipsUnknownKeys(t *testing.T) {
	var result strictObject
	input := `{"extra":{"deep":[1,{"a":null}],"s":"x\"y"},"name":"a","count":1,"tags":["b"],"more":false}`
	if err := arri.DecodeJSON([]byte(input), &result, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if result.Name != "a" || result.Count != 1 || len(result.Tags) != 1 {
		t.Fatalf("unexpected result %+v", result)
	}
}

func TestDecodeMaxDepthInUnknownKeys(t *testing.T) {
	var result strictObject
	input := `{"name":"a","count":1,"tags":[],"extra":[[[[[1]]]]]}`
	err := arri.DecodeJSON([]byte(input), &result, arri.EncodingOptions{MaxDepth: 3})
	if err == nil || err.Errors[0].Message != "exceeded max depth" {
		t.Fatalf("expected the max depth to apply to unknown keys. got %+v", err)
	}
}

func TestDecodeReusesNothingFromThePreviousValue(t *testing.T) {
	result := strictObject{Tags: []string{"a", "b", "c"}}
	if err := arri.DecodeJSON([]byte(`{"name":"a","count":1,"tags":["x"]}`), &result, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if !reflect.DeepEqual(result.Tags, []string{"x"}) {
		t.Fatalf("unexpected tags %+v", result.Tags)
	}
	withMap := map[string]int32{"old": 1}
	if err := arri.DecodeJSON([]byte(`{"new":2}`), &withMap, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if !reflect.DeepEqual(withMap, map[string]int32{"new": 2}) {
		t.Fatalf("unexpected map %+v", withMap)
	}
}

func TestDecodeOrderedMapKeepsKeyOrder(t *testing.T) {
	var result arri.OrderedMap[int32]
	if err := arri.DecodeJSON([]byte(`{"z":1,"a":2,"m":3,"b":4,"y":5}`), &result, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if !reflect.DeepEqual(result.Keys(), []string{"z", "a", "m", "b", "y"}) || !reflect.DeepEqual(result.Values(), []int32{1, 2, 3, 4, 5}) {
		t.Fatalf("unexpected result %+v", result)
	}
	assertDecodeError[arri.OrderedMap[int32]](t, `{"a":1,"b":"2"}`, "expected number", "/b")
}

func TestDecodeUnionTagAnywhere(t *testing.T) {
	var internal unionInternal
	if err := arri.DecodeJSON([]byte(`{"width":10.5,"height":2,"shape":"rectangle"}`), &internal, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if internal.Rectangle == nil || internal.Rectangle.Width != 10.5 {
		t.Fatalf("unexpected result %+v", internal)
	}
	var adjacent unionAdjacent
	if err := arri.DecodeJSON([]byte(`{"data":true,"kind":"boolean"}`), &adjacent, arri.EncodingOptions{}); err != nil {
		t.Fatal(err.Errors)
	}
	if adjacent.Boolean == nil || !*adjacent.Boolean {
		t.Fatalf("unexpected result %+v", adjacent)
	}
	assertDecodeError[unionInternal](t, `{"shape":"rectangle","width":"10","height":2}`, "expected number", "/width")
	assertDecodeError[unionAdjacent](t, `{"kind":"boolean","data":1}`, "expected boolean", "/data")
}

func TestEncodeDecodeNonAddressableValues(t *testing.T) {
	type withTime struct {
		At  time.Time
		Any any
	}
	value := map[string]withTime{"a": {At: testDate, Any: withTime{At: testDate}}}
	encoded, err := arri.EncodeJSON(value, arri.EncodingOptions{})
	if err != nil {
		t.Fatal(err)
	}
	expected := `{"a":{"at":"2001-01-01T16:00:00.000Z","any":{"at":"2001-01-01T16:00:00.000Z","any":null}}}`
	if string(encoded) != expected {
		t.Fatalf("expected %s. got %s", expected, encoded)
	}
}
