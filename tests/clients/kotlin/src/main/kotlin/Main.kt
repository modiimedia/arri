import com.arrirpc.client.ArriClientConfig
import com.arrirpc.client.ArriClientError
import com.arrirpc.client.WsDispatcher
import io.ktor.client.HttpClient
import io.ktor.client.request.header
import io.ktor.client.request.headers
import io.ktor.client.request.options
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.content.TextContent
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.asFlow
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.consumeAsFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.net.Socket
import java.time.Instant
import java.util.UUID
import kotlin.system.exitProcess
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

// Ports tests/clients/ts/testClient.test.ts. Run against the TS test server on port 2020 with
// `./gradlew run`.

// ARRI_TEST_PORT lets the tests run against a server on another port
val TEST_PORT: Int = System.getenv("ARRI_TEST_PORT")?.toInt() ?: 2020
val BASE_URL = "http://127.0.0.1:$TEST_PORT"
val defaultHeaders = mapOf("x-test-header" to "test")
val targetDate: Instant = Instant.parse("2002-02-02T08:02:00.000Z")
val rawHttp = HttpClient()

fun main() {
    val runner = TestRunner()
    runBlocking {
        for (transport in listOf("http", "ws")) transportTests(runner, transport)
        globalTests(runner)
    }
    runner.printSummary()
    exitProcess(if (runner.failed.isEmpty()) 0 else 1)
}

class TestRunner {
    var passed = 0
    val failed = mutableListOf<Pair<String, Throwable>>()
    val skipped = mutableListOf<Pair<String, String>>()
    private var prefix = ""

    suspend fun describe(name: String, block: suspend () -> Unit) {
        val previous = prefix
        prefix = "$prefix$name > "
        try {
            block()
        } finally {
            prefix = previous
        }
    }

    suspend fun test(name: String, block: suspend () -> Unit) {
        val fullName = "$prefix$name"
        try {
            withTimeout(30.seconds) { block() }
            passed++
            println("  ✓ $fullName")
        } catch (e: Throwable) {
            failed.add(fullName to e)
            println("  ✗ $fullName\n      $e")
        }
    }

    fun skip(name: String, reason: String) {
        skipped.add("$prefix$name" to reason)
        println("  - $prefix$name (skipped: $reason)")
    }

    fun printSummary() {
        println()
        println("${passed} passed, ${failed.size} failed, ${skipped.size} skipped")
        for ((name, error) in failed) {
            println("FAILED: $name")
            error.printStackTrace(System.out)
        }
    }
}

class AssertionFailed(message: String) : Exception(message)

fun <T> expect(actual: T, expected: T, label: String = "") {
    if (actual != expected) throw AssertionFailed("${if (label.isNotEmpty()) "[$label] " else ""}Expected $expected but got $actual")
}

suspend fun expectClientError(code: String, block: suspend () -> Unit): ArriClientError {
    try {
        block()
    } catch (e: ArriClientError) {
        expect(e.code, code, "error code (${e.message})")
        return e
    }
    throw AssertionFailed("expected a $code error")
}

/**
 * Starts [block] in a coroutine, cancels the coroutine once the call is in flight, and checks that
 * it ended by being cancelled rather than with a result or another error
 */
suspend fun expectCancelled(block: suspend () -> Unit) {
    var outcome: Throwable? = null
    var finished = false
    coroutineScope {
        // runs until the call suspends, i.e. once it has been dispatched
        val job = launch(start = CoroutineStart.UNDISPATCHED) {
            try {
                block()
                finished = true
            } catch (e: Throwable) {
                outcome = e
                throw e
            }
        }
        job.cancel()
    }
    if (finished || outcome !is CancellationException) {
        throw AssertionFailed("expected the call to be cancelled, got ${outcome ?: "a result"}")
    }
}

fun newClient(
    transport: String?,
    headers: (suspend () -> Map<String, String>)? = { defaultHeaders },
    timeout: kotlin.time.Duration? = null,
    onError: ((ArriClientError) -> Unit)? = null,
) = TestClient(
    ArriClientConfig(baseUrl = BASE_URL, transport = transport, headers = headers, timeout = timeout, onError = onError),
)

fun chatMessage(text: String) = ChatMessageText(
    id = UUID.randomUUID().toString(),
    channelId = "1",
    userId = UUID.randomUUID().toString(),
    date = targetDate,
    text = text,
)

val objectInput = ObjectWithEveryType(
    any = JsonObject(mapOf("blah" to JsonPrimitive("blah"), "blah2" to JsonPrimitive("blah2"), "blah3" to JsonPrimitive(true))),
    string = "hello world",
    boolean = true,
    timestamp = targetDate,
    int8 = 0,
    uint8 = 0u,
    int16 = 0,
    uint16 = 0u,
    int32 = 0,
    uint32 = 0u,
    int64 = 0,
    uint64 = 0u,
    float32 = 0F,
    float64 = 0.0,
    enumerator = ObjectWithEveryTypeEnumerator.B,
    array = mutableListOf(true, false, false),
    unionExternal = ObjectWithEveryTypeUnionExternalArray(value = mutableListOf("foo", "bar", "baz")),
    unionInternal = ObjectWithEveryTypeUnionInternalCircle(radius = 15.5),
    unionAdjacent = ObjectWithEveryTypeUnionAdjacentBoolean(data = true),
    nestedArray = mutableListOf(
        mutableListOf(
            ObjectWithEveryTypeNestedArrayElementElement(id = "", timestamp = targetDate),
            ObjectWithEveryTypeNestedArrayElementElement(id = "", timestamp = targetDate),
        ),
    ),
    record = mutableMapOf("A" to 1UL, "B" to 0UL, "\"C\"\t" to 4UL),
    nestedObject = ObjectWithEveryTypeNestedObject(
        id = "", timestamp = targetDate,
        data = ObjectWithEveryTypeNestedObjectData(
            id = "", timestamp = targetDate,
            data = ObjectWithEveryTypeNestedObjectDataData(id = "", timestamp = targetDate),
        ),
    ),
    `object` = ObjectWithEveryTypeObject(string = "", boolean = false, timestamp = targetDate),
)

fun tracked(): Pair<String, Map<String, String>> {
    val trackingId = UUID.randomUUID().toString()
    return trackingId to mapOf("x-tracking-id" to trackingId)
}

/** Polls the server until a tracked call's handler reaches [expected] */
suspend fun waitForCallStatus(client: TestClient, trackingId: String, expected: GetCallStatusResponseStatus) {
    val deadline = System.currentTimeMillis() + 2000
    var status: GetCallStatusResponseStatus? = null
    while (System.currentTimeMillis() < deadline) {
        status = client.tests.getCallStatus(GetCallStatusParams(trackingId)).status
        if (status == expected) return
        delay(20)
    }
    expect(status, expected, "call status")
}

suspend fun transportTests(t: TestRunner, transport: String) = t.describe("[$transport]") {
    val client = newClient(transport)

    t.test("can handle RPCs with no input") {
        expect(client.tests.nested.emptyParamsRequest().message, "ok")
    }
    t.test("can handle RPCs with no output") {
        expect(client.tests.nested.emptyResponseRequest(DefaultPayload(message = "ok")), Unit)
    }
    t.test("can send/receive object every field type") {
        expect(client.tests.sendObject(objectInput), objectInput)
    }
    t.test("can send/receive object with transformed keys") {
        val snake = ObjectWithSnakeCaseKeys(
            createdAt = targetDate,
            displayName = "john doe",
            phoneNumber = null,
            emailAddress = "johndoe@gmail.com",
            isAdmin = false,
            externalEvent = ObjectWithSnakeCaseKeysExternalEventUserCreated(
                value = ObjectWithSnakeCaseKeysExternalEventUserCreatedValue(userId = "1"),
            ),
            internalEvent = ObjectWithSnakeCaseKeysInternalEventUserUpdated(userId = "1"),
            adjacentEvent = ObjectWithSnakeCaseKeysAdjacentEventUserCreated(
                eventData = ObjectWithSnakeCaseKeysAdjacentEventUserCreatedEventData(userId = "1"),
            ),
        )
        expect(client.tests.sendObjectWithSnakeCaseKeys(snake), snake)
        val pascal = ObjectWithPascalCaseKeys(
            createdAt = targetDate,
            displayName = "john doe",
            phoneNumber = "2112112111",
            emailAddress = null,
            isAdmin = null,
            externalEvent = ObjectWithPascalCaseKeysExternalEventUserCreated(
                value = ObjectWithPascalCaseKeysExternalEventUserCreatedValue(userId = "1"),
            ),
            internalEvent = ObjectWithPascalCaseKeysInternalEventUserUpdated(userId = "1", updatedAt = targetDate),
            adjacentEvent = ObjectWithPascalCaseKeysAdjacentEventUserUpdated(eventData = "hello world"),
        )
        expect(client.tests.sendObjectWithPascalCaseKeys(pascal), pascal)
        val kebab = ObjectWithKebabCaseKeys(
            createdAt = targetDate,
            displayName = "john doe",
            phoneNumber = "2112112111",
            emailAddress = null,
            isAdmin = null,
            externalEvent = ObjectWithKebabCaseKeysExternalEventUserCreated(
                value = ObjectWithKebabCaseKeysExternalEventUserCreatedValue(userId = "1"),
            ),
            internalEvent = ObjectWithKebabCaseKeysInternalEventUserUpdated(userId = "1", updatedAt = targetDate),
            adjacentEvent = ObjectWithKebabCaseKeysAdjacentEventUserCreated(
                eventData = ObjectWithKebabCaseKeysAdjacentEventUserCreatedEventData(userId = "1"),
            ),
        )
        expect(client.tests.sendObjectWithKebabCaseKeys(kebab), kebab)
    }
    t.test("can send/receive partial objects") {
        val full = ObjectWithEveryOptionalType(
            any = objectInput.any, boolean = objectInput.boolean, string = objectInput.string,
            timestamp = targetDate, int8 = 0, uint8 = 0u, int16 = 0, uint16 = 0u, int32 = 0, uint32 = 0u,
            int64 = 0, uint64 = 0u, float32 = 0F, float64 = 0.0,
        )
        expect(client.tests.sendPartialObject(full), full)
        val partial = ObjectWithEveryOptionalType(string = "", int16 = 0, int64 = 0)
        expect(client.tests.sendPartialObject(partial), partial)
        expect(client.tests.sendPartialObject(ObjectWithEveryOptionalType()), ObjectWithEveryOptionalType())
    }
    t.test("can send/receive object with nullable fields") {
        val allNull = ObjectWithEveryNullableType(
            any = null, string = null, boolean = null, timestamp = null, int8 = null, uint8 = null,
            int16 = null, uint16 = null, int32 = null, uint32 = null, int64 = null, uint64 = null,
            float64 = null, float32 = null, enumerator = null, array = null,
            nestedArray = mutableListOf(null),
            `object` = null,
            nestedObject = ObjectWithEveryNullableTypeNestedObject(
                id = null, timestamp = null,
                data = ObjectWithEveryNullableTypeNestedObjectData(id = null, timestamp = null, data = null),
            ),
            unionExternal = null, unionInternal = null, unionAdjacent = null, record = null,
        )
        expect(client.tests.sendObjectWithNullableFields(allNull), allNull)
        val allSet = ObjectWithEveryNullableType(
            any = JsonPrimitive("Hello world"), string = "Hello world", boolean = true, timestamp = targetDate,
            int8 = 10, uint8 = 10u, int16 = 10, uint16 = 10u, int32 = 10, uint32 = 10u, int64 = 10L,
            uint64 = 10UL, float64 = 10.0, float32 = 10.0F,
            enumerator = ObjectWithEveryNullableTypeEnumerator.B,
            array = mutableListOf(true, false, true),
            nestedArray = mutableListOf(
                mutableListOf(ObjectWithEveryNullableTypeNestedArrayElementElement(id = "1", timestamp = targetDate)),
            ),
            `object` = ObjectWithEveryNullableTypeObject(string = "Hello world", boolean = true, timestamp = targetDate),
            nestedObject = ObjectWithEveryNullableTypeNestedObject(
                id = "1", timestamp = targetDate,
                data = ObjectWithEveryNullableTypeNestedObjectData(
                    id = "2", timestamp = targetDate,
                    data = ObjectWithEveryNullableTypeNestedObjectDataData(id = "3", timestamp = targetDate),
                ),
            ),
            unionExternal = ObjectWithEveryNullableTypeUnionExternalBoolean(value = true),
            unionInternal = ObjectWithEveryNullableTypeUnionInternalCircle(radius = 15.5),
            unionAdjacent = ObjectWithEveryNullableTypeUnionAdjacentBoolean(data = true),
            record = mutableMapOf("A" to 1UL, "B" to 0UL),
        )
        expect(client.tests.sendObjectWithNullableFields(allSet), allSet)
    }
    t.test("can send/receive recursive objects") {
        val payload = RecursiveObject(
            left = RecursiveObject(
                left = RecursiveObject(left = null, right = null, value = "depth3"),
                right = RecursiveObject(
                    left = null,
                    right = RecursiveObject(left = null, right = null, value = "depth4"),
                    value = "depth3",
                ),
                value = "depth2",
            ),
            right = null,
            value = "depth1",
        )
        expect(client.tests.sendRecursiveObject(payload), payload)
    }
    t.describe("can send/receive recursive unions") {
        t.test("externally tagged") {
            val payload = RecursiveUnionExternalChildren(
                value = mutableListOf(
                    RecursiveUnionExternalChild(value = RecursiveUnionExternalText(value = "Hello world")),
                    RecursiveUnionExternalShape(value = RecursiveUnionExternalShapeValue(width = 1.0, height = 2.0, color = "blue")),
                    RecursiveUnionExternalChildren(value = mutableListOf(RecursiveUnionExternalText(value = "Hello world"))),
                ),
            )
            expect(client.tests.sendRecursiveUnionExternal(payload), payload)
        }
        t.test("internally tagged") {
            val payload = RecursiveUnionInternalChildren(
                data = mutableListOf(
                    RecursiveUnionInternalChild(data = RecursiveUnionInternalText(data = "Hello world")),
                    RecursiveUnionInternalShape(data = RecursiveUnionInternalShapeData(width = 1.0, height = 2.0, color = "blue")),
                    RecursiveUnionInternalChildren(data = mutableListOf(RecursiveUnionInternalText(data = "Hello world"))),
                ),
            )
            expect(client.tests.sendRecursiveUnionInternal(payload), payload)
        }
        t.test("adjacently tagged") {
            val payload = RecursiveUnionAdjacentChildren(
                data = mutableListOf(
                    RecursiveUnionAdjacentChild(data = RecursiveUnionAdjacentText(data = "Hello world")),
                    RecursiveUnionAdjacentShape(data = RecursiveUnionAdjacentShapeData(width = 1.0, height = 2.0, color = "blue")),
                    RecursiveUnionAdjacentChildren(data = mutableListOf(RecursiveUnionAdjacentText(data = "Hello world"))),
                ),
            )
            expect(client.tests.sendRecursiveUnionAdjacent(payload), payload)
        }
    }
    t.describe("can send/receive internally tagged unions") {
        val timestamp = Instant.parse("2001-01-01T16:00:00.000Z")
        val encoded = "a b&c=d/\u00e9?#+"
        val cases = mapOf(
            "empty variant" to UnionInternalGetRequestEmpty(),
            "null values" to UnionInternalGetRequestWithFields(
                string = "hello world", nullableString = null, float64 = 1.5, int64 = -5, boolean = false,
                timestamp = timestamp, nullableEnum = null,
            ),
            "all values set" to UnionInternalGetRequestWithFields(
                string = "hello world", nullableString = "hello world", optionalString = "hello world",
                float64 = 1.5, int64 = 5, boolean = true, timestamp = timestamp,
                nullableEnum = UnionInternalGetRequestWithFieldsNullableEnum.B,
            ),
            "values that need to be url encoded" to UnionInternalGetRequestWithFields(
                string = encoded, nullableString = encoded, optionalString = encoded, float64 = 1.5, int64 = 5,
                boolean = true, timestamp = timestamp, nullableEnum = UnionInternalGetRequestWithFieldsNullableEnum.A,
            ),
            "non-nullable string set to \"null\"" to UnionInternalGetRequestWithFields(
                string = "null", nullableString = null, float64 = 1.5, int64 = 5, boolean = true,
                timestamp = timestamp, nullableEnum = null,
            ),
        )
        for ((name, payload) in cases) {
            t.test(name) { expect(client.tests.sendUnionInternalGetRequest(payload), payload) }
        }
    }
    t.describe("can send/receive union variant shapes") {
        val internal = listOf(
            UnionVariantShapesInternalEmpty(),
            UnionVariantShapesInternalAllOptional(),
            UnionVariantShapesInternalAllOptional(second = 1),
            UnionVariantShapesInternalAllOptional(first = "a", second = 1),
            UnionVariantShapesInternalMixed(required = "a", nullable = null),
            UnionVariantShapesInternalMixed(required = "a", optional = "b", nullable = "c"),
            UnionVariantShapesInternalNested(
                array = mutableListOf(UnionVariantShapesInternalNestedArrayElement(id = "a")),
                record = mutableMapOf("a" to -1L),
                `object` = UnionVariantShapesInternalNestedObject(timestamp = targetDate),
            ),
        )
        val external = listOf(
            UnionVariantShapesExternalEmpty(value = UnionVariantShapesExternalEmptyValue()),
            UnionVariantShapesExternalAllOptional(value = UnionVariantShapesExternalAllOptionalValue()),
            UnionVariantShapesExternalAllOptional(value = UnionVariantShapesExternalAllOptionalValue(second = 1)),
            UnionVariantShapesExternalMixed(value = UnionVariantShapesExternalMixedValue(required = "a", nullable = null)),
            UnionVariantShapesExternalMixed(value = UnionVariantShapesExternalMixedValue(required = "a", optional = "b", nullable = "c")),
        )
        val adjacent = listOf(
            UnionVariantShapesAdjacentEmpty(data = UnionVariantShapesAdjacentEmptyData()),
            UnionVariantShapesAdjacentAllOptional(data = UnionVariantShapesAdjacentAllOptionalData()),
            UnionVariantShapesAdjacentAllOptional(data = UnionVariantShapesAdjacentAllOptionalData(second = 1)),
            UnionVariantShapesAdjacentMixed(data = UnionVariantShapesAdjacentMixedData(required = "a", nullable = null)),
            UnionVariantShapesAdjacentMixed(data = UnionVariantShapesAdjacentMixedData(required = "a", optional = "b", nullable = "c")),
        )
        val defaults = UnionVariantShapes(internal = internal[0], external = external[0], adjacent = adjacent[0])
        for (value in internal) t.test("internally tagged ${value.toJson()}") {
            val payload = defaults.copy(internal = value)
            expect(client.tests.sendUnionVariantShapes(payload), payload)
        }
        for (value in external) t.test("externally tagged ${value.toJson()}") {
            val payload = defaults.copy(external = value)
            expect(client.tests.sendUnionVariantShapes(payload), payload)
        }
        for (value in adjacent) t.test("adjacently tagged ${value.toJson()}") {
            val payload = defaults.copy(adjacent = value)
            expect(client.tests.sendUnionVariantShapes(payload), payload)
        }
    }
    t.describe("can send/receive union variant types") {
        val anyObject = JsonObject(mapOf("a" to JsonPrimitive(1)))
        val external = listOf(
            UnionVariantTypesExternalString(value = "hello world"),
            UnionVariantTypesExternalInt64(value = -5),
            UnionVariantTypesExternalUint64(value = 5u),
            UnionVariantTypesExternalFloat64(value = 1.5),
            UnionVariantTypesExternalEnumerator(value = UnionVariantTypesExternalEnumeratorValue.B),
            UnionVariantTypesExternalRecord(value = mutableMapOf("a" to "b")),
            UnionVariantTypesExternalAny(value = anyObject),
            UnionVariantTypesExternalAny(value = JsonNull),
            UnionVariantTypesExternalNullableString(value = null),
            UnionVariantTypesExternalNullableString(value = "hello world"),
            UnionVariantTypesExternalNullableArray(value = null),
            UnionVariantTypesExternalNullableArray(value = mutableListOf("hello world")),
            UnionVariantTypesExternalExternalUnion(value = UnionVariantTypesExternalExternalUnionValueText(value = "hello")),
            UnionVariantTypesExternalInternalUnion(value = UnionVariantTypesExternalInternalUnionValueCircle(radius = 1.5)),
            UnionVariantTypesExternalAdjacentUnion(value = UnionVariantTypesExternalAdjacentUnionValueText(data = "hello")),
            UnionVariantTypesExternalClass(value = "hello world"),
            UnionVariantTypesExternalDefault(value = "hello world"),
        )
        val adjacent = listOf(
            UnionVariantTypesAdjacentString(data = "hello world"),
            UnionVariantTypesAdjacentInt64(data = -5),
            UnionVariantTypesAdjacentUint64(data = 5u),
            UnionVariantTypesAdjacentFloat64(data = 1.5),
            UnionVariantTypesAdjacentEnumerator(data = UnionVariantTypesAdjacentEnumeratorData.B),
            UnionVariantTypesAdjacentRecord(data = mutableMapOf("a" to "b")),
            UnionVariantTypesAdjacentAny(data = anyObject),
            UnionVariantTypesAdjacentAny(data = JsonNull),
            UnionVariantTypesAdjacentNullableString(data = null),
            UnionVariantTypesAdjacentNullableString(data = "hello world"),
            UnionVariantTypesAdjacentNullableArray(data = null),
            UnionVariantTypesAdjacentNullableArray(data = mutableListOf("hello world")),
            UnionVariantTypesAdjacentExternalUnion(data = UnionVariantTypesAdjacentExternalUnionDataText(value = "hello")),
            UnionVariantTypesAdjacentInternalUnion(data = UnionVariantTypesAdjacentInternalUnionDataCircle(radius = 1.5)),
            UnionVariantTypesAdjacentAdjacentUnion(data = UnionVariantTypesAdjacentAdjacentUnionDataText(data = "hello")),
            UnionVariantTypesAdjacentClass(data = "hello world"),
            UnionVariantTypesAdjacentDefault(data = "hello world"),
        )
        val internal = listOf(
            UnionVariantTypesInternalClass(`for` = "a", default = "b"),
            UnionVariantTypesInternalDefault(
                `class` = "a",
                internalUnion = UnionVariantTypesInternalDefaultInternalUnionCircle(radius = 1.5),
                adjacentUnion = UnionVariantTypesInternalDefaultAdjacentUnionText(data = "hello"),
                externalUnion = UnionVariantTypesInternalDefaultExternalUnionText(value = "hello"),
            ),
        )
        val defaults = UnionVariantTypes(external = external[0], adjacent = adjacent[0], internal = internal[0])
        for (value in external) t.test("externally tagged ${value.toJson()}") {
            val payload = defaults.copy(external = value)
            expect(client.tests.sendUnionVariantTypes(payload), payload)
        }
        for (value in adjacent) t.test("adjacently tagged ${value.toJson()}") {
            val payload = defaults.copy(adjacent = value)
            expect(client.tests.sendUnionVariantTypes(payload), payload)
        }
        for (value in internal) t.test("internally tagged ${value.toJson()}") {
            val payload = defaults.copy(internal = value)
            expect(client.tests.sendUnionVariantTypes(payload), payload)
        }
    }
    t.describe("can send/receive discriminators with empty objects") {
        val cases = listOf(
            DiscriminatorWithEmptyObjectEmpty(),
            DiscriminatorWithEmptyObjectNotEmpty(foo = "hello world", bar = 1.5, baz = true),
        )
        for (payload in cases) t.test(payload.type) {
            expect(client.tests.sendDiscriminatorWithEmptyObject(payload), payload)
        }
    }
    t.describe("prefixed client can send/receive unions") {
        val prefixed = TestClientPrefixed(
            ArriClientConfig(baseUrl = BASE_URL, transport = transport, headers = { defaultHeaders }),
        )
        t.test("externally tagged") {
            val payload = FooRecursiveUnionExternalChild(value = FooRecursiveUnionExternalText(value = "hello world"))
            expect(prefixed.sendRecursiveUnionExternal(payload), payload)
        }
        t.test("internally tagged") {
            val payload = FooRecursiveUnionInternalChild(data = FooRecursiveUnionInternalText(data = "hello world"))
            expect(prefixed.sendRecursiveUnionInternal(payload), payload)
        }
        t.test("adjacently tagged") {
            val payload = FooRecursiveUnionAdjacentChild(data = FooRecursiveUnionAdjacentText(data = "hello world"))
            expect(prefixed.sendRecursiveUnionAdjacent(payload), payload)
        }
        t.test("internally tagged with an empty variant") {
            val payload = FooUnionInternalGetRequestWithFields(
                string = "a b&c", nullableString = null, float64 = 1.5, int64 = 5, boolean = true,
                timestamp = Instant.parse("2001-01-01T16:00:00.000Z"),
                nullableEnum = FooUnionInternalGetRequestWithFieldsNullableEnum.A,
            )
            expect(prefixed.sendUnionInternalGetRequest(payload), payload)
        }
        prefixed.close()
    }

    t.describe("errors") {
        t.test("server errors keep their code, message and data") {
            val err = expectClientError("NOT_FOUND") {
                client.tests.sendError(
                    SendErrorParams(
                        code = "NOT_FOUND",
                        message = "Book not found",
                        data = JsonObject(mapOf("bookId" to JsonPrimitive("1"))),
                    ),
                )
            }
            expect(err.message, "Book not found")
            expect(err.data, JsonObject(mapOf("bookId" to JsonPrimitive("1"))))
            if (transport == "http") expect(err.httpStatus, 404)
        }
        t.test("codes that are not error codes are rejected as INVALID_INPUT") {
            val err = expectClientError("INVALID_INPUT") {
                client.tests.sendError(SendErrorParams(code = "MY_CUSTOM_ERROR", message = "custom"))
            }
            expect(err.message, "MY_CUSTOM_ERROR is not a valid error code")
        }
        t.test("missing auth header fails in middleware and fires onError") {
            val errors = mutableListOf<ArriClientError>()
            val unauthenticated = newClient(transport, headers = null, onError = { errors.add(it) })
            expectClientError("UNAUTHENTICATED") { unauthenticated.tests.sendObject(objectInput) }
            unauthenticated.close()
            expect(errors.size, 1)
            expect(errors[0].code, "UNAUTHENTICATED")
        }
        t.test("cancelling the calling coroutine cancels the call") {
            // the Kotlin equivalent of aborting a call's signal: the call throws CancellationException
            expectCancelled { client.tests.sendObject(objectInput) }
        }
    }

    t.describe("cancellation reaches the server") {
        t.test("a handler that finishes is reported as completed") {
            val (trackingId, headers) = tracked()
            val result = client.tests.uploadUntilCancelled(
                flowOf(UploadUntilCancelledItem(0u), UploadUntilCancelledItem(1u)),
                headers = headers,
            )
            expect(result, UploadUntilCancelledResponse(count = 2u))
            waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Completed)
        }
        t.test("stopping the collection of an output stream stops its handler") {
            val (trackingId, headers) = tracked()
            expect(client.tests.streamUntilCancelled(headers = headers).take(3).toList().size, 3)
            waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Aborted)
        }
        t.test("cancelling an input stream's coroutine stops its handler") {
            val (trackingId, headers) = tracked()
            coroutineScope {
                val job = launch {
                    client.tests.uploadUntilCancelled(
                        flow {
                            emit(UploadUntilCancelledItem(0u))
                            awaitCancellation()
                        },
                        headers = headers,
                    )
                }
                waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Running)
                job.cancel()
                job.join()
                expect(job.isCancelled, true)
            }
            waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Aborted)
        }
        t.test("cancelling a duplex stream's coroutine stops its handler") {
            val (trackingId, headers) = tracked()
            val input = Channel<EchoUntilCancelledItem>(Channel.UNLIMITED)
            val received = Channel<EchoUntilCancelledItem>(Channel.UNLIMITED)
            coroutineScope {
                val job = launch {
                    client.tests.echoUntilCancelled(input.consumeAsFlow(), headers = headers).collect { received.send(it) }
                }
                input.send(EchoUntilCancelledItem(7u))
                expect(received.receive(), EchoUntilCancelledItem(7u))
                job.cancel()
            }
            waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Aborted)
        }
        t.test("closing the client stops every handler") {
            val closing = newClient(transport)
            val outStream = tracked()
            val inStream = tracked()
            val duplex = tracked()
            val errors = mutableListOf<Throwable>()
            coroutineScope {
                val jobs = listOf(
                    launch {
                        try {
                            closing.tests.streamUntilCancelled(headers = outStream.second).collect {}
                        } catch (e: ArriClientError) {
                            errors.add(e)
                        }
                    },
                    launch {
                        try {
                            closing.tests.uploadUntilCancelled(
                                flow {
                                    emit(UploadUntilCancelledItem(0u))
                                    awaitCancellation()
                                },
                                headers = inStream.second,
                            )
                        } catch (e: ArriClientError) {
                            errors.add(e)
                        }
                    },
                    launch {
                        try {
                            closing.tests.echoUntilCancelled(
                                flow {
                                    emit(EchoUntilCancelledItem(0u))
                                    awaitCancellation()
                                },
                                headers = duplex.second,
                            ).collect {}
                        } catch (e: ArriClientError) {
                            errors.add(e)
                        }
                    },
                )
                for ((trackingId) in listOf(outStream, inStream, duplex)) {
                    waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Running)
                }
                closing.close()
                jobs.forEach { it.join() }
            }
            expect(errors.map { it is ArriClientError && it.code == "CANCELLED" }, listOf(true, true, true), "calls fail with CANCELLED")
            for ((trackingId) in listOf(outStream, inStream, duplex)) {
                waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Aborted)
            }
        }
    }

    t.describe("timeouts") {
        t.test("a unary call that takes too long fails with TIMEOUT, and stops on the server") {
            val (trackingId, headers) = tracked()
            expectClientError("TIMEOUT") {
                client.tests.waitUntilCancelled(headers = headers, timeout = 100.milliseconds)
            }
            waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Aborted)
        }
        t.test("a call's timeout overrides the client's") {
            val timed = newClient(transport, timeout = 100.milliseconds)
            expectClientError("TIMEOUT") { timed.tests.waitUntilCancelled(headers = tracked().second) }
            // calls that finish in time are unaffected
            expect(timed.tests.nested.emptyParamsRequest().message, "ok")
            // null turns the client's timeout off for one call
            val (trackingId, headers) = tracked()
            coroutineScope {
                val untimed = launch { timed.tests.waitUntilCancelled(headers = headers, timeout = null) }
                delay(250)
                waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Running)
                untimed.cancel()
                untimed.join()
                expect(untimed.isCancelled, true)
            }
            timed.close()
        }
        t.test("an input stream times out if its result has not arrived") {
            val (trackingId, headers) = tracked()
            expectClientError("TIMEOUT") {
                client.tests.uploadUntilCancelled(
                    flow {
                        emit(UploadUntilCancelledItem(0u))
                        // never ended
                        awaitCancellation()
                    },
                    headers = headers,
                    timeout = 200.milliseconds,
                )
            }
            waitForCallStatus(client, trackingId, GetCallStatusResponseStatus.Aborted)
        }
    }

    t.describe("errors partway through a stream") {
        t.test("output stream") {
            val indexes = mutableListOf<Int>()
            val err = expectClientError("FAILED_PRECONDITION") {
                client.tests.streamThenFail(StreamThenFailParams(itemCount = 3u)).collect { indexes.add(it.index.toInt()) }
            }
            // not a reconnectable error, so the items arrive once
            expect(indexes, listOf(0, 1, 2))
            expect(err.message, "failed partway through the stream")
            expect(err.data, JsonObject(mapOf("sent" to JsonPrimitive(3))))
        }
        t.test("input stream, while the client is still sending") {
            var inputStopped = false
            val err = expectClientError("FAILED_PRECONDITION") {
                client.tests.uploadThenFail(
                    flow {
                        try {
                            emit(FailingStreamItem(index = 0u, fail = false))
                            emit(FailingStreamItem(index = 1u, fail = true))
                            emit(FailingStreamItem(index = 2u, fail = false))
                            emit(FailingStreamItem(index = 3u, fail = false))
                            awaitCancellation()
                        } finally {
                            // reached by cancellation, or by emit() throwing once the call has failed
                            inputStopped = true
                        }
                    },
                )
            }
            expect(err.data, JsonObject(mapOf("index" to JsonPrimitive(1))))
            // once the call has failed, its input stops being collected
            expect(inputStopped, true, "input collection stopped")
        }
        t.skip(
            "input stream, sending after end() fails with STREAM_CLOSED",
            "inputs are a Flow: there's no send() to call once the Flow has completed",
        )
        t.test("duplex stream, while the client is still sending") {
            val echoed = mutableListOf<Int>()
            val err = expectClientError("FAILED_PRECONDITION") {
                client.tests.echoThenFail(
                    listOf(
                        FailingStreamItem(0u, false),
                        FailingStreamItem(1u, false),
                        FailingStreamItem(2u, true),
                        FailingStreamItem(3u, false),
                    ).asFlow(),
                ).collect { echoed.add(it.index.toInt()) }
            }
            expect(echoed, listOf(0, 1))
            expect(err.data, JsonObject(mapOf("index" to JsonPrimitive(2))))
        }
    }

    t.describe("concurrency") {
        t.test("many calls of every kind at once") {
            coroutineScope {
                repeat(20) { i ->
                    launch { expect(client.tests.sendObject(objectInput.copy(string = "call $i")).string, "call $i") }
                }
                repeat(5) {
                    launch { expect(client.tests.streamTenEventsThenEnd().toList().size, 10) }
                }
                repeat(5) { i ->
                    launch {
                        val messages = (0..i).map { j -> chatMessage("$i-$j") }
                        expect(client.tests.uploadChatMessages(messages.asFlow()).count, (i + 1).toUInt())
                    }
                }
                repeat(5) { i ->
                    launch {
                        val sent = (0..2).map { j -> objectInput.copy(string = "$i-$j") }
                        expect(client.tests.echoObjectStream(sent.asFlow()).toList().map { it.string }, sent.map { it.string })
                    }
                }
            }
        }
        t.test("calls share the connection the transport defines") {
            val infos = coroutineScope { (0..2).map { async { client.tests.callInfo() } }.map { it.await() } }
            // every call on a WebSocket shares it, and each plain HTTP call is its own connection
            expect(infos.map { it.connectionId }.toSet().size, if (transport == "ws") 1 else 3)
        }
    }

    t.describe("headers") {
        t.test("custom headers, client version and transport reach the server") {
            val info = client.tests.callInfo(headers = mapOf("x-custom-header" to "hello", "X-Mixed-Case" to "World"))
            expect(info.transport, transport)
            expect(info.clientVersion, "10")
            expect(info.headers["x-test-header"], "test")
            expect(info.headers["x-custom-header"], "hello")
            // header names are case-insensitive and arrive lowercased
            expect(info.headers["x-mixed-case"], "World")
        }
        t.test("call headers override client headers") {
            val info = client.tests.callInfo(headers = mapOf("x-test-header" to "override"))
            expect(info.headers["x-test-header"], "override")
        }
        t.test("can use suspending functions for headers") {
            val asyncClient = newClient(transport, headers = {
                delay(50)
                defaultHeaders
            })
            expect(asyncClient.tests.nested.emptyParamsRequest().message, "ok")
            asyncClient.close()
        }
        t.test("call headers are merged over client headers") {
            val headerless = newClient(transport, headers = null)
            expect(headerless.tests.nested.emptyParamsRequest(headers = defaultHeaders).message, "ok")
            headerless.close()
        }
    }

    t.describe("output streams") {
        t.test("collect until the server ends the stream") {
            val messages = client.tests.streamTenEventsThenEnd().toList()
            expect(messages.size, 10)
        }
        t.test("onOpen, items and completion arrive in order") {
            val events = mutableListOf<String>()
            client.tests.streamTenEventsThenEnd(onOpen = { events.add("open") })
                .onCompletion { events.add("close") }
                .collect { events.add("message") }
            expect(events, listOf("open") + List(10) { "message" } + listOf("close"))
        }
        t.test("taking items cancels an endless stream") {
            var count = 0
            client.tests.streamMessages(ChatMessageParams(channelId = "1")).take(12).collect { msg ->
                when (msg) {
                    is ChatMessageImage -> expect(msg.channelId to msg.image.isNotEmpty(), "1" to true)
                    is ChatMessageText -> expect(msg.channelId to msg.text.isNotEmpty(), "1" to true)
                    is ChatMessageUrl -> expect(msg.channelId to msg.url.isNotEmpty(), "1" to true)
                }
                count++
            }
            expect(count, 12)
        }
        t.test("cancelling the collecting coroutine ends a stream quietly") {
            var count = 0
            var errored = false
            coroutineScope {
                val job = launch {
                    try {
                        client.tests.streamMessages(ChatMessageParams(channelId = "1")).collect {
                            count++
                            if (count == 5) this@launch.cancel()
                        }
                    } catch (e: ArriClientError) {
                        errored = true
                    }
                }
                job.join()
            }
            expect(count, 5)
            expect(errored, false)
        }
        t.test("large messages") {
            var count = 0
            client.tests.streamLargeObjects().take(3).collect { msg ->
                expect(msg.objects.size, 10000)
                count++
            }
            expect(count, 3)
        }
        t.test("stream errors are thrown from collect") {
            val unauthenticated = newClient(transport, headers = null)
            expectClientError("UNAUTHENTICATED") { unauthenticated.tests.streamTenEventsThenEnd().collect {} }
            unauthenticated.close()
        }
        t.test("anonymous input and output types") {
            val users = client.users.watchUser(UsersWatchUserInput(userId = "12345")).toList()
            for (user in users) expect(user.id, "12345")
            expect(users.size, 10)
        }
    }

    t.describe("output stream resilience") {
        t.test("reconnects when the server cannot continue the stream") {
            var opens = 0
            val counts = client.tests.streamAutoReconnect(AutoReconnectParams(messageCount = 10u), onOpen = { opens++ })
                .take(30).toList().map { it.count.toInt() }
            expect(opens, 3)
            // each connection starts the count over
            expect(counts.take(11), (1..10).toList() + listOf(1))
        }
        t.test("reconnects with new credentials") {
            val dynamic = newClient(transport, headers = { mapOf("x-test-header" to UUID.randomUUID().toString()) })
            var opens = 0
            val count = dynamic.tests.streamRetryWithNewCredentials(onOpen = { opens++ }).take(40).toList().size
            dynamic.close()
            expect(count, 40)
            expect(opens, 4)
        }
        t.test("reusing expired credentials fails the reconnect") {
            val header = UUID.randomUUID().toString()
            val static = newClient(transport, headers = { mapOf("x-test-header" to header) })
            var count = 0
            expectClientError("PERMISSION_DENIED") { static.tests.streamRetryWithNewCredentials().collect { count++ } }
            static.close()
            expect(count, 10)
        }
        t.test("resumes after the last item it received") {
            var opens = 0
            val stream = client.tests.streamResumable(StreamResumableParams(total = 20u, perConnection = 5u), onOpen = { opens++ })
            val indexes = stream.toList().map { it.index.toInt() }
            expect(indexes, (0 until 20).toList())
            expect(opens, 4)
            expect(stream.lastMsgId, "19")
        }
        t.test("a stream can resume from a known id") {
            val indexes = client.tests.streamResumable(StreamResumableParams(total = 5u, perConnection = 5u), lastMsgId = "2")
                .toList().map { it.index.toInt() }
            expect(indexes, listOf(3, 4))
        }
        t.test("autoReconnect = false surfaces the error") {
            val counts = mutableListOf<Int>()
            expectClientError("UNAVAILABLE") {
                client.tests.streamAutoReconnect(AutoReconnectParams(messageCount = 5u), autoReconnect = false)
                    .collect { counts.add(it.count.toInt()) }
            }
            expect(counts, listOf(1, 2, 3, 4, 5))
        }
        t.test("heartbeats keep an idle stream open") {
            // the server sends heartbeats every 500ms, and clients give up after 1000ms of silence
            var opens = 0
            val indexes = client.tests.streamWithPause(StreamWithPauseParams(pauseMs = 1600u), onOpen = { opens++ })
                .toList().map { it.index.toInt() }
            expect(indexes, listOf(0, 1))
            expect(opens, 1)
        }
    }

    t.describe("input streams") {
        t.test("send items then end") {
            val sent = listOf(chatMessage("a"), chatMessage("b"), chatMessage("c"))
            val result = client.tests.uploadChatMessages(sent.asFlow())
            expect(result.count, 3u)
            expect(result.messages, sent.toMutableList<ChatMessage>())
        }
        t.test("empty input stream") {
            expect(client.tests.uploadChatMessages(emptyFlow()), UploadChatMessagesResult(count = 0u, messages = mutableListOf()))
        }
        t.test("cancelling the calling coroutine cancels the call") {
            expectCancelled {
                client.tests.uploadChatMessages(
                    flow {
                        emit(chatMessage("a"))
                        awaitCancellation()
                    },
                )
            }
        }
        t.test("input items can come from a channel") {
            val input = Channel<ChatMessage>(Channel.UNLIMITED)
            input.send(chatMessage("a"))
            input.send(chatMessage("b"))
            input.close()
            expect(client.tests.uploadChatMessages(input.consumeAsFlow()).count, 2u)
        }
    }

    t.describe("duplex streams") {
        t.test("echoes every item in order") {
            val sent = (0..4).map { objectInput.copy(string = "item $it", int64 = it.toLong()) }
            expect(client.tests.echoObjectStream(sent.asFlow()).toList(), sent)
        }
        t.test("items can be sent while reading") {
            val input = Channel<ObjectWithEveryType>(Channel.UNLIMITED)
            val received = mutableListOf<String>()
            input.send(objectInput.copy(string = "a"))
            client.tests.echoObjectStream(input.consumeAsFlow()).collect {
                received.add(it.string)
                if (it.string == "a") input.send(objectInput.copy(string = "b")) else input.close()
            }
            expect(received, listOf("a", "b"))
        }
        t.test("stopping early ends the stream quietly") {
            val input = flow {
                emit(objectInput)
                awaitCancellation()
            }
            expect(client.tests.echoObjectStream(input).first().string, objectInput.string)
        }
    }

    client.close()
}

suspend fun rawPost(path: String, headers: Map<String, String> = emptyMap(), body: String? = null, contentType: ContentType? = null): HttpResponse =
    rawHttp.post("$BASE_URL$path") {
        headers { for ((key, value) in headers) append(key, value) }
        if (body != null) setBody(TextContent(body, contentType ?: ContentType.Text.Plain))
    }

/**
 * Sends a raw upgrade request, since WebSocket clients don't let you set the Origin header. Returns
 * 101 when the upgrade is accepted, or the status it was rejected with.
 */
fun upgradeStatus(origin: String?): Int {
    Socket("127.0.0.1", TEST_PORT).use { socket ->
        val request = buildString {
            append("GET /rpcs/arri/ws HTTP/1.1\r\n")
            append("Host: 127.0.0.1:$TEST_PORT\r\n")
            append("Connection: Upgrade\r\n")
            append("Upgrade: websocket\r\n")
            append("Sec-WebSocket-Version: 13\r\n")
            append("Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n")
            append("x-test-header: test\r\n")
            if (origin != null) append("Origin: $origin\r\n")
            append("\r\n")
        }
        socket.getOutputStream().write(request.toByteArray())
        val statusLine = socket.getInputStream().bufferedReader().readLine()
        return statusLine.split(" ")[1].toInt()
    }
}

suspend fun globalTests(t: TestRunner) {
    t.test("[http] an expired logical connection is replaced") {
        val httpClient = newClient("http")
        suspend fun upload() = httpClient.tests.uploadChatMessages(flowOf(chatMessage("a"))).count
        expect(upload(), 1u)
        // the test server closes idle logical connections after 1000ms
        delay(1500)
        expect(upload(), 1u)
        httpClient.close()
    }

    t.test("[http] a logical connection can't be used by someone else") {
        val connect = rawPost("/rpcs/arri/connect", defaultHeaders)
        expect(connect.status.value, 200)
        val connectionId = Json.parseToJsonElement(connect.bodyAsText()).jsonObject["connectionId"]!!.jsonPrimitive.content
        suspend fun call(testHeader: String) = rawPost(
            "/rpcs/tests/send-object",
            mapOf(
                "x-test-header" to testHeader,
                "arri-connection-id" to connectionId,
                "req-id" to UUID.randomUUID().toString(),
            ),
            "{}",
            ContentType.Application.Json,
        )
        // the test server identifies requesters by x-test-header
        val res = call("someone-else")
        expect(res.status.value, 404)
        val body = Json.parseToJsonElement(res.bodyAsText()).jsonObject
        expect(body["code"]?.jsonPrimitive?.content, "NOT_FOUND")
        expect(body["type"]?.jsonPrimitive?.content, "UNKNOWN_CONNECTION")
        // the opener can still use it. The body is invalid, so it fails after the identity check
        expect(call("test").status.value, 400)
    }

    t.test("enum types resolve properly") {
        expect(ObjectWithEveryTypeEnumerator.entries.map { it.serialValue }, listOf("A", "B", "C"))
    }

    t.test("a transport can be chosen per call") {
        val client = newClient(null)
        val (overHttp, overWs) = coroutineScope {
            val a = async { client.tests.sendObject(objectInput) }
            val b = async { client.tests.sendObject(objectInput, transport = "ws") }
            a.await() to b.await()
        }
        expect(client.tests.callInfo().transport, "http")
        expect(client.tests.callInfo(transport = "ws").transport, "ws")
        client.close()
        expect(overHttp, objectInput)
        expect(overWs, objectInput)
    }

    t.test("[http] sending an invalid body returns INVALID_INPUT") {
        val res = rawPost("/rpcs/tests/send-object", defaultHeaders, "", ContentType.Application.Json)
        expect(res.status.value, 400)
        val body = Json.parseToJsonElement(res.bodyAsText()).jsonObject
        expect(body["code"]?.jsonPrimitive?.content, "INVALID_INPUT")
        expect(body["message"]?.jsonPrimitive?.isString, true)
    }

    t.describe("browser origins") {
        // the only origin the test server allows
        val allowedOrigin = "https://allowed.arri.test"
        val otherOrigin = "https://other.arri.test"
        suspend fun preflight(origin: String) = rawHttp.options("$BASE_URL/rpcs/tests/send-object") {
            header("origin", origin)
            header("access-control-request-method", "POST")
            header("access-control-request-headers", "content-type, x-test-header")
        }
        t.test("[http] preflight requests from allowed origins are answered") {
            val res = preflight(allowedOrigin)
            expect(res.status.value, 204)
            expect(res.headers["access-control-allow-origin"], allowedOrigin)
            expect(res.headers["access-control-allow-methods"], "POST")
            expect(res.headers["access-control-allow-headers"]?.contains("x-test-header"), true)
        }
        t.test("[http] calls from other origins are rejected") {
            expect(preflight(otherOrigin).headers["access-control-allow-origin"], null)
            // text/plain, so a browser would send it without a preflight
            val call = rawPost("/rpcs/tests/send-object", defaultHeaders + mapOf("origin" to otherOrigin), "{}", ContentType.Text.Plain)
            expect(call.status.value, 403)
            expect(Json.parseToJsonElement(call.bodyAsText()).jsonObject["code"]?.jsonPrimitive?.content, "PERMISSION_DENIED")
            expect(call.headers["access-control-allow-origin"], null)
        }
        t.test("[http] calls from the server's own origin are accepted") {
            val res = rawPost("/rpcs/tests/nested/empty-params-request", defaultHeaders + mapOf("origin" to BASE_URL))
            expect(res.status.value, 200)
        }
        t.test("[http] responses to allowed origins carry CORS headers, errors included") {
            val res = rawPost("/rpcs/tests/send-object", mapOf("origin" to allowedOrigin), "{}")
            // no x-test-header, so the middleware rejects it
            expect(res.status.value, 401)
            expect(res.headers["access-control-allow-origin"], allowedOrigin)
            expect(res.headers["access-control-expose-headers"]?.contains("heartbeat-interval"), true)
            expect(res.headers["access-control-expose-headers"]?.contains("x-request-id"), true)
        }
        t.test("[ws] only allowed origins can open a socket") {
            expect(upgradeStatus(allowedOrigin), 101)
            expect(upgradeStatus(otherOrigin), 403)
            // the server's own origin
            expect(upgradeStatus(BASE_URL), 101)
            // requests without an Origin don't come from browsers
            expect(upgradeStatus(null), 101)
        }
    }

    t.describe("rejected WebSocket connections") {
        fun rejectedClient(code: String) = TestClient(
            ArriClientConfig(
                baseUrl = BASE_URL,
                headers = { defaultHeaders },
                transport = "ws",
                dispatchers = listOf(WsDispatcher(url = "ws://127.0.0.1:$TEST_PORT/rpcs/arri/ws?reject-connection=$code")),
            ),
        )
        for (code in listOf("UNAUTHENTICATED", "PERMISSION_DENIED")) {
            t.test("calls fail with the server's error ($code)") {
                val rejected = rejectedClient(code)
                val err = expectClientError(code) { rejected.tests.nested.emptyParamsRequest() }
                expect(err.message, "connection rejected with $code")
                rejected.close()
            }
        }
        t.test("output streams don't reconnect after a rejection") {
            val rejected = rejectedClient("UNAUTHENTICATED")
            var opens = 0
            expectClientError("UNAUTHENTICATED") {
                rejected.tests.streamMessages(ChatMessageParams(channelId = "1"), onOpen = { opens++ }).collect {}
            }
            expect(opens, 0)
            rejected.close()
        }
    }

    t.test("arri.describe returns the app definition") {
        val res = rawPost("/rpcs/arri/describe", defaultHeaders)
        expect(res.status.value, 200)
        val def = Json.parseToJsonElement(res.bodyAsText()).jsonObject
        expect(def["schemaVersion"]?.jsonPrimitive?.content, "0.1.0")
        expect(def["info"]?.jsonObject?.get("version")?.jsonPrimitive?.content, "10")
        val everyKind = JsonArray(listOf("unary", "out_stream", "in_stream", "duplex_stream").map { JsonPrimitive(it) })
        expect(
            def["transports"],
            JsonObject(
                mapOf(
                    "http" to JsonObject(mapOf("prefix" to JsonPrimitive("/rpcs"), "supportedKinds" to everyKind)),
                    "ws" to JsonObject(mapOf("path" to JsonPrimitive("/rpcs/arri/ws"), "supportedKinds" to everyKind)),
                ),
            ),
        )
        expect(
            def["procedures"]?.jsonObject?.get("tests.sendObject")?.jsonObject?.get("httpPath")?.jsonPrimitive?.content,
            "/rpcs/tests/send-object",
        )
        expect(JsonObject(TestClient.transports.entries), def["transports"])
        expect(def["definitions"]?.jsonObject?.containsKey("ManuallyAddedModel"), true)
    }
}
