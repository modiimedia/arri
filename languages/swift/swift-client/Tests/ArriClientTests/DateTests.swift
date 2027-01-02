import XCTest
@testable import ArriClient

final class DateTests: XCTestCase {
    /// What the client used before, as the reference
    let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    func testMatchesDateFormatterOnWholeMilliseconds() {
        var generator = SystemRandomNumberGenerator()
        // 1601 to 2400, which covers both kinds of century leap year
        let range: ClosedRange<Int64> = -11_644_473_600_000...13_569_465_600_000
        for _ in 0..<20_000 {
            let date = Date(timeIntervalSince1970: Double(Int64.random(in: range, using: &generator)) / 1000)
            let text = formatter.string(from: date)
            XCTAssertEqual(serializeDate(date, withQuotes: false), text)
            XCTAssertEqual(parseDate(text), formatter.date(from: text), text)
            XCTAssertEqual(parseDate(text), date, text)
        }
    }

    func testWritesLikeDateFormatter() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<20_000 {
            let date = Date(timeIntervalSince1970: Double.random(in: -3e9...5e9, using: &generator))
            XCTAssertEqual(serializeDate(date, withQuotes: false), formatter.string(from: date), "\(date.timeIntervalSince1970)")
        }
        XCTAssertEqual(serializeDate(Date(timeIntervalSince1970: 0)), "\"1970-01-01T00:00:00.000Z\"")
        XCTAssertEqual(serializeDate(Date(timeIntervalSince1970: -0.001), withQuotes: false), "1969-12-31T23:59:59.999Z")
        XCTAssertEqual(serializeDate(Date(timeIntervalSince1970: 0.0006), withQuotes: false), "1970-01-01T00:00:00.001Z")
    }

    func testReadsOtherRFC3339Forms() {
        let expected = Date(timeIntervalSince1970: 978_364_800)
        XCTAssertEqual(parseDate("2001-01-01T16:00:00Z"), expected)
        XCTAssertEqual(parseDate("2001-01-01T16:00:00.000Z"), expected)
        XCTAssertEqual(parseDate("2001-01-01t16:00:00z"), expected)
        XCTAssertEqual(parseDate("2001-01-01 16:00:00Z"), expected)
        XCTAssertEqual(parseDate("2001-01-01T17:30:00+01:30"), expected)
        XCTAssertEqual(parseDate("2001-01-01T08:00:00-08:00"), expected)
        XCTAssertEqual(parseDate("2001-01-01T16:00:00.5Z"), expected.addingTimeInterval(0.5))
        XCTAssertEqual(parseDate("2001-01-01T16:00:00.123456Z")!.timeIntervalSince1970, 978_364_800.123456, accuracy: 1e-6)
        XCTAssertEqual(parseDate("2024-02-29T00:00:00Z"), Date(timeIntervalSince1970: 1_709_164_800))
        XCTAssertEqual(parseDate("2000-02-29T00:00:00Z"), Date(timeIntervalSince1970: 951_782_400))
    }

    func testRejectsInvalidTimestamps() {
        let invalid = [
            "", "2001-01-01", "2001-01-01T16:00:00", "2001-01-01T16:00:00.Z", "2001-01-01T16:00Z",
            "2001-1-01T16:00:00Z", "2001-13-01T16:00:00Z", "2001-00-01T16:00:00Z", "2001-02-29T16:00:00Z",
            "1900-02-29T00:00:00Z", "2001-04-31T16:00:00Z", "2001-01-01T24:00:00Z", "2001-01-01T16:60:00Z",
            "2001-01-01T16:00:00+0100", "2001-01-01T16:00:00Zjunk", " 2001-01-01T16:00:00Z", "2001-01-01X16:00:00Z",
        ]
        for text in invalid {
            XCTAssertNil(parseDate(text), text)
        }
    }
}
