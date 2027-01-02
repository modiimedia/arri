package arri_test

import (
	"encoding/json"
	"reflect"
	"testing"
	"unicode/utf8"

	arri "github.com/modiimedia/arri/languages/go/go-core"
)

// Decoding into any must accept exactly what encoding/json accepts, and produce the same value
func FuzzDecodeAny(f *testing.F) {
	seeds := []string{
		`{"a":[1,2.5,-3e10,true,false,null],"b":{"c":"d\"e\u00e9\ud83d\ude00"}}`,
		`[]`, `{}`, `"x"`, `0`, `-0.0e+1`, `null`, `[1,]`, `{"a":1,}`, `01`, `"\x"`, `1.`, `.5`, `[1 2]`, `{"a" 1}`,
	}
	for _, seed := range seeds {
		f.Add([]byte(seed))
	}
	f.Fuzz(func(t *testing.T, data []byte) {
		var expected any
		expectedErr := json.Unmarshal(data, &expected)
		var result any
		err := arri.DecodeJSON(data, &result, arri.EncodingOptions{MaxDepth: 10000})
		if len(data) == 0 || isAllWhitespace(data) {
			return
		}
		if !utf8.Valid(data) {
			// encoding/json replaces invalid UTF-8. arri rejects it, as encoding/json/v2 does
			if err == nil {
				t.Fatalf("%q: accepted invalid UTF-8", data)
			}
			return
		}
		if (expectedErr == nil) != (err == nil) {
			t.Fatalf("%q: encoding/json error %v, arri error %+v", data, expectedErr, err)
		}
		if err == nil && !reflect.DeepEqual(expected, result) {
			t.Fatalf("%q: encoding/json %#v, arri %#v", data, expected, result)
		}
	})
}

func isAllWhitespace(data []byte) bool {
	for _, c := range data {
		if c != ' ' && c != '\t' && c != '\n' && c != '\r' {
			return false
		}
	}
	return true
}
