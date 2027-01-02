import XCTest
@testable import ArriClient

final class JSONTests: XCTestCase {
    static let testFilesDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("../../../../../tests/test-files")
        .standardizedFileURL

    func testParsesEveryKindOfValue() throws {
        let json = try JSON(parsing: #" { "a": null, "b": true, "c": false, "d": -12.5e3, "e": "hi", "f": [1, [2]], "g": {} } "#)
        XCTAssertEqual(json["a"], .null)
        XCTAssertEqual(json["b"], .bool(true))
        XCTAssertEqual(json["c"], .bool(false))
        XCTAssertEqual(json["d"], .number(JSONNumber(unchecked: "-12.5e3")))
        XCTAssertEqual(json["d"]?.double, -12500)
        XCTAssertEqual(json["e"], .string("hi"))
        XCTAssertEqual(json["f"], [1, [2]])
        XCTAssertEqual(json["g"], .object(JSONObject()))
        XCTAssertEqual(try JSON(parsing: "\"top level string\""), "top level string")
        XCTAssertEqual(try JSON(parsing: "7"), 7)
        XCTAssertEqual(try JSON(data: Data("[]".utf8)), [])
    }

    func testMissingKeysAreNilAndNullKeysAreNull() throws {
        let json = try JSON(parsing: #"{"name":null}"#)
        XCTAssertEqual(json["name"], .null)
        XCTAssertNil(json["age"])
        XCTAssertNil(json["name"]?.string)
        XCTAssertNil(JSON("text")["name"])
        XCTAssertNil(JSON([1])[1])
        XCTAssertEqual(JSON([1])[0], 1)
    }

    func testObjectsKeepKeyOrder() throws {
        let text = #"{"z":1,"a":2,"m":3,"b":4,"y":5,"c":6,"x":7,"d":8,"w":9,"e":10}"#
        let json = try JSON(parsing: text)
        XCTAssertEqual(json.object?.keys, ["z", "a", "m", "b", "y", "c", "x", "d", "w", "e"])
        XCTAssertEqual(json.toJSONString(), text)
        XCTAssertEqual(json["w"], 9)
    }

    func testDuplicateKeysKeepTheFirstPlaceAndTheLastValue() throws {
        let json = try JSON(parsing: #"{"a":1,"b":2,"a":3}"#)
        XCTAssertEqual(json.toJSONString(), #"{"a":3,"b":2}"#)
    }

    func testObjectEqualityIgnoresOrder() throws {
        let first = try JSON(parsing: #"{"a":1,"b":[true]}"#)
        let second = try JSON(parsing: #"{"b":[true],"a":1}"#)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        XCTAssertNotEqual(first, try JSON(parsing: #"{"a":1}"#))
        XCTAssertNotEqual(first, try JSON(parsing: #"{"a":1,"b":[false]}"#))
    }

    func testObjectsCanChange() {
        var object: JSONObject = ["a": 1]
        for position in 0..<20 {
            object["key\(position)"] = JSON(position)
        }
        object["a"] = "changed"
        object["key3"] = nil
        XCTAssertEqual(object.count, 20)
        XCTAssertEqual(object.keys.first, "a")
        XCTAssertEqual(object["a"], "changed")
        XCTAssertNil(object["key3"])
        XCTAssertEqual(object["key19"], 19)
        object["key3"] = true
        XCTAssertEqual(object.keys.last, "key3")
    }

    func testNumbersKeepTheirDigits() throws {
        let text = #"[12345678901234567890123,0.1000000000000000055511151231257827,-0,1E+2]"#
        XCTAssertEqual(try JSON(parsing: text).toJSONString(), text)
        XCTAssertNotEqual(try JSON(parsing: "1"), try JSON(parsing: "1.0"))
    }

    func testIntegerAccessorsOnlyReturnValuesTheTypeCanHold() throws {
        XCTAssertEqual(JSON(127).int8, 127)
        XCTAssertNil(JSON(300).int8)
        XCTAssertNil(JSON(-1).uint8)
        XCTAssertNil(JSON(1.5).int32)
        XCTAssertEqual(try JSON(parsing: "1.0").int32, 1)
        XCTAssertEqual(try JSON(parsing: "1e2").int16, 100)
        XCTAssertEqual(try JSON(parsing: "9223372036854775807").int64, Int64.max)
        XCTAssertEqual(try JSON(parsing: "18446744073709551615").uint64, UInt64.max)
        XCTAssertNil(try JSON(parsing: "18446744073709551616").uint64)
        XCTAssertNil(JSON("1").int32)
        XCTAssertEqual(JSON(Float(0.1)).float, 0.1)
        XCTAssertEqual(JSON(Float(0.1)).toJSONString(), "0.1")
    }

    func testNonFiniteNumbersBecomeNull() {
        XCTAssertEqual(JSON(Double.nan), .null)
        XCTAssertEqual(JSON(-Double.infinity), .null)
        XCTAssertEqual(JSON(Float.infinity), .null)
        XCTAssertNil(JSONNumber(Double.nan))
    }

    func testCheckedNumbers() {
        XCTAssertEqual(JSONNumber(text: "-1.5e-3")?.text, "-1.5e-3")
        XCTAssertNil(JSONNumber(text: "01"))
        XCTAssertNil(JSONNumber(text: "1 "))
        XCTAssertNil(JSONNumber(text: "NaN"))
        XCTAssertNil(JSONNumber(text: ""))
    }

    func testStringEscapes() throws {
        let json = try JSON(parsing: #""\"\\\/\b\f\n\r\t\u0041\u00e9\u4e2d\ud83d\ude00""#)
        XCTAssertEqual(json, .string("\"\\/\u{08}\u{0C}\n\r\tAé中😀"))
        XCTAssertEqual(try JSON(parsing: #""\u00E9""#), "é")
        XCTAssertEqual(try JSON(parsing: "\"é中😀 raw\""), "é中😀 raw")
    }

    func testLoneSurrogatesBecomeReplacementCharacters() throws {
        XCTAssertEqual(try JSON(parsing: #""\ud83d""#), "\u{FFFD}")
        XCTAssertEqual(try JSON(parsing: #""\ude00x""#), "\u{FFFD}x")
        XCTAssertEqual(try JSON(parsing: #""\ud83d\u0041""#), "\u{FFFD}A")
    }

    func testWritesEscapes() {
        let value = JSON("quote \" backslash \\ slash / newline \n tab \t nul \u{00} unit \u{1F} é 😀")
        XCTAssertEqual(value.toJSONString(), #""quote \" backslash \\ slash / newline \n tab \t nul \u0000 unit \u001f é 😀""#)
        XCTAssertEqual(serializeString(input: "plain"), "\"plain\"")
        XCTAssertEqual(serializeString(input: "a\"b"), "\"a\\\"b\"")
        for scalar in 0..<0x20 {
            let text = String(Unicode.Scalar(UInt8(scalar)))
            XCTAssertEqual(try JSON(parsing: JSON(text).toJSONString()), JSON(text))
        }
    }

    func testRejectsInvalidJSON() {
        let invalid = [
            "", " ", "{", "}", "[", "[1,]", "[,1]", "[1 2]", "{\"a\":1,}", "{\"a\" 1}", "{a:1}", "{\"a\":}",
            "01", "-01", "1.", ".1", "-", "1e", "1e+", "+1", "0x10", "NaN", "Infinity",
            "tru", "nul", "True", "\"abc", "\"\\x\"", "\"\\u12\"", "\"\\u12g4\"", "\"a\nb\"", "\"tab\there\"",
            "1 2", "{} {}", "[1]]", "'single'", "/* comment */ 1",
        ]
        for text in invalid {
            XCTAssertThrowsError(try JSON(parsing: text), "parsed \(text.debugDescription)")
        }
    }

    func testRejectsInvalidUTF8() {
        let invalid: [[UInt8]] = [
            [0x22, 0xFF, 0x22],
            [0x22, 0xC0, 0x80, 0x22],  // overlong
            [0x22, 0xED, 0xA0, 0x80, 0x22],  // surrogate
            [0x22, 0xF4, 0x90, 0x80, 0x80, 0x22],  // past U+10FFFF
            [0x22, 0xE2, 0x82, 0x22],  // cut short
            [0x22, 0x5C, 0x6E, 0xFF, 0x22],  // after an escape
            [0xC3, 0xA9],  // outside a string
        ]
        for bytes in invalid {
            XCTAssertThrowsError(try JSON(data: Data(bytes)), "parsed \(bytes)")
        }
    }

    func testErrorsSayWhere() {
        XCTAssertThrowsError(try JSON(parsing: "[1, x]")) { error in
            XCTAssertEqual(error as? JSONParseError, JSONParseError(message: "Unexpected character", offset: 4))
        }
    }

    func testSkipsAByteOrderMark() throws {
        XCTAssertEqual(try JSON(data: Data([0xEF, 0xBB, 0xBF] + Array("[1]".utf8))), [1])
    }

    func testDeepNestingThrowsInsteadOfCrashing() throws {
        let limit = JSONParser.maxDepth
        XCTAssertNoThrow(try JSON(parsing: String(repeating: "[", count: limit) + String(repeating: "]", count: limit)))
        XCTAssertThrowsError(try JSON(parsing: String(repeating: "[", count: limit + 1) + String(repeating: "]", count: limit + 1)))
        XCTAssertThrowsError(try JSON(parsing: String(repeating: "{\"a\":", count: 100_000)))
    }

    func testCodable() throws {
        let json = try JSON(parsing: #"{"a":[1,2.5,"x",null,true],"b":{"c":-3}}"#)
        let encoded = try JSONEncoder().encode(json)
        XCTAssertEqual(try JSONDecoder().decode(JSON.self, from: encoded), json)
        struct Wrapper: Codable, Equatable { let value: JSON }
        let wrapper = Wrapper(value: json)
        XCTAssertEqual(try JSONDecoder().decode(Wrapper.self, from: JSONEncoder().encode(wrapper)), wrapper)
    }

    func testIsSendable() {
        let value: any Sendable = JSON.object(["a": [1]])
        XCTAssertNotNil(value)
    }

    /// Every fixture parses to what JSONSerialization reads, and writing it back gives the same value
    func testMatchesJSONSerializationOnTheFixtures() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.testFilesDir.path).filter { $0.hasSuffix(".json") }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let data = try Data(contentsOf: Self.testFilesDir.appendingPathComponent(file))
            let json = try JSON(data: data)
            let expected = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? NSObject
            let written = try JSONSerialization.jsonObject(with: Data(json.toJSONString().utf8), options: [.fragmentsAllowed]) as? NSObject
            XCTAssertEqual(written, expected, file)
            XCTAssertEqual(try JSON(parsing: json.toJSONString()), json, file)
        }
    }

    /// Unicode and escapes from a wide range of code points match JSONSerialization both ways
    func testMatchesJSONSerializationOnStrings() throws {
        var scalars: [Unicode.Scalar] = []
        for value in stride(from: 0, through: 0x10FFFF, by: 97) {
            if let scalar = Unicode.Scalar(value) { scalars.append(scalar) }
        }
        var text = ""
        text.unicodeScalars.append(contentsOf: scalars)
        let foundation = try JSONSerialization.data(withJSONObject: [text])
        XCTAssertEqual(try JSON(data: foundation), [JSON(text)])
        let ours = Data(JSON([JSON(text)]).toJSONString().utf8)
        XCTAssertEqual(try JSONSerialization.jsonObject(with: ours) as? [String], [text])
    }
}
