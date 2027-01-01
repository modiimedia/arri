package arri

import (
	"fmt"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/modiimedia/arri/languages/go/go-core/utils"
)

// EncodeJSON encodes input as JSON the way arri's type definitions describe it
func EncodeJSON(input any, options EncodingOptions) ([]byte, error) {
	v := reflect.ValueOf(input)
	if !v.IsValid() {
		return []byte("null"), nil
	}
	e := getEncodeState(options)
	defer putEncodeState(e)
	if !v.CanAddr() && (v.Kind() == reflect.Struct || v.Kind() == reflect.Array) {
		// an addressable copy lets fields such as timestamps be read without copying each one
		addressable := reflect.New(v.Type()).Elem()
		addressable.Set(v)
		v = addressable
	}
	if err := encoderFor(v.Type(), e.keyCasing)(e, v); err != nil {
		return nil, err
	}
	return slices.Clone(e.buf), nil
}

//// Encoding state ////

type encodeState struct {
	buf       []byte
	keyCasing KeyCasing
	maxDepth  uint32
	depth     uint32
	// only turned into a string for error messages
	path []pathSegment
}

var encodeStatePool = sync.Pool{New: func() any {
	return &encodeState{buf: make([]byte, 0, 1024), path: make([]pathSegment, 0, 16)}
}}

func getEncodeState(options EncodingOptions) *encodeState {
	e := encodeStatePool.Get().(*encodeState)
	e.buf = e.buf[:0]
	e.keyCasing = normalizeKeyCasing(options.KeyCasing)
	e.maxDepth = options.MaxDepth
	if e.maxDepth == 0 {
		e.maxDepth = defaultMaxDepth
	}
	e.depth = 0
	e.path = e.path[:0]
	return e
}

func putEncodeState(e *encodeState) {
	// don't hold on to the buffer of an unusually large value
	if cap(e.buf) > 64*1024 {
		e.buf = make([]byte, 0, 1024)
	}
	encodeStatePool.Put(e)
}

func (e *encodeState) push(segment pathSegment) { e.path = append(e.path, segment) }
func (e *encodeState) pop()                     { e.path = e.path[:len(e.path)-1] }

func (e *encodeState) instancePath() string {
	return joinInstancePath("", e.path)
}

func (e *encodeState) enter() error {
	e.depth++
	if e.depth > e.maxDepth {
		return fmt.Errorf("max depth of %+v exceeded", e.maxDepth)
	}
	return nil
}

func (e *encodeState) leave() { e.depth-- }

//// Encoders ////

// Types in this package that encode straight into the buffer
type nativeEncoder interface {
	encodeNative(e *encodeState) error
}

var nativeEncoderType = reflect.TypeFor[nativeEncoder]()

type encodeFn func(e *encodeState, v reflect.Value) error

var encoderCache sync.Map // codecKey -> encodeFn

// The encoder for t, built once per type and key casing
func encoderFor(t reflect.Type, keyCasing KeyCasing) encodeFn {
	key := codecKey{t, keyCasing}
	if fn, ok := encoderCache.Load(key); ok {
		return fn.(encodeFn)
	}
	c := &encoderCompiler{keyCasing: keyCasing, inProgress: map[reflect.Type]*encodeFn{}}
	fn := c.compile(t, nil)
	actual, _ := encoderCache.LoadOrStore(key, fn)
	return actual.(encodeFn)
}

type encoderCompiler struct {
	keyCasing  KeyCasing
	inProgress map[reflect.Type]*encodeFn
}

// enum is the allowed values from a field's enum tag, as for decoding
func (c *encoderCompiler) compile(t reflect.Type, enum []string) encodeFn {
	if enum == nil {
		if fn, ok := encoderCache.Load(codecKey{t, c.keyCasing}); ok {
			return fn.(encodeFn)
		}
		if pending, ok := c.inProgress[t]; ok {
			return func(e *encodeState, v reflect.Value) error { return (*pending)(e, v) }
		}
		var fn encodeFn
		c.inProgress[t] = &fn
		fn = c.build(t, nil)
		delete(c.inProgress, t)
		return fn
	}
	return c.build(t, enum)
}

func (c *encoderCompiler) build(t reflect.Type, enum []string) encodeFn {
	if t == timeType {
		return encodeTimestamp
	}
	switch t.Kind() {
	case reflect.String:
		if enum != nil {
			return enumEncoder(enum)
		}
		return encodeString
	case reflect.Bool:
		return encodeBool
	case reflect.Float32:
		return floatEncoder(32)
	case reflect.Float64:
		return floatEncoder(64)
	case reflect.Int8, reflect.Int16, reflect.Int32:
		return encodeSmallInt
	case reflect.Uint8, reflect.Uint16, reflect.Uint32:
		return encodeSmallUint
	case reflect.Int64, reflect.Int:
		return encodeLargeInt
	case reflect.Uint64, reflect.Uint:
		return encodeLargeUint
	case reflect.Struct:
		if utils.IsNullableType(t) {
			return c.nullableEncoder(t, enum)
		}
		if t.Implements(nativeEncoderType) {
			return func(e *encodeState, v reflect.Value) error {
				return v.Interface().(nativeEncoder).encodeNative(e)
			}
		}
		if t.Implements(arriModelType) {
			return encodeModel
		}
		union, err := getUnionInfo(t)
		if err != nil {
			return func(e *encodeState, v reflect.Value) error {
				return fmt.Errorf("error at %+v. %w", e.instancePath(), err)
			}
		}
		if union != nil {
			return c.unionEncoder(t, union)
		}
		return c.structPlan(t).encode
	case reflect.Slice, reflect.Array:
		return c.sliceEncoder(t)
	case reflect.Map:
		return c.mapEncoder(t)
	case reflect.Ptr:
		return c.pointerEncoder(t, enum)
	case reflect.Interface:
		return encodeInterface
	}
	return func(e *encodeState, v reflect.Value) error {
		return fmt.Errorf("error at %+v. cannot encode a value of type %s", e.instancePath(), t.String())
	}
}

func encodeString(e *encodeState, v reflect.Value) error {
	AppendNormalizedString(&e.buf, v.String())
	return nil
}

// A value outside the enum is written as the first value
func enumEncoder(values []string) encodeFn {
	return func(e *encodeState, v reflect.Value) error {
		value := v.String()
		if !slices.Contains(values, value) {
			value = values[0]
		}
		AppendNormalizedString(&e.buf, value)
		return nil
	}
}

func encodeBool(e *encodeState, v reflect.Value) error {
	e.buf = strconv.AppendBool(e.buf, v.Bool())
	return nil
}

func floatEncoder(bitSize int) encodeFn {
	return func(e *encodeState, v reflect.Value) error {
		e.buf = strconv.AppendFloat(e.buf, v.Float(), 'f', -1, bitSize)
		return nil
	}
}

func encodeSmallInt(e *encodeState, v reflect.Value) error {
	e.buf = strconv.AppendInt(e.buf, v.Int(), 10)
	return nil
}

func encodeSmallUint(e *encodeState, v reflect.Value) error {
	e.buf = strconv.AppendUint(e.buf, v.Uint(), 10)
	return nil
}

// int64 and uint64 travel as strings, since JSON numbers can't hold them exactly
func encodeLargeInt(e *encodeState, v reflect.Value) error {
	e.buf = append(e.buf, '"')
	e.buf = strconv.AppendInt(e.buf, v.Int(), 10)
	e.buf = append(e.buf, '"')
	return nil
}

func encodeLargeUint(e *encodeState, v reflect.Value) error {
	e.buf = append(e.buf, '"')
	e.buf = strconv.AppendUint(e.buf, v.Uint(), 10)
	e.buf = append(e.buf, '"')
	return nil
}

func encodeTimestamp(e *encodeState, v reflect.Value) error {
	var value time.Time
	if v.CanAddr() {
		value = *(*time.Time)(v.Addr().UnsafePointer())
	} else {
		value = v.Interface().(time.Time)
	}
	e.buf = append(e.buf, '"')
	e.buf = appendTimestamp(e.buf, value)
	e.buf = append(e.buf, '"')
	return nil
}

const timestampLayout = "2006-01-02T15:04:05.000Z"

// Writes t in UTC as timestampLayout. The same as t.UTC().AppendFormat(b, timestampLayout), without
// reading the layout on every call.
func appendTimestamp(b []byte, t time.Time) []byte {
	t = t.UTC()
	year, month, day := t.Date()
	if year < 0 || year > 9999 {
		// AppendFormat's output for years that don't fit in four digits
		return t.AppendFormat(b, timestampLayout)
	}
	hour, minute, second := t.Clock()
	millisecond := t.Nanosecond() / 1e6
	var out [24]byte
	put2 := func(i int, n int) {
		out[i] = byte('0' + n/10)
		out[i+1] = byte('0' + n%10)
	}
	put2(0, year/100)
	put2(2, year%100)
	out[4] = '-'
	put2(5, int(month))
	out[7] = '-'
	put2(8, day)
	out[10] = 'T'
	put2(11, hour)
	out[13] = ':'
	put2(14, minute)
	out[16] = ':'
	put2(17, second)
	out[19] = '.'
	out[20] = byte('0' + millisecond/100)
	put2(21, millisecond%100)
	out[23] = 'Z'
	return append(b, out[:]...)
}

func encodeModel(e *encodeState, v reflect.Value) error {
	result, err := v.Interface().(ArriModel).EncodeJSON(EncodingOptions{KeyCasing: e.keyCasing, MaxDepth: e.maxDepth})
	if err != nil {
		return err
	}
	e.buf = append(e.buf, result...)
	return nil
}

func encodeInterface(e *encodeState, v reflect.Value) error {
	if !v.IsValid() || v.IsNil() {
		e.buf = append(e.buf, "null"...)
		return nil
	}
	inner := v.Elem()
	return encoderFor(inner.Type(), e.keyCasing)(e, inner)
}

func (c *encoderCompiler) pointerEncoder(t reflect.Type, enum []string) encodeFn {
	elem := c.compile(t.Elem(), enum)
	return func(e *encodeState, v reflect.Value) error {
		if v.IsNil() {
			e.buf = append(e.buf, "null"...)
			return nil
		}
		return elem(e, v.Elem())
	}
}

func (c *encoderCompiler) nullableEncoder(t reflect.Type, enum []string) encodeFn {
	value := c.compile(t.Field(0).Type, enum)
	return func(e *encodeState, v reflect.Value) error {
		if !v.Field(1).Bool() {
			e.buf = append(e.buf, "null"...)
			return nil
		}
		return value(e, v.Field(0))
	}
}

// A nil slice is written as []
func (c *encoderCompiler) sliceEncoder(t reflect.Type) encodeFn {
	elem := c.compile(t.Elem(), nil)
	return func(e *encodeState, v reflect.Value) error {
		if err := e.enter(); err != nil {
			return err
		}
		defer e.leave()
		e.buf = append(e.buf, '[')
		for i := 0; i < v.Len(); i++ {
			if i > 0 {
				e.buf = append(e.buf, ',')
			}
			e.push(pathSegment{kind: segmentIndex, index: i})
			err := elem(e, v.Index(i))
			e.pop()
			if err != nil {
				return err
			}
		}
		e.buf = append(e.buf, ']')
		return nil
	}
}

// Keys are written in sorted order, so the output is the same every time
func (c *encoderCompiler) mapEncoder(t reflect.Type) encodeFn {
	if t.Key().Kind() != reflect.String {
		return func(e *encodeState, v reflect.Value) error {
			return fmt.Errorf("error at %+v, map keys must be strings", e.instancePath())
		}
	}
	value := c.compile(t.Elem(), nil)
	type entry struct {
		key   string
		value reflect.Value
	}
	return func(e *encodeState, v reflect.Value) error {
		if err := e.enter(); err != nil {
			return err
		}
		defer e.leave()
		entries := make([]entry, 0, v.Len())
		iter := v.MapRange()
		for iter.Next() {
			entries = append(entries, entry{iter.Key().String(), iter.Value()})
		}
		slices.SortFunc(entries, func(a, b entry) int { return strings.Compare(a.key, b.key) })
		e.buf = append(e.buf, '{')
		for i, item := range entries {
			if i > 0 {
				e.buf = append(e.buf, ',')
			}
			AppendNormalizedString(&e.buf, item.key)
			e.buf = append(e.buf, ':')
			e.push(pathSegment{kind: segmentName, text: item.key})
			err := value(e, item.value)
			e.pop()
			if err != nil {
				return err
			}
		}
		e.buf = append(e.buf, '}')
		return nil
	}
}

//// Structs ////

type fieldEncoder struct {
	index int
	// `"key":`
	prefix []byte
	encode encodeFn
	path   pathSegment
	// an Option: left out when it's unset
	isOptional bool
}

type structEncoderPlan struct {
	fields []fieldEncoder
}

func (c *encoderCompiler) structPlan(t reflect.Type) *structEncoderPlan {
	plan := &structEncoderPlan{}
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		if !field.IsExported() {
			continue
		}
		name := utils.GetSerialKey(&field, c.keyCasing)
		prefix := []byte{}
		AppendNormalizedString(&prefix, name)
		prefix = append(prefix, ':')
		fe := fieldEncoder{index: i, prefix: prefix, path: pathSegment{kind: segmentName, text: name}}
		valueType := field.Type
		if valueType.Kind() == reflect.Struct && utils.IsOptionalType(valueType) {
			fe.isOptional = true
			valueType = valueType.Field(0).Type
		}
		plan.fields = append(plan.fields, fe)
		plan.fields[len(plan.fields)-1].encode = c.compile(valueType, enumValuesOf(&field))
	}
	return plan
}

func (p *structEncoderPlan) encode(e *encodeState, v reflect.Value) error {
	if err := e.enter(); err != nil {
		return err
	}
	defer e.leave()
	e.buf = append(e.buf, '{')
	if err := p.encodeFields(e, v, false); err != nil {
		return err
	}
	e.buf = append(e.buf, '}')
	return nil
}

// Writes the fields without the braces. hasKeys is true when something was already written, such
// as an internally tagged union's tag.
func (p *structEncoderPlan) encodeFields(e *encodeState, v reflect.Value, hasKeys bool) error {
	for i := range p.fields {
		field := &p.fields[i]
		value := v.Field(field.index)
		if field.isOptional {
			if !value.Field(1).Bool() {
				continue
			}
			value = value.Field(0)
		}
		if hasKeys {
			e.buf = append(e.buf, ',')
		}
		hasKeys = true
		e.buf = append(e.buf, field.prefix...)
		e.push(field.path)
		err := field.encode(e, value)
		e.pop()
		if err != nil {
			return err
		}
	}
	return nil
}
