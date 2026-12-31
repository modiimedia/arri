package arriserver_test

import (
	"testing"

	arriserver "github.com/modiimedia/arri/languages/go/go-server"
)

func TestFormatServicePath(t *testing.T) {
	result := arriserver.FormatServicePath("foo")
	expectedResult := "foo"
	if result != expectedResult {
		t.Errorf("Expected %s. Got %s", expectedResult, result)
	}
	// TODO: this test will pass when issue #179 get's fixed
	// result = arriserver.FormatServicePath("v1.foo")
	// expectedResult = "v1/foo"
	// if result != expectedResult {
	// 	t.Errorf("Expected %s. Got %s", expectedResult, result)
	// }
	result = arriserver.FormatServicePath("users.metadata.userMessages")
	expectedResult = "users/metadata/user-messages"
	if result != "users/metadata/user-messages" {
		t.Errorf("Expected %s. Got %s", expectedResult, result)
	}
}
