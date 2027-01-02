package arri

import (
	"errors"
	"fmt"
	"reflect"
	"strings"
	"sync"

	"github.com/iancoleman/strcase"
	"github.com/modiimedia/arri/languages/go/go-core/utils"
)

// Embed this in a struct to turn it into a tagged union.
// Every other field is a variant and must be a pointer. The non-nil field is the active variant.
//
// The JSON layout is configured with tags on the embedded field:
//   - no tags: externally tagged `{"rectangle":{"width":10}}`
//   - `tagKey:"shape"`: internally tagged `{"shape":"rectangle","width":10}`
//   - `tagKey:"kind" valueKey:"data"`: adjacently tagged `{"kind":"rectangle","data":{"width":10}}`
//
// Variant names default to the field name with the key casing applied. Use the `tag` tag to override it.
//
//	type Shape struct {
//		arri.Union `tagKey:"shape"`
//		Rectangle  *Rectangle
//		Circle     *Circle `tag:"CIRCLE"`
//	}
type Union struct{}

type unionVariant struct {
	FieldIndex int
	FieldName  string
	// the explicitly specified tag. when empty the tag is derived from the field name
	Tag string
}

type unionInfo struct {
	TagKey   string
	ValueKey string
	Variants []unionVariant
	// index of the variant to encode when no variant is set. -1 if every variant is recursive
	FallbackIndex int
}

func (u *unionInfo) isInternallyTagged() bool {
	return len(u.TagKey) > 0 && len(u.ValueKey) == 0
}

func (v unionVariant) tagName(keyCasing KeyCasing) string {
	if len(v.Tag) > 0 {
		return v.Tag
	}
	switch keyCasing {
	case KeyCasingPascalCase:
		return v.FieldName
	case KeyCasingSnakeCase:
		return strcase.ToSnake(v.FieldName)
	default:
		return strcase.ToLowerCamel(v.FieldName)
	}
}

type unionCacheEntry struct {
	info *unionInfo
	err  error
}

var unionCache sync.Map

// Returns nil when t isn't a union struct.
// Structs using the deprecated `discriminator` tags are treated as internally tagged unions.
func getUnionInfo(t reflect.Type) (*unionInfo, error) {
	if t.Kind() != reflect.Struct {
		return nil, nil
	}
	if cached, ok := unionCache.Load(t); ok {
		entry := cached.(unionCacheEntry)
		return entry.info, entry.err
	}
	info, err := parseUnionStruct(t)
	if info != nil && err == nil {
		info.FallbackIndex = -1
		for i, variant := range info.Variants {
			if !isRecursiveType(t.Field(variant.FieldIndex).Type.Elem(), []reflect.Type{t}) {
				info.FallbackIndex = i
				break
			}
		}
	}
	unionCache.Store(t, unionCacheEntry{info: info, err: err})
	return info, err
}

var unionType = reflect.TypeFor[Union]()
var discriminatorKeyType = reflect.TypeFor[DiscriminatorKey]()

func parseUnionStruct(t reflect.Type) (*unionInfo, error) {
	isUnion := false
	isLegacy := false
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		if field.Type == unionType {
			isUnion = true
		}
		if field.Type == discriminatorKeyType || len(field.Tag.Get("discriminator")) > 0 {
			isLegacy = true
		}
	}
	if isUnion && isLegacy {
		return nil, fmt.Errorf("%s cannot use arri.Union alongside the deprecated \"discriminator\" tags", t.String())
	}
	if isLegacy {
		return parseLegacyDiscriminatorStruct(t)
	}
	if !isUnion {
		return nil, nil
	}
	info := &unionInfo{}
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		if field.Type == unionType {
			info.TagKey = strings.TrimSpace(field.Tag.Get("tagKey"))
			info.ValueKey = strings.TrimSpace(field.Tag.Get("valueKey"))
			continue
		}
		if !field.IsExported() {
			continue
		}
		if field.Type.Kind() != reflect.Ptr {
			return nil, fmt.Errorf("union variant %s.%s must be a pointer", t.String(), field.Name)
		}
		info.Variants = append(info.Variants, unionVariant{
			FieldIndex: i,
			FieldName:  field.Name,
			Tag:        strings.TrimSpace(field.Tag.Get("tag")),
		})
	}
	if len(info.ValueKey) > 0 && len(info.TagKey) == 0 {
		return nil, fmt.Errorf("%s has a \"valueKey\" without a \"tagKey\". \"valueKey\" can only be used alongside \"tagKey\"", t.String())
	}
	if len(info.Variants) == 0 {
		return nil, fmt.Errorf("%s must have at least one variant", t.String())
	}
	return info, nil
}

func parseLegacyDiscriminatorStruct(t reflect.Type) (*unionInfo, error) {
	info := &unionInfo{TagKey: "type"}
	for i := 0; i < t.NumField(); i++ {
		field := t.Field(i)
		if field.Type == discriminatorKeyType {
			discriminatorKey := strings.TrimSpace(field.Tag.Get("discriminatorKey"))
			if len(discriminatorKey) > 0 {
				info.TagKey = discriminatorKey
			}
			continue
		}
		discriminatorValue := field.Tag.Get("discriminator")
		if len(discriminatorValue) == 0 {
			return nil, fmt.Errorf("%s.%s is missing the \"discriminator\" tag. all discriminator subtypes must have the \"discriminator\" tag", t.String(), field.Name)
		}
		if field.Type.Kind() != reflect.Ptr || field.Type.Elem().Kind() != reflect.Struct {
			return nil, fmt.Errorf("%s.%s must be a pointer to a struct. all fields in discriminator structs must be a pointer to a struct", t.String(), field.Name)
		}
		info.Variants = append(info.Variants, unionVariant{
			FieldIndex: i,
			FieldName:  field.Name,
			Tag:        discriminatorValue,
		})
	}
	if len(info.Variants) == 0 {
		return nil, errors.New("cannot create discriminator schema for an empty struct")
	}
	return info, nil
}

// A type is recursive when its zero value can't be encoded without looping back to itself.
// Pointers, slices, maps, and nullable / optional values encode as null or empty so they never recurse.
func isRecursiveType(t reflect.Type, visited []reflect.Type) bool {
	if t.Kind() != reflect.Struct || t.Name() == "Time" || isNullableOrOptionalStruct(t) {
		return false
	}
	for _, v := range visited {
		if v == t {
			return true
		}
	}
	visited = append(visited, t)
	union, err := parseUnionStruct(t)
	if err != nil {
		return false
	}
	if union != nil {
		for _, variant := range union.Variants {
			if !isRecursiveType(t.Field(variant.FieldIndex).Type.Elem(), visited) {
				return false
			}
		}
		return true
	}
	for i := 0; i < t.NumField(); i++ {
		if isRecursiveType(t.Field(i).Type, visited) {
			return true
		}
	}
	return false
}

func isNullableOrOptionalStruct(t reflect.Type) bool {
	return strings.HasPrefix(t.Name(), "Nullable[") || strings.HasPrefix(t.Name(), "Option[")
}

//// Type Definitions ////

func unionToTypeDef(typeId Option[string], input reflect.Type, info *unionInfo, context TypeDefContext) (*TypeDef, error) {
	variants := OrderedMap[TypeDef]{}
	for _, variant := range info.Variants {
		field := input.Field(variant.FieldIndex)
		tag := variant.tagName(context.KeyCasing)
		if variants.Get(tag) != nil {
			return nil, fmt.Errorf("error at %s. %s has more than one variant with the tag \"%s\"", context.InstancePath, input.String(), tag)
		}
		var instancePath string
		if typeId.IsNone() {
			instancePath = context.InstancePath + "/" + tag
		} else {
			instancePath = "/" + typeId.Unwrap() + "/" + tag
		}
		enumValues, enumName := enumOptionsFromField(&field)
		variantDef, err := typeToTypeDef(
			field.Type.Elem(),
			context.copyWith(
				Some(context.CurrentDepth+1),
				None[[]string](),
				Some(instancePath),
				Some(context.SchemaPath+"/union/"+tag),
				Some(None[bool]()),
				enumValues,
				enumName,
			),
		)
		if err != nil {
			return nil, err
		}
		if info.isInternallyTagged() {
			if variantDef.Properties.IsNone() {
				return nil, fmt.Errorf("error at %s. %s.%s must be a pointer to a struct. internally tagged union variants must be objects", instancePath, input.String(), field.Name)
			}
			if variantDef.IsNullable.UnwrapOr(false) {
				return nil, fmt.Errorf("error at %s. %s.%s cannot be nullable. internally tagged union variants cannot be nullable", instancePath, input.String(), field.Name)
			}
			if variantDef.Properties.Value.Get(info.TagKey) != nil ||
				(variantDef.OptionalProperties.IsSome() && variantDef.OptionalProperties.Value.Get(info.TagKey) != nil) {
				return nil, fmt.Errorf("error at %s. %s.%s has a property named \"%s\" which conflicts with the union's tagKey", instancePath, input.String(), field.Name, info.TagKey)
			}
		}
		applyFieldMetadata(&field, variantDef)
		variants.Set(tag, *variantDef)
	}
	result := &TypeDef{
		Union:      Some(variants),
		IsNullable: context.IsNullable,
		Metadata:   Some(TypeDefMetadata{Id: typeId}),
	}
	if len(info.TagKey) > 0 {
		result.TagKey = Some(info.TagKey)
	}
	if len(info.ValueKey) > 0 {
		result.ValueKey = Some(info.ValueKey)
	}
	return result, nil
}

//// Encoding ////

type unionVariantEncoder struct {
	fieldIndex int
	fieldName  string
	// everything written before the variant's value, e.g. `{"shape":"rectangle"` or `{"rectangle":`
	prefix []byte
	encode encodeFn
	// for internally tagged unions: the variant's fields, written after the tag
	fields *structEncoderPlan
	path   pathSegment
}

func (c *encoderCompiler) unionEncoder(t reflect.Type, info *unionInfo) encodeFn {
	variants := make([]unionVariantEncoder, len(info.Variants))
	for i, variant := range info.Variants {
		field := t.Field(variant.FieldIndex)
		tag := variant.tagName(c.keyCasing)
		ve := unionVariantEncoder{fieldIndex: variant.FieldIndex, fieldName: variant.FieldName}
		ve.prefix = append(ve.prefix, '{')
		switch {
		case info.isInternallyTagged():
			AppendNormalizedString(&ve.prefix, info.TagKey)
			ve.prefix = append(ve.prefix, ':')
			AppendNormalizedString(&ve.prefix, tag)
			ve.path = pathSegment{kind: segmentNone}
			elem := field.Type.Elem()
			if elem.Kind() != reflect.Struct || elem.Implements(arriModelType) || utils.IsNullableType(elem) {
				message := fmt.Sprintf("%s.%s must be a pointer to a struct. internally tagged union variants must be objects", t.String(), field.Name)
				ve.encode = func(e *encodeState, v reflect.Value) error {
					return fmt.Errorf("error at %+v. %s", e.instancePath(), message)
				}
			} else {
				ve.fields = c.structPlan(elem)
			}
		case len(info.TagKey) > 0:
			AppendNormalizedString(&ve.prefix, info.TagKey)
			ve.prefix = append(ve.prefix, ':')
			AppendNormalizedString(&ve.prefix, tag)
			ve.prefix = append(ve.prefix, ',')
			AppendNormalizedString(&ve.prefix, info.ValueKey)
			ve.prefix = append(ve.prefix, ':')
			ve.path = pathSegment{kind: segmentName, text: info.ValueKey}
		default:
			AppendNormalizedString(&ve.prefix, tag)
			ve.prefix = append(ve.prefix, ':')
			ve.path = pathSegment{kind: segmentName, text: tag}
		}
		variants[i] = ve
		if ve.fields == nil && ve.encode == nil {
			variants[i].encode = c.compile(field.Type.Elem(), enumValuesOf(&field))
		}
	}
	fallbackIndex := info.FallbackIndex
	return func(e *encodeState, v reflect.Value) error {
		active := -1
		for i := range variants {
			if v.Field(variants[i].fieldIndex).IsNil() {
				continue
			}
			if active >= 0 {
				return fmt.Errorf(
					"error at %+v. %s has more than one variant set (%s and %s). only one union variant can be set at a time",
					e.instancePath(),
					t.String(),
					variants[active].fieldName,
					variants[i].fieldName,
				)
			}
			active = i
		}
		var value reflect.Value
		if active >= 0 {
			value = v.Field(variants[active].fieldIndex).Elem()
		} else {
			if fallbackIndex < 0 {
				return fmt.Errorf("error at %+v. no variant of %s is set and every variant is recursive so there is no fallback", e.instancePath(), t.String())
			}
			active = fallbackIndex
			value = reflect.New(t.Field(variants[active].fieldIndex).Type.Elem()).Elem()
		}
		variant := &variants[active]
		if err := e.enter(); err != nil {
			return err
		}
		defer e.leave()
		e.buf = append(e.buf, variant.prefix...)
		e.push(variant.path)
		var err error
		if variant.fields != nil {
			if err = e.enter(); err == nil {
				err = variant.fields.encodeFields(e, value, true)
				e.leave()
			}
		} else {
			err = variant.encode(e, value)
		}
		e.pop()
		if err != nil {
			return err
		}
		e.buf = append(e.buf, '}')
		return nil
	}
}

//// Decoding ////

type unionVariantDecoder struct {
	fieldIndex int
	tag        string
	elemType   reflect.Type
	decode     decodeFn
	path       pathSegment
}

type unionDecoderPlan struct {
	info     *unionInfo
	variants []unionVariantDecoder
}

func (c *decoderCompiler) unionDecoder(t reflect.Type, info *unionInfo) decodeFn {
	plan := &unionDecoderPlan{info: info, variants: make([]unionVariantDecoder, len(info.Variants))}
	for i, variant := range info.Variants {
		field := t.Field(variant.FieldIndex)
		tag := variant.tagName(c.keyCasing)
		vd := unionVariantDecoder{fieldIndex: variant.FieldIndex, tag: tag, elemType: field.Type.Elem()}
		switch {
		case info.isInternallyTagged():
			vd.path = pathSegment{kind: segmentNone, schema: "/union/" + tag}
		case len(info.ValueKey) > 0:
			vd.path = pathSegment{kind: segmentName, text: info.ValueKey, schema: "/union/" + tag}
		default:
			vd.path = pathSegment{kind: segmentName, text: tag, schema: "/union/" + tag}
		}
		plan.variants[i] = vd
		plan.variants[i].decode = c.compile(field.Type.Elem(), enumValuesOf(&field))
	}
	return plan.decode
}

func (p *unionDecoderPlan) variantFor(tag []byte) int {
	for i := range p.variants {
		if p.variants[i].tag == string(tag) {
			return i
		}
	}
	return -1
}

func (p *unionDecoderPlan) decode(s *decodeState, v reflect.Value) bool {
	if s.peek() != '{' {
		return s.mismatch("expected object")
	}
	if !s.enter() {
		return false
	}
	defer s.leave()
	if len(p.info.TagKey) == 0 {
		return p.decodeExternal(s, v)
	}
	objectStart := s.pos
	// find the tag, and for adjacently tagged unions the value, wherever they are in the object
	tagIndex := -1
	var tag string
	hasTag := false
	valueStart := -1
	s.pos++
	s.skipWhitespace()
	if s.peek() == '}' {
		s.pos++
	} else {
		for {
			s.skipWhitespace()
			key, ok := s.readStringBytes()
			if !ok {
				return false
			}
			isTagKey := string(key) == p.info.TagKey
			isValueKey := len(p.info.ValueKey) > 0 && string(key) == p.info.ValueKey
			if !s.colon() {
				return false
			}
			if isTagKey && s.peek() == '"' {
				value, ok := s.readStringBytes()
				if !ok {
					return false
				}
				hasTag = true
				tag = string(value)
				tagIndex = p.variantFor(value)
			} else {
				if isValueKey {
					valueStart = s.pos
				}
				s.skipValue()
				if s.aborted {
					return false
				}
			}
			more, ok := s.nextMember('}')
			if !ok {
				return false
			}
			if !more {
				break
			}
		}
	}
	objectEnd := s.pos
	if !hasTag {
		s.push(pathSegment{kind: segmentName, text: p.info.TagKey, schema: "/tagKey"})
		s.fail("missing union tag \"" + p.info.TagKey + "\"")
		s.pop()
		return false
	}
	if tagIndex < 0 {
		s.push(pathSegment{kind: segmentName, text: p.info.TagKey, schema: "/union"})
		s.fail("\"" + tag + "\" is not a valid union variant")
		s.pop()
		return false
	}
	if p.info.isInternallyTagged() {
		// the variant decodes the whole object, skipping the tag as a key it doesn't know
		s.pos = objectStart
	} else {
		if valueStart < 0 {
			s.push(pathSegment{kind: segmentName, text: p.info.ValueKey, schema: "/valueKey"})
			s.fail("missing union value \"" + p.info.ValueKey + "\"")
			s.pop()
			return false
		}
		s.pos = valueStart
	}
	ok := p.decodeVariant(s, v, tagIndex)
	s.pos = objectEnd
	return ok
}

// `{"tag":value}`: the only key is the tag
func (p *unionDecoderPlan) decodeExternal(s *decodeState, v reflect.Value) bool {
	s.pos++
	s.skipWhitespace()
	if s.peek() == '}' {
		s.pos++
		s.fail("expected an object with exactly one key")
		return false
	}
	key, ok := s.readStringBytes()
	if !ok {
		return false
	}
	tagIndex := p.variantFor(key)
	tag := string(key)
	if !s.colon() {
		return false
	}
	if tagIndex < 0 {
		s.skipValue()
	} else {
		ok = p.decodeVariant(s, v, tagIndex)
	}
	if s.aborted {
		return false
	}
	more, valid := s.nextMember('}')
	if !valid {
		return false
	}
	if more {
		// the rest of the object is checked, then the union reported once
		for more && valid {
			s.skipWhitespace()
			if _, valid = s.readStringBytes(); !valid {
				return false
			}
			if !s.colon() {
				return false
			}
			s.skipValue()
			if s.aborted {
				return false
			}
			more, valid = s.nextMember('}')
		}
		if !valid {
			return false
		}
		s.fail("expected an object with exactly one key")
		return false
	}
	if tagIndex < 0 {
		s.push(pathSegment{kind: segmentNone, schema: "/union"})
		s.fail("\"" + tag + "\" is not a valid union variant")
		s.pop()
		return false
	}
	return ok
}

func (p *unionDecoderPlan) decodeVariant(s *decodeState, v reflect.Value, index int) bool {
	variant := &p.variants[index]
	value := reflect.New(variant.elemType)
	s.push(variant.path)
	ok := variant.decode(s, value.Elem())
	s.pop()
	if !ok {
		return false
	}
	for _, other := range p.variants {
		v.Field(other.fieldIndex).SetZero()
	}
	v.Field(variant.fieldIndex).Set(value)
	return true
}
