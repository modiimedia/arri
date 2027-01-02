//! Every kind of model survives a round trip

use arri_client::{
    chrono::{DateTime, Utc},
    serde_json, CallOptions,
};
use std::collections::BTreeMap;

use crate::common::*;
use crate::test_client::{
    self, ObjectWithEveryNullableType, ObjectWithEveryNullableTypeNestedArrayElementElement,
    ObjectWithEveryNullableTypeNestedObject, ObjectWithEveryNullableTypeNestedObjectData,
    ObjectWithEveryNullableTypeNestedObjectDataData, ObjectWithEveryNullableTypeObject,
    ObjectWithEveryOptionalType, ObjectWithEveryOptionalTypeNestedArrayElementElement,
    ObjectWithEveryOptionalTypeNestedObject, ObjectWithEveryOptionalTypeNestedObjectData,
    ObjectWithEveryOptionalTypeNestedObjectDataData, ObjectWithEveryType,
    ObjectWithEveryTypeNestedArrayElementElement, ObjectWithEveryTypeNestedObject,
    ObjectWithEveryTypeNestedObjectData, ObjectWithEveryTypeNestedObjectDataData,
    ObjectWithEveryTypeObject, ObjectWithPascalCaseKeys, ObjectWithSnakeCaseKeys,
    RecursiveObject,
};

crate::over_each_transport!(
    can_send_and_receive_objects,
    can_send_and_receive_objects_with_snake_case_keys,
    can_send_and_receive_objects_with_pascal_case_keys,
    can_send_and_receive_object_with_nullable_fields,
    can_send_and_receive_recursive_objects,
    can_send_and_receive_objects_with_kebab_case_keys,
    can_send_and_receive_recursive_unions_externally_tagged,
    can_send_and_receive_recursive_unions_internally_tagged,
    can_send_and_receive_recursive_unions_adjacently_tagged,
    can_send_and_receive_discriminators_with_empty_objects,
    can_send_and_receive_unions_with_get_requests,
    get_requests_url_encode_params,
    non_nullable_strings_can_be_set_to_null_in_get_requests,
    can_send_and_receive_union_variant_shapes,
    can_send_and_receive_union_variant_types,
    prefixed_client_can_send_and_receive_unions,
    can_send_and_receive_partial_objects,
    every_type_input_round_trips,
);

async fn every_type_input_round_trips(transport: &str) {
    let client = client(transport);
    let input = every_type_input();
    let result = client
        .tests
        .send_object(input.clone(), CallOptions::new())
        .await
        .unwrap();
    assert_eq!(result, input);
}

async fn can_send_and_receive_objects(transport: &str) {
    let client = client(transport);
    let target_date = DateTime::<Utc>::from_timestamp_millis(TARGET_MS).unwrap();
    let mut record = BTreeMap::<String, u64>::new();
    record.insert("A".to_string(), 1);
    record.insert("B".to_string(), 0);
    record.insert("\"C\"\t".to_string(), 1);
    let mut input = ObjectWithEveryType {
        any: serde_json::Value::String("hello world".to_string()),
        boolean: true,
        string: "hello world".to_string(),
        timestamp: target_date.fixed_offset(),
        float32: 1.5,
        float64: 1.5,
        int8: 1,
        uint8: 1,
        int16: 10,
        uint16: 10,
        int32: 100,
        uint32: 100,
        int64: 1000,
        uint64: 1000,
        enumerator: crate::test_client::ObjectWithEveryTypeEnumerator::C,
        array: vec![true, false, true],
        object: ObjectWithEveryTypeObject {
            string: "hello world".to_string(),
            boolean: true,
            timestamp: target_date.fixed_offset(),
        },
        record,
        union_external: crate::test_client::ObjectWithEveryTypeUnionExternal::Array(vec![
            "foo".to_string(),
            "bar".to_string(),
        ]),
        union_internal: crate::test_client::ObjectWithEveryTypeUnionInternal::Circle {
            radius: 15.5,
        },
        union_adjacent: crate::test_client::ObjectWithEveryTypeUnionAdjacent::Boolean(true),
        nested_object: ObjectWithEveryTypeNestedObject {
            id: "12345".to_string(),
            timestamp: target_date.fixed_offset(),
            data: ObjectWithEveryTypeNestedObjectData {
                id: "123456".to_string(),
                timestamp: target_date.fixed_offset(),
                data: ObjectWithEveryTypeNestedObjectDataData {
                    id: "1234567".to_string(),
                    timestamp: target_date.fixed_offset(),
                },
            },
        },
        nested_array: vec![vec![
            ObjectWithEveryTypeNestedArrayElementElement {
                id: "1A".to_string(),
                timestamp: target_date.fixed_offset(),
            },
            ObjectWithEveryTypeNestedArrayElementElement {
                id: "2A".to_string(),
                timestamp: target_date.fixed_offset(),
            },
            ObjectWithEveryTypeNestedArrayElementElement {
                id: "1B".to_string(),
                timestamp: target_date.fixed_offset(),
            },
        ]],
    };
    let result = client.tests.send_object(input.clone(), CallOptions::new()).await;
    assert_eq!(result.as_ref().unwrap(), &input.clone());
    input.nested_object.data.data.id = "different value".to_string();
    assert_ne!(result.as_ref().unwrap(), &input);
}

async fn can_send_and_receive_objects_with_snake_case_keys(transport: &str) {
    let client = client(transport);
    let target_date = DateTime::<Utc>::from_timestamp_millis(TARGET_MS).unwrap();
    let mut input = ObjectWithSnakeCaseKeys {
        created_at: target_date.fixed_offset(),
        display_name: "John Doe".to_string(),
        phone_number: None,
        email_address: Some("johndoe@gmail.com".to_string()),
        is_admin: Some(true),
        external_event: Some(
            test_client::ObjectWithSnakeCaseKeysExternalEvent::UserCreated(
                test_client::ObjectWithSnakeCaseKeysExternalEventUserCreatedValue {
                    user_id: "1".to_string(),
                },
            ),
        ),
        internal_event: test_client::ObjectWithSnakeCaseKeysInternalEvent::UserUpdated {
            user_id: "1".to_string(),
            updated_at: None,
        },
        adjacent_event: test_client::ObjectWithSnakeCaseKeysAdjacentEvent::UserCreated(
            test_client::ObjectWithSnakeCaseKeysAdjacentEventUserCreatedEventData {
                user_id: "1".to_string(),
            },
        ),
    };
    let result = client
        .tests
        .send_object_with_snake_case_keys(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.as_ref().unwrap(), &input.clone());
    input.display_name = "something else".to_string();
    assert_ne!(result.as_ref().unwrap(), &input);
}

async fn can_send_and_receive_objects_with_pascal_case_keys(transport: &str) {
    let client = client(transport);
    let target_date = DateTime::<Utc>::from_timestamp_millis(TARGET_MS).unwrap();
    let mut input = ObjectWithPascalCaseKeys {
        created_at: target_date.fixed_offset(),
        display_name: "John Doe".to_string(),
        phone_number: None,
        email_address: Some("johndoe@gmail.com".to_string()),
        is_admin: Some(true),
        external_event: Some(
            test_client::ObjectWithPascalCaseKeysExternalEvent::UserCreated(
                test_client::ObjectWithPascalCaseKeysExternalEventUserCreatedValue {
                    user_id: "1".to_string(),
                },
            ),
        ),
        internal_event: test_client::ObjectWithPascalCaseKeysInternalEvent::UserUpdated {
            user_id: "1".to_string(),
            updated_at: Some(target_date.fixed_offset()),
        },
        adjacent_event: test_client::ObjectWithPascalCaseKeysAdjacentEvent::UserUpdated(
            "hello".to_string(),
        ),
    };
    let result = client
        .tests
        .send_object_with_pascal_case_keys(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.as_ref().unwrap(), &input.clone());
    input.display_name = "something else".to_string();
    input.email_address = None;
    assert_ne!(result.as_ref().unwrap(), &input);
    let result2 = client
        .tests
        .send_object_with_pascal_case_keys(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result2.as_ref().unwrap(), &input);
}

async fn can_send_and_receive_object_with_nullable_fields(transport: &str) {
    let target_date = DateTime::from_timestamp_millis(TARGET_MS).unwrap();
    let client = client(transport);
    let all_null_input = ObjectWithEveryNullableType {
        any: serde_json::Value::Null,
        boolean: None,
        string: None,
        timestamp: None,
        float32: None,
        float64: None,
        int8: None,
        uint8: None,
        int16: None,
        uint16: None,
        int32: None,
        uint32: None,
        int64: None,
        uint64: None,
        enumerator: None,
        array: None,
        object: None,
        record: None,
        union_external: None,
        union_internal: None,
        union_adjacent: None,
        nested_object: None,
        nested_array: None,
    };
    let mut record = BTreeMap::<String, Option<u64>>::new();
    record.insert("A".to_string(), Some(1));
    record.insert("B".to_string(), Some(0));
    let mut no_null_input = ObjectWithEveryNullableType {
        any: serde_json::Value::Bool(true),
        boolean: Some(false),
        string: Some("hello world".to_string()),
        timestamp: Some(target_date.fixed_offset()),
        float32: Some(1.5),
        float64: Some(1.5),
        int8: Some(1),
        uint8: Some(1),
        int16: Some(10),
        uint16: Some(10),
        int32: Some(100),
        uint32: Some(100),
        int64: Some(1000),
        uint64: Some(1000),
        enumerator: Some(crate::test_client::ObjectWithEveryNullableTypeEnumerator::B),
        array: Some(vec![Some(true), Some(false), Some(true)]),
        object: Some(ObjectWithEveryNullableTypeObject {
            string: Some("hello world".to_string()),
            boolean: Some(true),
            timestamp: Some(target_date.fixed_offset()),
        }),
        record: Some(record),
        union_external: Some(
            crate::test_client::ObjectWithEveryNullableTypeUnionExternal::Boolean(true),
        ),
        union_internal: Some(
            crate::test_client::ObjectWithEveryNullableTypeUnionInternal::Circle {
                radius: 15.5,
            },
        ),
        union_adjacent: Some(
            crate::test_client::ObjectWithEveryNullableTypeUnionAdjacent::Boolean(true),
        ),
        nested_object: Some(ObjectWithEveryNullableTypeNestedObject {
            id: Some("1".to_string()),
            timestamp: Some(target_date.fixed_offset()),
            data: Some(ObjectWithEveryNullableTypeNestedObjectData {
                id: Some("2".to_string()),
                timestamp: Some(target_date.fixed_offset()),
                data: Some(ObjectWithEveryNullableTypeNestedObjectDataData {
                    id: Some("3".to_string()),
                    timestamp: Some(target_date.fixed_offset()),
                }),
            }),
        }),
        nested_array: Some(vec![Some(vec![
            Some(ObjectWithEveryNullableTypeNestedArrayElementElement {
                id: Some("1".to_string()),
                timestamp: Some(target_date.fixed_offset()),
            }),
            Some(ObjectWithEveryNullableTypeNestedArrayElementElement {
                id: Some("2".to_string()),
                timestamp: Some(target_date.fixed_offset()),
            }),
        ])]),
    };
    let all_null_result = client
        .tests
        .send_object_with_nullable_fields(all_null_input.clone(), CallOptions::new())
        .await;
    assert_eq!(
        all_null_result.as_ref().unwrap().clone(),
        all_null_input.clone()
    );
    let no_null_result = client
        .tests
        .send_object_with_nullable_fields(no_null_input.clone(), CallOptions::new())
        .await;
    assert_eq!(
        no_null_result.as_ref().unwrap().clone(),
        no_null_input.clone()
    );
    no_null_input.nested_array = Some(vec![Some(vec![Some(
        ObjectWithEveryNullableTypeNestedArrayElementElement {
            id: Some("4".to_string()),
            timestamp: None,
        },
    )])]);
    assert_ne!(
        no_null_result.as_ref().unwrap().clone(),
        no_null_input.clone()
    );
    let new_result = client
        .tests
        .send_object_with_nullable_fields(no_null_input.clone(), CallOptions::new())
        .await;
    assert_eq!(new_result.as_ref().unwrap().clone(), no_null_input);
}

async fn can_send_and_receive_recursive_objects(transport: &str) {
    let client = client(transport);
    let input = RecursiveObject {
        left: Some(Box::new(RecursiveObject {
            left: Some(Box::new(RecursiveObject {
                left: None,
                right: None,
                value: "d3".to_string(),
            })),
            right: Some(Box::new(RecursiveObject {
                left: None,
                right: Some(Box::new(RecursiveObject {
                    left: None,
                    right: None,
                    value: "d4".to_string(),
                })),
                value: "d3".to_string(),
            })),
            value: "d2".to_string(),
        })),
        right: Some(Box::new(RecursiveObject {
            left: None,
            right: None,
            value: "d2".to_string(),
        })),
        value: "d1".to_string(),
    };
    let result = client.tests.send_recursive_object(input.clone(), CallOptions::new()).await;
    assert_eq!(result.unwrap(), input);
}

async fn can_send_and_receive_objects_with_kebab_case_keys(transport: &str) {
    use test_client::*;
    let client = client(transport);
    let target_date = DateTime::<Utc>::from_timestamp_millis(TARGET_MS).unwrap();
    let mut input = ObjectWithKebabCaseKeys {
        created_at: target_date.fixed_offset(),
        display_name: "John Doe".to_string(),
        phone_number: None,
        email_address: None,
        is_admin: Some(true),
        external_event: None,
        internal_event: ObjectWithKebabCaseKeysInternalEvent::UserUpdated {
            user_id: "1".to_string(),
            updated_at: Some(target_date.fixed_offset()),
        },
        adjacent_event: ObjectWithKebabCaseKeysAdjacentEvent::UserCreated(
            ObjectWithKebabCaseKeysAdjacentEventUserCreatedEventData {
                user_id: "1".to_string(),
            },
        ),
    };
    let result = client
        .tests
        .send_object_with_kebab_case_keys(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), input);
    input.external_event = Some(ObjectWithKebabCaseKeysExternalEvent::UserDeleted(
        ObjectWithKebabCaseKeysExternalEventUserDeletedValue {
            user_id: "1".to_string(),
        },
    ));
    input.adjacent_event =
        ObjectWithKebabCaseKeysAdjacentEvent::UserUpdated("hello".to_string());
    let result = client
        .tests
        .send_object_with_kebab_case_keys(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), input);
}

async fn can_send_and_receive_recursive_unions_externally_tagged(transport: &str) {
    use test_client::RecursiveUnionExternal as U;
    let client = client(transport);
    let input = U::Children(vec![
        Box::new(U::Child(Box::new(U::Text("Hello world".to_string())))),
        Box::new(U::Shape(test_client::RecursiveUnionExternalShapeValue {
            width: 100.0,
            height: 1000.0,
            color: "#F6F6F6".to_string(),
        })),
        Box::new(U::Children(vec![Box::new(U::Text(
            "Hello world".to_string(),
        ))])),
    ]);
    let result = client
        .tests
        .send_recursive_union_external(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), input);
}

async fn can_send_and_receive_recursive_unions_internally_tagged(transport: &str) {
    use test_client::RecursiveUnionInternal as U;
    let client = client(transport);
    let input = U::Children {
        data: vec![
            Box::new(U::Child {
                data: Box::new(U::Text {
                    data: "Hello world".to_string(),
                }),
            }),
            Box::new(U::Shape {
                data: test_client::RecursiveUnionInternalDataShape {
                    width: 100.0,
                    height: 1000.0,
                    color: "#F6F6F6".to_string(),
                },
            }),
            Box::new(U::Children {
                data: vec![Box::new(U::Text {
                    data: "Hello world".to_string(),
                })],
            }),
        ],
    };
    let result = client
        .tests
        .send_recursive_union_internal(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), input);
}

async fn can_send_and_receive_recursive_unions_adjacently_tagged(transport: &str) {
    use test_client::RecursiveUnionAdjacent as U;
    let client = client(transport);
    let input = U::Children(vec![
        Box::new(U::Child(Box::new(U::Text("Hello world".to_string())))),
        Box::new(U::Shape(test_client::RecursiveUnionAdjacentShapeData {
            width: 100.0,
            height: 1000.0,
            color: "#F6F6F6".to_string(),
        })),
        Box::new(U::Children(vec![Box::new(U::Text(
            "Hello world".to_string(),
        ))])),
    ]);
    let result = client
        .tests
        .send_recursive_union_adjacent(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), input);
}

async fn can_send_and_receive_discriminators_with_empty_objects(transport: &str) {
    use test_client::DiscriminatorWithEmptyObject as U;
    let client = client(transport);
    for input in [
        U::Empty {},
        U::NotEmpty {
            foo: "hello world".to_string(),
            bar: 1.5,
            baz: true,
        },
    ] {
        let result = client
            .tests
            .send_discriminator_with_empty_object(input.clone(), CallOptions::new())
            .await;
        assert_eq!(result.unwrap(), input);
    }
}

fn get_request_input(string: &str) -> test_client::UnionInternalGetRequest {
    test_client::UnionInternalGetRequest::WithFields {
        string: string.to_string(),
        nullable_string: Some(string.to_string()),
        optional_string: Some(string.to_string()),
        float64: 1.5,
        int64: 5,
        boolean: true,
        timestamp: DateTime::<Utc>::from_timestamp_millis(TARGET_MS)
            .unwrap()
            .fixed_offset(),
        nullable_enum: Some(test_client::UnionInternalGetRequestNullableEnumWithFields::B),
    }
}

async fn can_send_and_receive_unions_with_get_requests(transport: &str) {
    use test_client::UnionInternalGetRequest as U;
    let client = client(transport);
    let null_values = U::WithFields {
        string: "hello world".to_string(),
        nullable_string: None,
        optional_string: None,
        float64: 1.5,
        int64: -5,
        boolean: false,
        timestamp: DateTime::<Utc>::from_timestamp_millis(TARGET_MS)
            .unwrap()
            .fixed_offset(),
        nullable_enum: None,
    };
    for input in [U::Empty {}, null_values, get_request_input("helloworld")] {
        let result = client
            .tests
            .send_union_internal_get_request(input.clone(), CallOptions::new())
            .await;
        assert_eq!(result.unwrap(), input);
    }
}

async fn get_requests_url_encode_params(transport: &str) {
    let client = client(transport);
    for value in ["hello world", "a b&c=d/\u{e9}?#+"] {
        let input = get_request_input(value);
        let result = client
            .tests
            .send_union_internal_get_request(input.clone(), CallOptions::new())
            .await;
        assert_eq!(result.unwrap(), input);
    }
}

async fn non_nullable_strings_can_be_set_to_null_in_get_requests(transport: &str) {
    use test_client::UnionInternalGetRequest as U;
    let client = client(transport);
    let input = U::WithFields {
        string: "null".to_string(),
        nullable_string: None,
        optional_string: None,
        float64: 1.5,
        int64: 5,
        boolean: true,
        timestamp: DateTime::<Utc>::from_timestamp_millis(TARGET_MS)
            .unwrap()
            .fixed_offset(),
        nullable_enum: None,
    };
    let result = client
        .tests
        .send_union_internal_get_request(input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), input);
}

async fn can_send_and_receive_union_variant_shapes(transport: &str) {
    use test_client::*;
    let client = client(transport);
    let date = DateTime::<Utc>::from_timestamp_millis(TARGET_MS)
        .unwrap()
        .fixed_offset();
    let mut record = BTreeMap::<String, i64>::new();
    record.insert("a".to_string(), -1);
    let internal = vec![
        UnionVariantShapesInternal::Empty {},
        UnionVariantShapesInternal::AllOptional {
            first: None,
            second: None,
        },
        UnionVariantShapesInternal::AllOptional {
            first: None,
            second: Some(1),
        },
        UnionVariantShapesInternal::AllOptional {
            first: Some("a".to_string()),
            second: Some(1),
        },
        UnionVariantShapesInternal::Mixed {
            required: "a".to_string(),
            nullable: None,
            optional: None,
        },
        UnionVariantShapesInternal::Mixed {
            required: "a".to_string(),
            nullable: Some("c".to_string()),
            optional: Some("b".to_string()),
        },
        UnionVariantShapesInternal::Nested {
            array: vec![UnionVariantShapesInternalArrayElement {
                id: "a".to_string(),
            }],
            record,
            object: UnionVariantShapesInternalObjectNested { timestamp: date },
        },
    ];
    let external = vec![
        UnionVariantShapesExternal::Empty(UnionVariantShapesExternalEmptyValue {}),
        UnionVariantShapesExternal::AllOptional(UnionVariantShapesExternalAllOptionalValue {
            first: None,
            second: None,
        }),
        UnionVariantShapesExternal::AllOptional(UnionVariantShapesExternalAllOptionalValue {
            first: None,
            second: Some(1),
        }),
        UnionVariantShapesExternal::Mixed(UnionVariantShapesExternalMixedValue {
            required: "a".to_string(),
            nullable: None,
            optional: None,
        }),
        UnionVariantShapesExternal::Mixed(UnionVariantShapesExternalMixedValue {
            required: "a".to_string(),
            nullable: Some("c".to_string()),
            optional: Some("b".to_string()),
        }),
    ];
    let adjacent = vec![
        UnionVariantShapesAdjacent::Empty(UnionVariantShapesAdjacentEmptyData {}),
        UnionVariantShapesAdjacent::AllOptional(UnionVariantShapesAdjacentAllOptionalData {
            first: None,
            second: None,
        }),
        UnionVariantShapesAdjacent::AllOptional(UnionVariantShapesAdjacentAllOptionalData {
            first: None,
            second: Some(1),
        }),
        UnionVariantShapesAdjacent::Mixed(UnionVariantShapesAdjacentMixedData {
            required: "a".to_string(),
            nullable: None,
            optional: None,
        }),
        UnionVariantShapesAdjacent::Mixed(UnionVariantShapesAdjacentMixedData {
            required: "a".to_string(),
            nullable: Some("c".to_string()),
            optional: Some("b".to_string()),
        }),
    ];
    let defaults = UnionVariantShapes {
        internal: internal[0].clone(),
        external: external[0].clone(),
        adjacent: adjacent[0].clone(),
    };
    let mut inputs = Vec::new();
    for value in internal {
        let mut input = defaults.clone();
        input.internal = value;
        inputs.push(input);
    }
    for value in external {
        let mut input = defaults.clone();
        input.external = value;
        inputs.push(input);
    }
    for value in adjacent {
        let mut input = defaults.clone();
        input.adjacent = value;
        inputs.push(input);
    }
    for input in inputs {
        let result = client.tests.send_union_variant_shapes(input.clone(), CallOptions::new()).await;
        assert_eq!(result.unwrap(), input);
    }
}

async fn can_send_and_receive_union_variant_types(transport: &str) {
    use test_client::*;
    let client = client(transport);
    let mut record = BTreeMap::<String, String>::new();
    record.insert("a".to_string(), "b".to_string());
    let any = serde_json::json!({ "a": 1 });
    let hello = "hello world".to_string();
    let external = vec![
        UnionVariantTypesExternal::String(hello.clone()),
        UnionVariantTypesExternal::Int64(-5),
        UnionVariantTypesExternal::Uint64(5),
        UnionVariantTypesExternal::Float64(1.5),
        UnionVariantTypesExternal::Enumerator(UnionVariantTypesExternalEnumeratorValue::B),
        UnionVariantTypesExternal::Record(record.clone()),
        UnionVariantTypesExternal::Any(any.clone()),
        UnionVariantTypesExternal::Any(serde_json::Value::Null),
        UnionVariantTypesExternal::NullableString(None),
        UnionVariantTypesExternal::NullableString(Some(hello.clone())),
        UnionVariantTypesExternal::NullableArray(None),
        UnionVariantTypesExternal::NullableArray(Some(vec![hello.clone()])),
        UnionVariantTypesExternal::ExternalUnion(
            UnionVariantTypesExternalExternalUnionValue::Text(hello.clone()),
        ),
        UnionVariantTypesExternal::InternalUnion(
            UnionVariantTypesExternalInternalUnionValue::Circle { radius: 1.5 },
        ),
        UnionVariantTypesExternal::AdjacentUnion(
            UnionVariantTypesExternalAdjacentUnionValue::Text(hello.clone()),
        ),
        UnionVariantTypesExternal::Class(hello.clone()),
        UnionVariantTypesExternal::Default(hello.clone()),
    ];
    let adjacent = vec![
        UnionVariantTypesAdjacent::String(hello.clone()),
        UnionVariantTypesAdjacent::Int64(-5),
        UnionVariantTypesAdjacent::Uint64(5),
        UnionVariantTypesAdjacent::Float64(1.5),
        UnionVariantTypesAdjacent::Enumerator(UnionVariantTypesAdjacentEnumeratorData::B),
        UnionVariantTypesAdjacent::Record(record.clone()),
        UnionVariantTypesAdjacent::Any(any.clone()),
        UnionVariantTypesAdjacent::Any(serde_json::Value::Null),
        UnionVariantTypesAdjacent::NullableString(None),
        UnionVariantTypesAdjacent::NullableString(Some(hello.clone())),
        UnionVariantTypesAdjacent::NullableArray(None),
        UnionVariantTypesAdjacent::NullableArray(Some(vec![hello.clone()])),
        UnionVariantTypesAdjacent::ExternalUnion(
            UnionVariantTypesAdjacentExternalUnionData::Text(hello.clone()),
        ),
        UnionVariantTypesAdjacent::InternalUnion(
            UnionVariantTypesAdjacentInternalUnionData::Circle { radius: 1.5 },
        ),
        UnionVariantTypesAdjacent::AdjacentUnion(
            UnionVariantTypesAdjacentAdjacentUnionData::Text(hello.clone()),
        ),
        UnionVariantTypesAdjacent::Class(hello.clone()),
        UnionVariantTypesAdjacent::Default(hello.clone()),
    ];
    let internal = vec![
        UnionVariantTypesInternal::Class {
            r#for: "a".to_string(),
            default: "b".to_string(),
        },
        UnionVariantTypesInternal::Default {
            class: "a".to_string(),
            internal_union: UnionVariantTypesInternalInternalUnionDefault::Circle {
                radius: 1.5,
            },
            adjacent_union: UnionVariantTypesInternalAdjacentUnionDefault::Text(hello.clone()),
            external_union: UnionVariantTypesInternalExternalUnionDefault::Text(hello.clone()),
        },
    ];
    let defaults = UnionVariantTypes {
        external: external[0].clone(),
        adjacent: adjacent[0].clone(),
        internal: internal[0].clone(),
    };
    let mut inputs = Vec::new();
    for value in external {
        let mut input = defaults.clone();
        input.external = value;
        inputs.push(input);
    }
    for value in adjacent {
        let mut input = defaults.clone();
        input.adjacent = value;
        inputs.push(input);
    }
    for value in internal {
        let mut input = defaults.clone();
        input.internal = value;
        inputs.push(input);
    }
    for input in inputs {
        let result = client.tests.send_union_variant_types(input.clone(), CallOptions::new()).await;
        assert_eq!(result.unwrap(), input);
    }
}

async fn prefixed_client_can_send_and_receive_unions(transport: &str) {
    use crate::test_client_prefixed::*;
    let client = prefixed_client(transport);
    let external = FooRecursiveUnionExternal::Child(Box::new(FooRecursiveUnionExternal::Text(
        "hello world".to_string(),
    )));
    let result = client.send_recursive_union_external(external.clone(), CallOptions::new()).await;
    assert_eq!(result.unwrap(), external);
    let internal = FooRecursiveUnionInternal::Child {
        data: Box::new(FooRecursiveUnionInternal::Text {
            data: "hello world".to_string(),
        }),
    };
    let result = client.send_recursive_union_internal(internal.clone(), CallOptions::new()).await;
    assert_eq!(result.unwrap(), internal);
    let adjacent = FooRecursiveUnionAdjacent::Child(Box::new(FooRecursiveUnionAdjacent::Text(
        "hello world".to_string(),
    )));
    let result = client.send_recursive_union_adjacent(adjacent.clone(), CallOptions::new()).await;
    assert_eq!(result.unwrap(), adjacent);
    let get_input = FooUnionInternalGetRequest::WithFields {
        string: "helloworld".to_string(),
        nullable_string: None,
        optional_string: None,
        float64: 1.5,
        int64: 5,
        boolean: true,
        timestamp: DateTime::<Utc>::from_timestamp_millis(TARGET_MS)
            .unwrap()
            .fixed_offset(),
        nullable_enum: Some(FooUnionInternalGetRequestNullableEnumWithFields::A),
    };
    let result = client
        .send_union_internal_get_request(get_input.clone(), CallOptions::new())
        .await;
    assert_eq!(result.unwrap(), get_input);
}

async fn can_send_and_receive_partial_objects(transport: &str) {
    let client = client(transport);
    let target_date = DateTime::from_timestamp_millis(TARGET_MS).unwrap();
    let mut record = BTreeMap::<String, u64>::new();
    record.insert("A".to_string(), 1);
    record.insert("B".to_string(), 0);
    let input = ObjectWithEveryOptionalType {
        any: None,
        boolean: None,
        string: Some("hello world".to_string()),
        timestamp: Some(target_date.fixed_offset()),
        float32: None,
        float64: None,
        int8: None,
        uint8: None,
        int16: None,
        uint16: None,
        int32: None,
        uint32: None,
        int64: None,
        uint64: None,
        enumerator: Some(crate::test_client::ObjectWithEveryOptionalTypeEnumerator::C),
        array: None,
        object: None,
        record: Some(record),
        union_external: Some(
            crate::test_client::ObjectWithEveryOptionalTypeUnionExternal::Boolean(true),
        ),
        union_internal: Some(
            crate::test_client::ObjectWithEveryOptionalTypeUnionInternal::Circle {
                radius: 15.5,
            },
        ),
        union_adjacent: Some(
            crate::test_client::ObjectWithEveryOptionalTypeUnionAdjacent::Boolean(true),
        ),
        nested_object: Some(ObjectWithEveryOptionalTypeNestedObject {
            id: "hello world".to_string(),
            timestamp: target_date.fixed_offset(),
            data: ObjectWithEveryOptionalTypeNestedObjectData {
                id: "hello world".to_string(),
                timestamp: target_date.fixed_offset(),
                data: ObjectWithEveryOptionalTypeNestedObjectDataData {
                    id: "hello world".to_string(),
                    timestamp: target_date.fixed_offset(),
                },
            },
        }),
        nested_array: Some(vec![vec![
            ObjectWithEveryOptionalTypeNestedArrayElementElement {
                id: "Hello world".to_string(),
                timestamp: target_date.fixed_offset(),
            },
        ]]),
    };
    let result = client.tests.send_partial_object(input.clone(), CallOptions::new()).await;
    assert_eq!(result.unwrap(), input);
}

