package arri

import (
	"fmt"
	"reflect"
	"strconv"
	"sync"
	"time"
	"unicode/utf8"
	"unsafe"

	"github.com/modiimedia/arri/languages/go/go-core/utils"
	"github.com/tidwall/gjson"
)

type DecoderError struct {
	Errors []ValidationError
}

func (e DecoderError) Code() uint32 {
	return 400
}

func (e DecoderError) Error() string {
	if len(e.Errors) == 0 {
		return "Invalid input."
	}
	msg := "Invalid input. Affected properties ["

	for i := 0; i < len(e.Errors); i++ {
		if i > 0 {
			msg += ", "
		}
		err := e.Errors[i]
		msg += err.InstancePath
		if err.InstancePath == "" && err.SchemaPath == "" {
			return err.Message
		}
	}
	msg += "]"
	return msg
}

func (e DecoderError) Data() Option[any] {
	return Some[any](e)
}

func (e DecoderError) EncodeJSON(options EncodingOptions) ([]byte, error) {
	return EncodeJSON(e.Errors, options)
}

func NewDecoderError(errors []ValidationError) DecoderError {
	return DecoderError{Errors: errors}
}

type ValidationError struct {
	Message      string `json:"message"`
	InstancePath string `json:"instancePath"`
	SchemaPath   string `json:"schemaPath"`
}

func NewValidationError(message string, instancePath string, schemaPath string) ValidationError {
	return ValidationError{
		Message:      message,
		InstancePath: instancePath,
		SchemaPath:   schemaPath,
	}
}

// What an [ArriModel]'s DecodeJSON gets: where the value is, and where to report errors
type DecoderContext struct {
	MaxDepth     uint32
	CurrentDepth uint32
	InstancePath string
	SchemaPath   string
	EnumValues   []string
	KeyCasing    KeyCasing
	Errors       []ValidationError
}

type EncodingOptions struct {
	KeyCasing KeyCasing
	MaxDepth  uint32
}

func NewSerializationOptions(keyCasing KeyCasing, maxDepth uint32) EncodingOptions {
	return EncodingOptions{KeyCasing: keyCasing, MaxDepth: maxDepth}
}

const defaultMaxDepth = 200

func normalizeKeyCasing(keyCasing KeyCasing) KeyCasing {
	if keyCasing == "" {
		return KeyCasingCamelCase
	}
	return keyCasing
}

// DecodeJSON decodes data into v, and validates it against v's type: every problem found is
// reported, each with its instance path and schema path.
func DecodeJSON[T any](data []byte, v *T, options EncodingOptions) *DecoderError {
	s := getDecodeState(data, options)
	defer putDecodeState(s)
	s.skipWhitespace()
	if s.pos >= len(s.data) {
		t := reflect.TypeFor[T]()
		if utils.IsNullableTypeOrPointer(t) || utils.IsOptionalType(t) {
			return nil
		}
		err := NewDecoderError([]ValidationError{NewValidationError("expected JSON input but received nothing", "", "")})
		return &err
	}
	target := reflect.ValueOf(v).Elem()
	ok := decoderFor(target.Type(), s.keyCasing)(s, target)
	if !s.aborted {
		s.skipWhitespace()
		if s.pos < len(s.data) {
			s.syntaxError(fmt.Sprintf("unexpected data after the JSON value at offset %d", s.pos))
		}
	}
	if len(s.errors) > 0 {
		err := NewDecoderError(s.errors)
		s.errors = nil // handed to the caller
		return &err
	}
	if !ok {
		err := NewDecoderError([]ValidationError{})
		return &err
	}
	return nil
}

//// Decoding state ////

type pathSegmentKind uint8

const (
	segmentName  pathSegmentKind = iota // adds "/" + text to the instance path
	segmentIndex                        // adds "/" + index to the instance path
	segmentNone                         // adds nothing to the instance path
)

// One step of the path to the value being decoded or encoded. Paths are only turned into strings
// when an error is reported.
type pathSegment struct {
	kind   pathSegmentKind
	text   string
	index  int
	schema string
}

func joinInstancePath(base string, path []pathSegment) string {
	result := base
	for _, segment := range path {
		switch segment.kind {
		case segmentName:
			result += "/" + segment.text
		case segmentIndex:
			result += "/" + strconv.Itoa(segment.index)
		}
	}
	return result
}

func joinSchemaPath(base string, path []pathSegment) string {
	result := base
	for _, segment := range path {
		result += segment.schema
	}
	return result
}

type decodeState struct {
	data      []byte
	pos       int
	keyCasing KeyCasing
	maxDepth  uint32
	depth     uint32
	// where the decoded value sits when an ArriModel decodes through the native decoder
	baseInstancePath string
	baseSchemaPath   string
	path             []pathSegment
	errors           []ValidationError
	// set once the input turned out not to be JSON: decoding stops
	aborted bool
	// holds unescaped strings
	scratch []byte
}

var decodeStatePool = sync.Pool{New: func() any {
	return &decodeState{path: make([]pathSegment, 0, 16)}
}}

func getDecodeState(data []byte, options EncodingOptions) *decodeState {
	s := decodeStatePool.Get().(*decodeState)
	s.data = data
	s.pos = 0
	s.keyCasing = normalizeKeyCasing(options.KeyCasing)
	s.maxDepth = options.MaxDepth
	if s.maxDepth == 0 {
		s.maxDepth = defaultMaxDepth
	}
	s.depth = 0
	s.baseInstancePath = ""
	s.baseSchemaPath = ""
	s.path = s.path[:0]
	s.errors = nil
	s.aborted = false
	return s
}

func putDecodeState(s *decodeState) {
	s.data = nil
	s.errors = nil
	if cap(s.scratch) > 64*1024 {
		s.scratch = nil
	}
	decodeStatePool.Put(s)
}

func (s *decodeState) push(segment pathSegment) { s.path = append(s.path, segment) }
func (s *decodeState) pop()                     { s.path = s.path[:len(s.path)-1] }

func (s *decodeState) instancePath() string {
	return joinInstancePath(s.baseInstancePath, s.path)
}

func (s *decodeState) schemaPath() string {
	return joinSchemaPath(s.baseSchemaPath, s.path)
}

func (s *decodeState) fail(message string) {
	s.errors = append(s.errors, NewValidationError(message, s.instancePath(), s.schemaPath()))
}

// Reports that the input isn't JSON, and stops decoding
func (s *decodeState) syntaxError(message string) {
	s.abort("invalid JSON: " + message)
}

// Reports a problem that stops decoding
func (s *decodeState) abort(message string) {
	if s.aborted {
		return
	}
	s.aborted = true
	s.fail(message)
}

func (s *decodeState) unexpected() {
	if s.pos >= len(s.data) {
		s.syntaxError("unexpected end of input")
		return
	}
	s.syntaxError(fmt.Sprintf("unexpected character %q at offset %d", s.data[s.pos], s.pos))
}

// Reports a value of the wrong type, then skips it so decoding can carry on
func (s *decodeState) mismatch(message string) bool {
	s.fail(message)
	s.skipValue()
	return false
}

func (s *decodeState) enter() bool {
	s.depth++
	if s.depth > s.maxDepth {
		s.depth--
		s.fail("exceeded max depth")
		s.skipValue()
		return false
	}
	return true
}

func (s *decodeState) leave() { s.depth-- }

//// Scanner ////

func (s *decodeState) skipWhitespace() {
	for s.pos < len(s.data) {
		switch s.data[s.pos] {
		case ' ', '\t', '\n', '\r':
			s.pos++
		default:
			return
		}
	}
}

func (s *decodeState) peek() byte {
	if s.pos < len(s.data) {
		return s.data[s.pos]
	}
	return 0
}

// The name the previous gjson-based decoder gave each JSON type, kept for error messages
func (s *decodeState) jsonTypeName() string {
	switch s.peek() {
	case '"':
		return "String"
	case 't':
		return "True"
	case 'f':
		return "False"
	case 'n':
		return "Null"
	case '{', '[':
		return "JSON"
	default:
		return "Number"
	}
}

func (s *decodeState) literal(word string) bool {
	end := s.pos + len(word)
	if end > len(s.data) || string(s.data[s.pos:end]) != word {
		s.unexpected()
		return false
	}
	s.pos = end
	return true
}

// Reads a string. The result aliases the input or s.scratch, so it's only valid until the next
// read: copy it to keep it.
func (s *decodeState) readStringBytes() ([]byte, bool) {
	if s.peek() != '"' {
		s.unexpected()
		return nil, false
	}
	start := s.pos + 1
	var nonASCII byte
	for i := start; i < len(s.data); i++ {
		c := s.data[i]
		nonASCII |= c
		if c == '"' {
			s.pos = i + 1
			result := s.data[start:i]
			if nonASCII >= utf8.RuneSelf && !utf8.Valid(result) {
				s.pos = start - 1
				s.syntaxError(fmt.Sprintf("invalid UTF-8 in the string at offset %d", start-1))
				return nil, false
			}
			return result, true
		}
		if c == '\\' {
			return s.readEscapedString(start, i)
		}
		if c < 0x20 {
			s.pos = i
			s.syntaxError(fmt.Sprintf("control character in a string at offset %d", i))
			return nil, false
		}
	}
	s.pos = len(s.data)
	s.syntaxError("unexpected end of input")
	return nil, false
}

func (s *decodeState) readEscapedString(start int, i int) ([]byte, bool) {
	out := append(s.scratch[:0], s.data[start:i]...)
	for i < len(s.data) {
		c := s.data[i]
		switch {
		case c == '"':
			s.pos = i + 1
			s.scratch = out
			if !utf8.Valid(out) {
				s.pos = start - 1
				s.syntaxError(fmt.Sprintf("invalid UTF-8 in the string at offset %d", start-1))
				return nil, false
			}
			return out, true
		case c < 0x20:
			s.pos = i
			s.syntaxError(fmt.Sprintf("control character in a string at offset %d", i))
			return nil, false
		case c != '\\':
			out = append(out, c)
			i++
			continue
		}
		if i+1 >= len(s.data) {
			break
		}
		switch s.data[i+1] {
		case '"', '\\', '/':
			out = append(out, s.data[i+1])
			i += 2
		case 'b':
			out = append(out, '\b')
			i += 2
		case 'f':
			out = append(out, '\f')
			i += 2
		case 'n':
			out = append(out, '\n')
			i += 2
		case 'r':
			out = append(out, '\r')
			i += 2
		case 't':
			out = append(out, '\t')
			i += 2
		case 'u':
			r, ok := parseHex4(s.data, i+2)
			if !ok {
				s.pos = i
				s.syntaxError(fmt.Sprintf("invalid \\u escape at offset %d", i))
				return nil, false
			}
			i += 6
			if r >= 0xD800 && r < 0xDC00 {
				// a high surrogate: combine it with the low surrogate that should follow
				if i+1 < len(s.data) && s.data[i] == '\\' && s.data[i+1] == 'u' {
					if low, ok := parseHex4(s.data, i+2); ok && low >= 0xDC00 && low < 0xE000 {
						r = 0x10000 + (r-0xD800)<<10 + (low - 0xDC00)
						i += 6
					} else {
						r = 0xFFFD
					}
				} else {
					r = 0xFFFD
				}
			} else if r >= 0xDC00 && r < 0xE000 {
				r = 0xFFFD
			}
			out = appendRune(out, r)
		default:
			s.pos = i
			s.syntaxError(fmt.Sprintf("invalid escape at offset %d", i))
			return nil, false
		}
	}
	s.pos = len(s.data)
	s.syntaxError("unexpected end of input")
	return nil, false
}

func parseHex4(data []byte, start int) (rune, bool) {
	if start+4 > len(data) {
		return 0, false
	}
	var r rune
	for _, c := range data[start : start+4] {
		switch {
		case c >= '0' && c <= '9':
			r = r<<4 | rune(c-'0')
		case c >= 'a' && c <= 'f':
			r = r<<4 | rune(c-'a'+10)
		case c >= 'A' && c <= 'F':
			r = r<<4 | rune(c-'A'+10)
		default:
			return 0, false
		}
	}
	return r, true
}

func appendRune(out []byte, r rune) []byte {
	var buf [4]byte
	n := encodeRune(buf[:], r)
	return append(out, buf[:n]...)
}

func encodeRune(p []byte, r rune) int {
	switch {
	case r < 0x80:
		p[0] = byte(r)
		return 1
	case r < 0x800:
		p[0] = 0xC0 | byte(r>>6)
		p[1] = 0x80 | byte(r)&0x3F
		return 2
	case r < 0x10000:
		p[0] = 0xE0 | byte(r>>12)
		p[1] = 0x80 | byte(r>>6)&0x3F
		p[2] = 0x80 | byte(r)&0x3F
		return 3
	default:
		p[0] = 0xF0 | byte(r>>18)
		p[1] = 0x80 | byte(r>>12)&0x3F
		p[2] = 0x80 | byte(r>>6)&0x3F
		p[3] = 0x80 | byte(r)&0x3F
		return 4
	}
}

// Reads a number. Returns its text, and whether it's written as an integer (no fraction or
// exponent).
func (s *decodeState) readNumber() ([]byte, bool, bool) {
	start := s.pos
	i := s.pos
	data := s.data
	if i < len(data) && data[i] == '-' {
		i++
	}
	switch {
	case i < len(data) && data[i] == '0':
		i++
	case i < len(data) && data[i] >= '1' && data[i] <= '9':
		for i < len(data) && data[i] >= '0' && data[i] <= '9' {
			i++
		}
	default:
		s.pos = i
		s.unexpected()
		return nil, false, false
	}
	isInteger := true
	if i < len(data) && data[i] == '.' {
		isInteger = false
		i++
		digits := i
		for i < len(data) && data[i] >= '0' && data[i] <= '9' {
			i++
		}
		if i == digits {
			s.pos = i
			s.unexpected()
			return nil, false, false
		}
	}
	if i < len(data) && (data[i] == 'e' || data[i] == 'E') {
		isInteger = false
		i++
		if i < len(data) && (data[i] == '+' || data[i] == '-') {
			i++
		}
		digits := i
		for i < len(data) && data[i] >= '0' && data[i] <= '9' {
			i++
		}
		if i == digits {
			s.pos = i
			s.unexpected()
			return nil, false, false
		}
	}
	s.pos = i
	return data[start:i], isInteger, true
}

// Moves past one value without decoding it, checking that it's valid JSON
func (s *decodeState) skipValue() {
	if s.aborted {
		return
	}
	switch c := s.peek(); {
	case c == '"':
		s.readStringBytes()
	case c == '{':
		s.depth++
		defer func() { s.depth-- }()
		if s.depth > s.maxDepth+1 {
			s.abort("exceeded max depth")
			return
		}
		s.pos++
		s.skipWhitespace()
		if s.peek() == '}' {
			s.pos++
			return
		}
		for {
			s.skipWhitespace()
			if _, ok := s.readStringBytes(); !ok {
				return
			}
			if !s.colon() {
				return
			}
			s.skipValue()
			if s.aborted {
				return
			}
			if more, ok := s.nextMember('}'); !ok || !more {
				return
			}
		}
	case c == '[':
		s.depth++
		defer func() { s.depth-- }()
		if s.depth > s.maxDepth+1 {
			s.abort("exceeded max depth")
			return
		}
		s.pos++
		s.skipWhitespace()
		if s.peek() == ']' {
			s.pos++
			return
		}
		for {
			s.skipWhitespace()
			s.skipValue()
			if s.aborted {
				return
			}
			if more, ok := s.nextMember(']'); !ok || !more {
				return
			}
		}
	case c == 't':
		s.literal("true")
	case c == 'f':
		s.literal("false")
	case c == 'n':
		s.literal("null")
	case c == '-' || (c >= '0' && c <= '9'):
		s.readNumber()
	default:
		s.unexpected()
	}
}

func (s *decodeState) colon() bool {
	s.skipWhitespace()
	if s.peek() != ':' {
		s.unexpected()
		return false
	}
	s.pos++
	s.skipWhitespace()
	return true
}

// After a member of an object or array: true if another follows, false at the closing bracket
func (s *decodeState) nextMember(closing byte) (bool, bool) {
	s.skipWhitespace()
	switch s.peek() {
	case ',':
		s.pos++
		return true, true
	case closing:
		s.pos++
		return false, true
	}
	s.unexpected()
	return false, false
}

// For parsing number text without copying it. The string must not outlive the call.
func bytesToString(b []byte) string {
	if len(b) == 0 {
		return ""
	}
	return unsafe.String(&b[0], len(b))
}

//// Decoders ////

type decodeFn func(s *decodeState, v reflect.Value) bool

type codecKey struct {
	t         reflect.Type
	keyCasing KeyCasing
}

var decoderCache sync.Map // codecKey -> decodeFn

// The decoder for t, built once per type and key casing
func decoderFor(t reflect.Type, keyCasing KeyCasing) decodeFn {
	key := codecKey{t, keyCasing}
	if fn, ok := decoderCache.Load(key); ok {
		return fn.(decodeFn)
	}
	c := &decoderCompiler{keyCasing: keyCasing, inProgress: map[reflect.Type]*decodeFn{}}
	fn := c.compile(t, nil)
	actual, _ := decoderCache.LoadOrStore(key, fn)
	return actual.(decodeFn)
}

type decoderCompiler struct {
	keyCasing KeyCasing
	// types being built, so recursive types refer to themselves
	inProgress map[reflect.Type]*decodeFn
}

var timeType = reflect.TypeFor[time.Time]()
var arriModelType = reflect.TypeFor[ArriModel]()

// Types in this package that decode straight from the input, rather than through gjson
type nativeDecoder interface {
	decodeNative(s *decodeState) bool
}

var nativeDecoderType = reflect.TypeFor[nativeDecoder]()

// enum is the allowed values from a field's enum tag. It applies to the string the field holds,
// through any Option, Nullable or pointer around it.
func (c *decoderCompiler) compile(t reflect.Type, enum []string) decodeFn {
	if enum == nil {
		if fn, ok := decoderCache.Load(codecKey{t, c.keyCasing}); ok {
			return fn.(decodeFn)
		}
		if pending, ok := c.inProgress[t]; ok {
			return func(s *decodeState, v reflect.Value) bool { return (*pending)(s, v) }
		}
		var fn decodeFn
		c.inProgress[t] = &fn
		fn = c.build(t, nil)
		delete(c.inProgress, t)
		return fn
	}
	return c.build(t, enum)
}

func (c *decoderCompiler) build(t reflect.Type, enum []string) decodeFn {
	if t == timeType {
		return decodeTimestamp
	}
	switch t.Kind() {
	case reflect.String:
		if enum != nil {
			return enumDecoder(enum)
		}
		return decodeString
	case reflect.Bool:
		return decodeBool
	case reflect.Float32:
		return decodeFloat32
	case reflect.Float64:
		return decodeFloat64
	case reflect.Int8:
		return smallIntDecoder(INT8_MIN, INT8_MAX)
	case reflect.Int16:
		return smallIntDecoder(INT16_MIN, INT16_MAX)
	case reflect.Int32:
		return smallIntDecoder(INT32_MIN, INT32_MAX)
	case reflect.Uint8:
		return smallUintDecoder(UINT8_MAX)
	case reflect.Uint16:
		return smallUintDecoder(UINT16_MAX)
	case reflect.Uint32:
		return smallUintDecoder(UINT32_MAX)
	case reflect.Int64, reflect.Int:
		return decodeLargeInt
	case reflect.Uint64, reflect.Uint:
		return decodeLargeUint
	case reflect.Struct:
		if utils.IsOptionalType(t) {
			return c.optionDecoder(t, enum)
		}
		if utils.IsNullableTypeOrPointer(t) {
			return c.nullableDecoder(t, enum)
		}
		if reflect.PointerTo(t).Implements(nativeDecoderType) {
			return func(s *decodeState, v reflect.Value) bool {
				return v.Addr().Interface().(nativeDecoder).decodeNative(s)
			}
		}
		if t.Implements(arriModelType) {
			return modelDecoder(enum)
		}
		union, err := getUnionInfo(t)
		if err != nil {
			message := err.Error()
			return func(s *decodeState, v reflect.Value) bool {
				if s.peek() != '{' {
					return s.mismatch("expected object")
				}
				return s.mismatch(message)
			}
		}
		if union != nil {
			return c.unionDecoder(t, union)
		}
		return c.structDecoder(t)
	case reflect.Slice:
		return c.sliceDecoder(t)
	case reflect.Map:
		if t.Key().Kind() != reflect.String {
			return unsupportedDecoder("map keys must be strings, not \"" + t.Key().Kind().String() + "\"")
		}
		return c.mapDecoder(t)
	case reflect.Ptr:
		return c.pointerDecoder(t, enum)
	case reflect.Interface:
		if t.NumMethod() == 0 {
			return decodeAny
		}
	}
	return unsupportedDecoder("unsupported type \"" + t.Kind().String() + "\"")
}

func unsupportedDecoder(message string) decodeFn {
	return func(s *decodeState, v reflect.Value) bool {
		return s.mismatch(message)
	}
}

func decodeString(s *decodeState, v reflect.Value) bool {
	if s.peek() != '"' {
		return s.mismatch("expected string got \"" + s.jsonTypeName() + "\"")
	}
	b, ok := s.readStringBytes()
	if !ok {
		return false
	}
	v.SetString(string(b))
	return true
}

func enumDecoder(values []string) decodeFn {
	message := "expected one of the following string values " + fmt.Sprintf("%+v", values)
	return func(s *decodeState, v reflect.Value) bool {
		if s.peek() != '"' {
			return s.mismatch(message)
		}
		b, ok := s.readStringBytes()
		if !ok {
			return false
		}
		for _, value := range values {
			if string(b) == value {
				v.SetString(value)
				return true
			}
		}
		s.fail(message)
		return false
	}
}

func decodeBool(s *decodeState, v reflect.Value) bool {
	switch s.peek() {
	case 't':
		if !s.literal("true") {
			return false
		}
		v.SetBool(true)
		return true
	case 'f':
		if !s.literal("false") {
			return false
		}
		v.SetBool(false)
		return true
	}
	return s.mismatch("expected boolean got \"" + s.jsonTypeName() + "\"")
}

func (s *decodeState) isNumberStart() bool {
	c := s.peek()
	return c == '-' || (c >= '0' && c <= '9')
}

func (s *decodeState) readFloat() (float64, bool) {
	text, _, ok := s.readNumber()
	if !ok {
		return 0, false
	}
	value, err := strconv.ParseFloat(bytesToString(text), 64)
	if err != nil {
		// only out of range values get here: the text is a valid number
		s.fail("expected number got " + string(text))
		return 0, false
	}
	return value, true
}

func decodeFloat64(s *decodeState, v reflect.Value) bool {
	if !s.isNumberStart() {
		return s.mismatch("expected number got \"" + s.jsonTypeName() + "\"")
	}
	value, ok := s.readFloat()
	if !ok {
		return false
	}
	v.SetFloat(value)
	return true
}

func decodeFloat32(s *decodeState, v reflect.Value) bool {
	if !s.isNumberStart() {
		return s.mismatch("expected number got \"" + s.jsonTypeName() + "\"")
	}
	value, ok := s.readFloat()
	if !ok {
		return false
	}
	if value > FLOAT32_MAX || value < FLOAT32_MIN {
		s.fail("expected 32bit float got " + fmt.Sprint(value))
		return false
	}
	v.SetFloat(value)
	return true
}

// Reads an integer written without a fraction or exponent. Reports numbers that aren't integers.
func (s *decodeState) readInteger() (int64, string, bool) {
	text, isInteger, ok := s.readNumber()
	if !ok {
		return 0, "", false
	}
	if !isInteger {
		value, err := strconv.ParseFloat(bytesToString(text), 64)
		if err != nil || value != float64(int64(value)) {
			s.fail("expected an integer got " + string(text))
			return 0, "", false
		}
		return int64(value), "", true
	}
	value, err := strconv.ParseInt(bytesToString(text), 10, 64)
	if err != nil {
		return 0, string(text), false
	}
	return value, "", true
}

func smallIntDecoder(min int64, max int64) decodeFn {
	rangeMessage := fmt.Sprintf("expected number between %d and %d got ", min, max)
	return func(s *decodeState, v reflect.Value) bool {
		if !s.isNumberStart() {
			return s.mismatch("expected number got \"" + s.jsonTypeName() + "\"")
		}
		value, tooLarge, ok := s.readInteger()
		if !ok {
			if tooLarge != "" {
				s.fail(rangeMessage + tooLarge)
			}
			return false
		}
		if value < min || value > max {
			s.fail(rangeMessage + strconv.FormatInt(value, 10))
			return false
		}
		v.SetInt(value)
		return true
	}
}

func smallUintDecoder(max int64) decodeFn {
	rangeMessage := fmt.Sprintf("expected number between 0 and %d got ", max)
	return func(s *decodeState, v reflect.Value) bool {
		if !s.isNumberStart() {
			return s.mismatch("expected number got \"" + s.jsonTypeName() + "\"")
		}
		value, tooLarge, ok := s.readInteger()
		if !ok {
			if tooLarge != "" {
				s.fail(rangeMessage + tooLarge)
			}
			return false
		}
		if value < 0 || value > max {
			s.fail(rangeMessage + strconv.FormatInt(value, 10))
			return false
		}
		v.SetUint(uint64(value))
		return true
	}
}

// int64 and uint64 travel as strings, since JSON numbers can't hold them exactly
func decodeLargeInt(s *decodeState, v reflect.Value) bool {
	if s.peek() != '"' {
		return s.mismatch("expected stringified number got \"" + s.jsonTypeName() + "\"")
	}
	b, ok := s.readStringBytes()
	if !ok {
		return false
	}
	value, err := strconv.ParseInt(bytesToString(b), 10, 64)
	if err != nil {
		s.fail(err.Error())
		return false
	}
	v.SetInt(value)
	return true
}

func decodeLargeUint(s *decodeState, v reflect.Value) bool {
	if s.peek() != '"' {
		return s.mismatch("expected stringified number got \"" + s.jsonTypeName() + "\"")
	}
	b, ok := s.readStringBytes()
	if !ok {
		return false
	}
	value, err := strconv.ParseUint(bytesToString(b), 10, 64)
	if err != nil {
		s.fail(err.Error())
		return false
	}
	v.SetUint(value)
	return true
}

func decodeTimestamp(s *decodeState, v reflect.Value) bool {
	if s.peek() != '"' {
		return s.mismatch("expected RFC3339 date string got \"" + s.jsonTypeName() + "\"")
	}
	b, ok := s.readStringBytes()
	if !ok {
		return false
	}
	value, err := time.ParseInLocation(time.RFC3339, bytesToString(b), time.UTC)
	if err != nil {
		s.fail(err.Error())
		return false
	}
	if v.CanAddr() {
		*(*time.Time)(v.Addr().UnsafePointer()) = value
	} else {
		v.Set(reflect.ValueOf(value))
	}
	return true
}

func decodeAny(s *decodeState, v reflect.Value) bool {
	if s.peek() == 'n' {
		if !s.literal("null") {
			return false
		}
		v.SetZero()
		return true
	}
	value, ok := s.readAny()
	if !ok {
		return false
	}
	v.Set(reflect.ValueOf(&value).Elem())
	return true
}

// Reads any JSON value as the types encoding/json uses: map[string]any, []any, string, float64,
// bool or nil
func (s *decodeState) readAny() (any, bool) {
	switch c := s.peek(); {
	case c == '"':
		b, ok := s.readStringBytes()
		return string(b), ok
	case c == 't':
		return true, s.literal("true")
	case c == 'f':
		return false, s.literal("false")
	case c == 'n':
		return nil, s.literal("null")
	case c == '-' || (c >= '0' && c <= '9'):
		return s.readFloat()
	case c == '[':
		if !s.enter() {
			return nil, false
		}
		defer s.leave()
		s.pos++
		result := []any{}
		s.skipWhitespace()
		if s.peek() == ']' {
			s.pos++
			return result, true
		}
		for {
			s.skipWhitespace()
			item, ok := s.readAny()
			if !ok {
				return nil, false
			}
			result = append(result, item)
			more, ok := s.nextMember(']')
			if !ok {
				return nil, false
			}
			if !more {
				return result, true
			}
		}
	case c == '{':
		if !s.enter() {
			return nil, false
		}
		defer s.leave()
		s.pos++
		result := map[string]any{}
		s.skipWhitespace()
		if s.peek() == '}' {
			s.pos++
			return result, true
		}
		for {
			s.skipWhitespace()
			key, ok := s.readStringBytes()
			if !ok {
				return nil, false
			}
			name := string(key)
			if !s.colon() {
				return nil, false
			}
			item, ok := s.readAny()
			if !ok {
				return nil, false
			}
			result[name] = item
			more, ok := s.nextMember('}')
			if !ok {
				return nil, false
			}
			if !more {
				return result, true
			}
		}
	}
	s.unexpected()
	return nil, false
}

func (c *decoderCompiler) pointerDecoder(t reflect.Type, enum []string) decodeFn {
	elem := c.compile(t.Elem(), enum)
	elemType := t.Elem()
	return func(s *decodeState, v reflect.Value) bool {
		if s.peek() == 'n' {
			if !s.literal("null") {
				return false
			}
			v.SetZero()
			return true
		}
		if v.IsNil() {
			v.Set(reflect.New(elemType))
		}
		return elem(s, v.Elem())
	}
}

// Option[T] outside of a struct field, where there's no key to leave out
func (c *decoderCompiler) optionDecoder(t reflect.Type, enum []string) decodeFn {
	value := c.compile(t.Field(0).Type, enum)
	return func(s *decodeState, v reflect.Value) bool {
		if !value(s, v.Field(0)) {
			return false
		}
		v.Field(1).SetBool(true)
		return true
	}
}

func (c *decoderCompiler) nullableDecoder(t reflect.Type, enum []string) decodeFn {
	value := c.compile(t.Field(0).Type, enum)
	return func(s *decodeState, v reflect.Value) bool {
		if s.peek() == 'n' {
			if !s.literal("null") {
				return false
			}
			v.SetZero()
			return true
		}
		if !value(s, v.Field(0)) {
			return false
		}
		v.Field(1).SetBool(true)
		return true
	}
}

// A type with its own DecodeJSON. It gets the raw value through gjson, as [ArriModel] defines.
func modelDecoder(enum []string) decodeFn {
	return func(s *decodeState, v reflect.Value) bool {
		start := s.pos
		s.skipValue()
		if s.aborted {
			return false
		}
		raw := gjson.ParseBytes(s.data[start:s.pos])
		dc := DecoderContext{
			MaxDepth:     s.maxDepth,
			CurrentDepth: s.depth,
			InstancePath: s.instancePath(),
			SchemaPath:   s.schemaPath(),
			EnumValues:   enum,
			KeyCasing:    s.keyCasing,
		}
		ok := v.Interface().(ArriModel).DecodeJSON(&raw, v, &dc)
		s.errors = append(s.errors, dc.Errors...)
		return ok
	}
}

// Decodes a gjson value with the native decoder, for the gjson-based DecodeJSON of [ArriModel]
func decodeFromGjson(data *gjson.Result, target reflect.Value, dc *DecoderContext) bool {
	raw := []byte(data.Raw)
	if len(raw) == 0 {
		raw = []byte("null")
	}
	s := getDecodeState(raw, EncodingOptions{KeyCasing: dc.KeyCasing, MaxDepth: dc.MaxDepth})
	defer putDecodeState(s)
	s.depth = dc.CurrentDepth
	s.baseInstancePath = dc.InstancePath
	s.baseSchemaPath = dc.SchemaPath
	s.skipWhitespace()
	var decode decodeFn
	if len(dc.EnumValues) > 0 {
		c := &decoderCompiler{keyCasing: s.keyCasing, inProgress: map[reflect.Type]*decodeFn{}}
		decode = c.compile(target.Type(), dc.EnumValues)
	} else {
		decode = decoderFor(target.Type(), s.keyCasing)
	}
	ok := decode(s, target)
	dc.Errors = append(dc.Errors, s.errors...)
	return ok && len(s.errors) == 0
}

func (c *decoderCompiler) sliceDecoder(t reflect.Type) decodeFn {
	elem := c.compile(t.Elem(), nil)
	return func(s *decodeState, v reflect.Value) bool {
		v.SetZero()
		if s.peek() != '[' {
			return s.mismatch("expected array got \"" + s.jsonTypeName() + "\"")
		}
		if !s.enter() {
			return false
		}
		defer s.leave()
		s.pos++
		s.skipWhitespace()
		if s.peek() == ']' {
			s.pos++
			return true
		}
		ok := true
		for n := 0; ; n++ {
			if n == v.Cap() {
				// room for a few items at first, then the usual doubling
				if n == 0 {
					v.Grow(4)
				} else {
					v.Grow(1)
				}
			}
			v.SetLen(n + 1)
			s.skipWhitespace()
			s.push(pathSegment{kind: segmentIndex, index: n, schema: "/elements"})
			if !elem(s, v.Index(n)) {
				ok = false
			}
			s.pop()
			if s.aborted {
				return false
			}
			more, valid := s.nextMember(']')
			if !valid {
				return false
			}
			if !more {
				return ok
			}
		}
	}
}

func (c *decoderCompiler) mapDecoder(t reflect.Type) decodeFn {
	value := c.compile(t.Elem(), nil)
	keyType := t.Key()
	elemType := t.Elem()
	return func(s *decodeState, v reflect.Value) bool {
		v.SetZero()
		if s.peek() != '{' {
			return s.mismatch("expected object got \"" + s.jsonTypeName() + "\"")
		}
		if !s.enter() {
			return false
		}
		defer s.leave()
		result := reflect.MakeMap(t)
		v.Set(result)
		s.pos++
		s.skipWhitespace()
		if s.peek() == '}' {
			s.pos++
			return true
		}
		key := reflect.New(keyType).Elem()
		item := reflect.New(elemType).Elem()
		ok := true
		for {
			s.skipWhitespace()
			keyBytes, valid := s.readStringBytes()
			if !valid {
				return false
			}
			name := string(keyBytes)
			if !s.colon() {
				return false
			}
			item.SetZero()
			s.push(pathSegment{kind: segmentName, text: name, schema: "/values"})
			if value(s, item) {
				key.SetString(name)
				result.SetMapIndex(key, item)
			} else {
				ok = false
			}
			s.pop()
			if s.aborted {
				return false
			}
			more, valid := s.nextMember('}')
			if !valid {
				return false
			}
			if !more {
				return ok
			}
		}
	}
}

//// Structs ////

type fieldDecoder struct {
	name   string
	index  int
	decode decodeFn
	path   pathSegment
	// an Option: left unset when the key is missing
	isOptional bool
	// a missing key is fine: pointers and any were never required
	missingIsOk bool
}

type structDecoderPlan struct {
	fields []fieldDecoder
	// for structs with many fields. Smaller ones compare keys one by one.
	byName map[string]int
}

func (p *structDecoderPlan) fieldIndex(key []byte) int {
	if p.byName != nil {
		if i, ok := p.byName[string(key)]; ok {
			return i
		}
		return -1
	}
	for i := range p.fields {
		if p.fields[i].name == string(key) {
			return i
		}
	}
	return -1
}

func (c *decoderCompiler) structDecoder(t reflect.Type) decodeFn {
	plan := &structDecoderPlan{}
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		if !field.IsExported() {
			continue
		}
		name := utils.GetSerialKey(&field, c.keyCasing)
		enum := enumValuesOf(&field)
		fd := fieldDecoder{name: name, index: i}
		fieldType := field.Type
		if fieldType.Kind() == reflect.Struct && utils.IsOptionalType(fieldType) {
			fd.isOptional = true
			fd.path = pathSegment{kind: segmentName, text: name, schema: "/optionalProperties/" + name}
		} else {
			fd.path = pathSegment{kind: segmentName, text: name, schema: "/properties/" + name}
			fd.missingIsOk = fieldType.Kind() == reflect.Ptr || fieldType.Kind() == reflect.Interface
		}
		plan.fields = append(plan.fields, fd)
		// built after the field is added, so a field of the struct's own type finds it
		plan.fields[len(plan.fields)-1].decode = c.compile(fieldType, enum)
	}
	if len(plan.fields) > 8 {
		plan.byName = map[string]int{}
		for i, field := range plan.fields {
			plan.byName[field.name] = i
		}
	}
	return plan.decode
}

func (p *structDecoderPlan) decode(s *decodeState, v reflect.Value) bool {
	if s.peek() != '{' {
		return s.mismatch("expected object")
	}
	if !s.enter() {
		return false
	}
	defer s.leave()
	s.pos++
	var seenSmall uint64
	var seenLarge []bool
	if len(p.fields) > 64 {
		seenLarge = make([]bool, len(p.fields))
	}
	ok := true
	s.skipWhitespace()
	if s.peek() == '}' {
		s.pos++
	} else {
		for {
			s.skipWhitespace()
			key, valid := s.readStringBytes()
			if !valid {
				return false
			}
			index := p.fieldIndex(key)
			if !s.colon() {
				return false
			}
			if index < 0 {
				s.skipValue()
			} else {
				field := &p.fields[index]
				if seenLarge != nil {
					seenLarge[index] = true
				} else {
					seenSmall |= 1 << index
				}
				s.push(field.path)
				if !field.decode(s, v.Field(field.index)) {
					ok = false
				}
				s.pop()
			}
			if s.aborted {
				return false
			}
			more, valid := s.nextMember('}')
			if !valid {
				return false
			}
			if !more {
				break
			}
		}
	}
	for i := range p.fields {
		field := &p.fields[i]
		seen := false
		if seenLarge != nil {
			seen = seenLarge[i]
		} else {
			seen = seenSmall&(1<<i) != 0
		}
		if seen || field.isOptional || field.missingIsOk {
			continue
		}
		s.push(field.path)
		s.fail("missing required property")
		s.pop()
		ok = false
	}
	return ok
}

// The values of a field's enum tag, or nil
func enumValuesOf(field *reflect.StructField) []string {
	enumValues, _ := enumOptionsFromField(field)
	if enumValues.IsNone() || enumValues.Value.IsNone() {
		return nil
	}
	return enumValues.Value.Value
}

const (
	INT8_MAX    = 127
	INT8_MIN    = -128
	INT16_MAX   = 32767
	INT16_MIN   = -32768
	INT32_MAX   = 2147483647
	INT32_MIN   = -2147483648
	UINT8_MAX   = 255
	UINT16_MAX  = 65535
	UINT32_MAX  = 4294967295
	FLOAT32_MAX = 3.40282347e+38
	FLOAT32_MIN = -3.40282347e+38
)
