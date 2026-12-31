package arri

import (
	"fmt"
	"iter"
	"strings"
)

// The headers that map to fields of specific message types, in canonical order. They cannot be used
// as custom headers.
var ReservedHeaders = []string{
	"req-id",
	"content-type",
	"accept",
	"client-version",
	"msg-id",
	"last-msg-id",
	"heartbeat-interval",
	"reason",
}

// Header keys starting with this prefix are reserved for transport bindings (e.g. the HTTP binding's
// `arri-connection-id`). They cannot be used as custom headers.
//
// Bindings should name any headers they define using this prefix so that they never collide with
// user defined headers. Bindings are also responsible for rejecting custom headers that collide with
// names their underlying transport treats specially (e.g. `host` or `content-length` for HTTP).
const BindingHeaderPrefix = "arri-"

// Reports whether a lowercase header key is one of [ReservedHeaders].
func IsReservedHeader(lowercaseKey string) bool {
	switch lowercaseKey {
	case "req-id", "content-type", "accept", "client-version", "msg-id", "last-msg-id", "heartbeat-interval", "reason":
		return true
	}
	return false
}

// Reports whether a lowercase header key starts with [BindingHeaderPrefix].
func IsBindingHeader(lowercaseKey string) bool {
	return strings.HasPrefix(lowercaseKey, BindingHeaderPrefix)
}

// Reports whether key is a valid header key: one or more HTTP token characters. Header keys are
// case-insensitive, and are encoded lowercase.
func IsValidHeaderKey(key string) bool {
	if len(key) == 0 {
		return false
	}
	for i := 0; i < len(key); i++ {
		if !isTokenByte(key[i]) {
			return false
		}
	}
	return true
}

func isTokenByte(b byte) bool {
	if b >= 'a' && b <= 'z' || b >= 'A' && b <= 'Z' || b >= '0' && b <= '9' {
		return true
	}
	switch b {
	case '!', '#', '$', '%', '&', '\'', '*', '+', '.', '^', '_', '`', '|', '~', '-':
		return true
	}
	return false
}

// Reports whether value only contains printable ASCII characters (0x20-0x7E) and tabs.
func IsValidHeaderValue(value string) bool {
	for i := 0; i < len(value); i++ {
		if !isValidHeadLineByte(value[i]) {
			return false
		}
	}
	return true
}

func isValidHeadLineByte(b byte) bool {
	return b == '\t' || (b >= 0x20 && b <= 0x7e)
}

// Removes leading and trailing whitespace from a header value. Only spaces and tabs count as
// whitespace.
func TrimHeaderValue(value string) string {
	return strings.Trim(value, " \t")
}

// The custom headers of a message.
//
// Enforces Arri's header rules:
//
//   - Keys are case-insensitive and are stored lowercase.
//   - Keys must be valid HTTP token characters.
//   - Reserved keys (see [ReservedHeaders]) cannot be used.
//   - Keys starting with `arri-` are reserved for transport bindings (see [BindingHeaderPrefix]).
//   - Values have leading and trailing spaces and tabs removed.
//   - Values may only contain printable ASCII characters and tabs.
//
// Headers keep the order they were added in, which is the order they're encoded in. The zero value
// is empty and ready to use. Headers are not safe for concurrent use.
type Headers struct {
	entries []headerEntry
}

type headerEntry struct {
	key   string
	value string
}

// Creates headers from key/value pairs, in order. Fails on the first invalid pair. A key that appears
// more than once has its values joined with ", ".
func NewHeaders(pairs ...[2]string) (Headers, error) {
	h := Headers{}
	for _, pair := range pairs {
		if err := h.Append(pair[0], pair[1]); err != nil {
			return Headers{}, err
		}
	}
	return h, nil
}

func (h *Headers) indexOf(lowercaseKey string) int {
	for i, entry := range h.entries {
		if entry.key == lowercaseKey {
			return i
		}
	}
	return -1
}

// Returns the value of a header, and whether it is present.
func (h Headers) Get(key string) (string, bool) {
	i := h.indexOf(strings.ToLower(key))
	if i < 0 {
		return "", false
	}
	return h.entries[i].value, true
}

func (h Headers) Has(key string) bool {
	return h.indexOf(strings.ToLower(key)) >= 0
}

// Sets a header, replacing any existing value.
func (h *Headers) Set(key string, value string) error {
	normalizedKey, normalizedValue, err := validateHeader(key, value)
	if err != nil {
		return err
	}
	if i := h.indexOf(normalizedKey); i >= 0 {
		h.entries[i].value = normalizedValue
		return nil
	}
	h.entries = append(h.entries, headerEntry{key: normalizedKey, value: normalizedValue})
	return nil
}

// Adds a value to a header. If the header already exists the values are joined with ", ".
func (h *Headers) Append(key string, value string) error {
	normalizedKey, normalizedValue, err := validateHeader(key, value)
	if err != nil {
		return err
	}
	if i := h.indexOf(normalizedKey); i >= 0 {
		h.entries[i].value = h.entries[i].value + ", " + normalizedValue
		return nil
	}
	h.entries = append(h.entries, headerEntry{key: normalizedKey, value: normalizedValue})
	return nil
}

func (h *Headers) Delete(key string) {
	if i := h.indexOf(strings.ToLower(key)); i >= 0 {
		h.entries = append(h.entries[:i], h.entries[i+1:]...)
	}
}

func (h Headers) Len() int {
	return len(h.entries)
}

// Every header as a lowercase key and its value, in order.
func (h Headers) All() iter.Seq2[string, string] {
	return func(yield func(string, string) bool) {
		for _, entry := range h.entries {
			if !yield(entry.key, entry.value) {
				return
			}
		}
	}
}

// Returns a copy that doesn't share storage with h.
func (h Headers) Clone() Headers {
	if len(h.entries) == 0 {
		return Headers{}
	}
	entries := make([]headerEntry, len(h.entries))
	copy(entries, h.entries)
	return Headers{entries: entries}
}

// The headers as a map of lowercase keys to values. The order is lost.
func (h Headers) ToMap() map[string]string {
	result := make(map[string]string, len(h.entries))
	for _, entry := range h.entries {
		result[entry.key] = entry.value
	}
	return result
}

// setValidated adds a header that the caller has already validated and normalized, and that isn't
// present yet.
func (h *Headers) setValidated(lowercaseKey string, value string) {
	h.entries = append(h.entries, headerEntry{key: lowercaseKey, value: value})
}

// The error returned when a header key or value breaks Arri's header rules.
type InvalidHeaderError struct {
	Key     string
	Message string
}

func (e *InvalidHeaderError) Error() string {
	return e.Message
}

func validateHeader(key string, value string) (string, string, error) {
	if !IsValidHeaderKey(key) {
		return "", "", &InvalidHeaderError{
			Key:     key,
			Message: fmt.Sprintf("Invalid header key %q. Header keys may only contain valid HTTP token characters.", key),
		}
	}
	normalizedKey := strings.ToLower(key)
	if IsReservedHeader(normalizedKey) {
		return "", "", &InvalidHeaderError{
			Key:     normalizedKey,
			Message: fmt.Sprintf("%q is a reserved header and cannot be used as a custom header.", normalizedKey),
		}
	}
	if IsBindingHeader(normalizedKey) {
		return "", "", &InvalidHeaderError{
			Key:     normalizedKey,
			Message: fmt.Sprintf("%q cannot be used as a custom header. Header keys starting with %q are reserved for transport bindings.", normalizedKey, BindingHeaderPrefix),
		}
	}
	normalizedValue := TrimHeaderValue(value)
	if !IsValidHeaderValue(normalizedValue) {
		return "", "", &InvalidHeaderError{
			Key:     normalizedKey,
			Message: fmt.Sprintf("Invalid value for header %q. Header values may only contain printable ASCII characters and tabs.", normalizedKey),
		}
	}
	return normalizedKey, normalizedValue, nil
}
