import Foundation
import JSONPath
import Testing

/// `JSONValueDecoder.decode(_:parsing:)` decodes what parsing a `JSONValue` and decoding it does, without the tree.
@Suite("Decoding straight from JSON text")
struct JSONTextDecodingTests {
    struct Review: Codable, Equatable {
        var stars: Int
        var by: String
        var tags: [String?]?
    }

    struct Book: Codable, Equatable {
        var title: String
        var price: Double
        var pages: Int?
        var available: Bool
        var reviews: [Review]
        var ratings: [String: Int]
    }

    static let books = #"""
        [{"title": "Sayings \"of\" the Century \u00e9", "price": 8.95, "available": true, "ratings": {},
          "reviews": [{"stars": 5, "by": "r1", "tags": ["a", null]}, {"stars": 4.0, "by": "é"}]},
         {"price": 22, "pages": 1216, "title": "The Lord of the Rings", "available": false,
          "reviews": [], "ratings": {"a": 1, "b": 2, "c": 3, "d": 4, "e": 5, "f": 6, "g": 7, "h": 8, "i": 9}}]
        """#

    /// The parsed-then-decoded result, for comparison.
    func throughAValue<T: Decodable>(_ type: T.Type, _ text: String) throws -> T {
        try JSONValueDecoder().decode(type, from: JSONValue(parsing: text))
    }

    @Test func decodesWhatParsingThenDecodingDecodes() throws {
        let books = try JSONValueDecoder().decode([Book].self, parsing: Self.books)
        #expect(books == (try throughAValue([Book].self, Self.books)))
        #expect(books[0].title == "Sayings \"of\" the Century é")
        #expect(books[1].ratings.count == 9)
        #expect(try JSONValueDecoder().decode([Book].self, parsing: Array(Self.books.utf8)) == books)
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @Test func decodesFromASpan() throws {
        let bytes = Array(Self.books.utf8)
        #expect(
            try JSONValueDecoder().decode([Book].self, parsing: bytes.span) == throughAValue([Book].self, Self.books))
    }

    /// The compliance suite's 232 KB of real-world JSON: long strings, deep nesting, escapes.
    @Test func readsTheComplianceSuiteAsParsingDoes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
            "Fixtures/cts.json")
        let bytes = Array(try Data(contentsOf: url))
        let parsed = try JSONValue(parsing: bytes)
        #expect(try JSONValueDecoder().decode(JSONValue.self, parsing: bytes) == parsed)
        #expect(
            try JSONValueDecoder().decode([String: JSONValue].self, parsing: bytes)
                == parsed.objectValue.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key, $0.value) }) })
    }

    @Test func repeatedNamesKeepTheLastValueAndTheFirstPlace() throws {
        // Given objects that repeat a name, small and large enough to be indexed
        struct Names: Decodable {
            let names: [String]
            init(from decoder: any Decoder) throws {
                names = try decoder.container(keyedBy: JSONCodingKey.self).allKeys.map(\.stringValue)
            }
            struct JSONCodingKey: CodingKey {
                var stringValue: String
                var intValue: Int? { nil }
                init(stringValue: String) { self.stringValue = stringValue }
                init?(intValue: Int) { nil }
            }
        }
        let small = #"{"a": 1, "b": 2, "a": 3}"#
        let large = #"{"a": 1, "b": 2, "c": 3, "d": 4, "e": 5, "f": 6, "g": 7, "h": 8, "i": 9, "a": 10}"#

        // Then values and names agree with the parsed value
        for text in [small, large] {
            #expect(
                try JSONValueDecoder().decode([String: Int].self, parsing: text)
                    == throughAValue([String: Int].self, text))
            #expect(
                try JSONValueDecoder().decode(Names.self, parsing: text).names == throughAValue(Names.self, text).names)
        }
        #expect(try JSONValueDecoder().decode([String: Int].self, parsing: small)["a"] == 3)
    }

    /// Names match by code point, as RFC 8259 compares them, so a decomposed é is another name.
    @Test func namesMatchByCodePoint() throws {
        struct Café: Codable, Equatable {
            let café: Int
        }
        for text in [#"{"caf\u00e9": 1}"#, #"{"café": 1}"#] {
            #expect(try JSONValueDecoder().decode(Café.self, parsing: text) == throughAValue(Café.self, text))
        }
        let decomposed = "{\"cafe\u{301}\": 1}"
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(Café.self, parsing: decomposed) }
        #expect(throws: DecodingError.self) { try throughAValue(Café.self, decomposed) }
    }

    @Test func numbersConvertAsFromAValue() throws {
        let text = #"[3, 3.0, -0, 1e2, 9223372036854775807, 1e308, -12.5]"#
        #expect(try JSONValueDecoder().decode([Double].self, parsing: text) == throughAValue([Double].self, text))
        #expect(try JSONValueDecoder().decode([Int].self, parsing: "[3, 3.0, 1e2]") == [3, 3, 100])
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(Int.self, parsing: "3.5") }
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(UInt8.self, parsing: "300") }
        #expect(try JSONValueDecoder().decode(String?.self, parsing: "null") == nil)
    }

    /// Such a number used to become infinity, which prints as `null`.
    @Test func numbersTooLargeForADoubleFail() throws {
        let digits = String(repeating: "9", count: 400)
        for number in ["1e400", "-1e400", "1.5E+309", digits, "-" + digits, digits + ".5", digits.prefix(250) + "e99"] {
            let text = #"{"a": [1, "# + number + "]}"
            let error = try #require(throws: JSONValue.ParseError.self) { try JSONValue(parsing: text) }
            #expect(error.message == "number too large for a Double" && error.offset == 10)
            let decoding = try #require(throws: DecodingError.self) {
                try JSONValueDecoder().decode(JSONValue.self, parsing: text)
            }
            guard case .dataCorrupted(let context) = decoding else { Issue.record("\(decoding)"); continue }
            #expect(context.underlyingError as? JSONValue.ParseError == error)
        }
        // The largest Double, the same with as many digits as it takes, and numbers too small to tell from zero
        let largest = "1" + String(repeating: "0", count: 308)
        #expect(
            try JSONValue(parsing: "[1.7976931348623157e308, \(largest), 1e-400, 0e999]")
                == [.number(.greatestFiniteMagnitude), .number(1e308), .number(0), .number(0)])
    }

    @Test func wholeNumbersAboveIntMaxDecodeExactly() throws {
        struct Counter: Decodable { let count: UInt64 }
        let decoder = JSONValueDecoder()
        #expect(
            try decoder.decode([UInt64].self, parsing: "[12345678901234567890, 18446744073709551615, -0]")
                == [12_345_678_901_234_567_890, .max, 0])
        #expect(try decoder.decode(UInt64.self, parsing: "12345678901234567890") == 12_345_678_901_234_567_890)
        #expect(
            try decoder.decode(Counter.self, parsing: #"{"count": 12345678901234567890}"#).count
                == 12_345_678_901_234_567_890)
        #expect(try decoder.decode([Int8].self, parsing: "[-128, 127]") == [-128, 127])
        #expect(throws: DecodingError.self) { try decoder.decode(UInt64.self, parsing: "18446744073709551616") }
        #expect(throws: DecodingError.self) { try decoder.decode(UInt64.self, parsing: "-1") }
        #expect(throws: DecodingError.self) { try decoder.decode(Int.self, parsing: "9223372036854775808") }
        #expect(throws: DecodingError.self) { try decoder.decode(Int8.self, parsing: "-129") }
    }

    @Test func malformedTextFailsWhereParsingFails() throws {
        let inputs = [
            "", "[1,", "{\"a\" 1}", "{\"a\": 1,}", "[1 2]", "tru", "nul", "01", "-", "1.", "1e", "\"abc", "\"\\x\"",
            "\"\\u12\"", "\"\\ud800\"", "\"\\udc00\"", "\"\\ud800\\u0041\"", "\"\u{01}\"", "{1: 2}", "[] []",
            "{\"a\": }",
        ]
        for input in inputs {
            // When the same text is parsed and decoded
            var parseError: JSONValue.ParseError?
            do { _ = try JSONValue(parsing: input) } catch { parseError = error }
            let decodingError = try #require(throws: DecodingError.self) {
                try JSONValueDecoder().decode(JSONValue.self, parsing: input)
            }

            // Then both fail with the same message at the same offset
            guard case .dataCorrupted(let context) = decodingError else {
                Issue.record("\(decodingError)")
                continue
            }
            #expect(context.underlyingError as? JSONValue.ParseError == parseError, "\(input)")
        }
    }

    /// Too deep a nesting fails before the decoder recurses that far. (Parsing the same text recurses deeper than a
    /// test thread's stack allows in a debug build, so the parser's own error is not compared here.)
    @Test func tooDeepANestingFails() throws {
        let error = try #require(throws: DecodingError.self) {
            try JSONValueDecoder().decode(
                JSONValue.self, parsing: String(repeating: "[", count: 513) + String(repeating: "]", count: 513))
        }
        guard case .dataCorrupted(let context) = error else {
            Issue.record("\(error)")
            return
        }
        let parseError = try #require(context.underlyingError as? JSONValue.ParseError)
        #expect(parseError.message == "nesting too deep")
        #expect(parseError.offset == 512)
    }

    @Test func errorsMatchDecodingAValue() throws {
        let text = #"{"title": "A", "price": "cheap", "available": true, "reviews": [], "ratings": {}}"#
        let direct = try #require(throws: DecodingError.self) {
            try JSONValueDecoder().decode(Book.self, parsing: text)
        }
        let throughValue = try #require(throws: DecodingError.self) { try throughAValue(Book.self, text) }
        #expect(String(describing: direct) == String(describing: throughValue))
        let missing = try #require(throws: DecodingError.self) {
            try JSONValueDecoder().decode([Review].self, parsing: #"[{"stars": 1, "by": "a"}, {"stars": 2}]"#)
        }
        guard case .keyNotFound(let key, let context) = missing else {
            Issue.record("\(missing)")
            return
        }
        #expect(key.stringValue == "by")
        #expect(context.codingPath.map(\.intValue) == [1])
    }
}
