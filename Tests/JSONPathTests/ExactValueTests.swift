import Foundation
import JSONPath
import Testing

/// Integers, member names and numbers that Swift's own types would round, merge or turn into infinity.
@Suite("Exact values")
struct ExactValueTests {
    static let id: UInt64 = 12_345_678_901_234_567_890
    static let neighbour: UInt64 = 12_345_678_901_234_567_891

    @Test func aLargeIntegerSurvivesAQueryAndCodable() throws {
        // Given an ID above `Int.max`
        struct Order: Codable, Equatable { let id: UInt64 }
        let text = #"{"orders":[{"id":12345678901234567890}]}"#
        let document = try JSONValue(parsing: text)

        // When it is queried, decoded, encoded and printed
        let orders = try JSONValueDecoder().decode(Order.self, from: JSONPath("$.orders[*]").values(in: document))

        // Then no digit changes
        #expect(orders == [Order(id: Self.id)])
        #expect(try JSONValueEncoder().encode(Order(id: Self.id)) == ["id": .unsignedInteger(Self.id)])
        #expect(try JSONValueEncoder().encode(UInt64(7)) == 7)
        #expect(document.jsonString == text)
        #expect(try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) == document)
        #expect(try JSONEncoder().encode(document) == Data(text.utf8))
        #expect(document["orders"]?[0]?["id"]?.intValue == nil)
        #expect(document["orders"]?[0]?["id"]?.doubleValue == Double(Self.id))
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(Int.self, from: .unsignedInteger(Self.id)) }
    }

    @Test(arguments: JSONPath.Dialect.allCases)
    func largeIntegersCompareExactly(dialect: JSONPath.Dialect) throws {
        // Given neighbours that round to the same `Double`, above `Int.max` and below it
        let document: JSONValue = [
            .unsignedInteger(Self.id), .unsignedInteger(Self.neighbour), 9_007_199_254_740_993, 9_007_199_254_740_992,
        ]
        func select(_ filter: String) throws -> [JSONValue] {
            try JSONPath("$[?(\(filter))]", dialect: dialect).values(in: document)
        }

        // Then a filter tells them apart, and still compares with any number by value
        #expect(try select("@ == 12345678901234567890") == [.unsignedInteger(Self.id)])
        #expect(try select("@ > 12345678901234567890") == [.unsignedInteger(Self.neighbour)])
        #expect(try select("@ == 9007199254740993") == [9_007_199_254_740_993])
        #expect(try select("@ < 9007199254740993") == [9_007_199_254_740_992])
        #expect(try select("@ > 1e18").count == 2)
    }

    @Test func namesThatDifferOnlyInCodePointsAreTwoMembers() throws {
        // Given "é" composed and decomposed, in an object searched linearly and one with an index
        for padding in ["", (0..<20).map { ",\"k\($0)\":0" }.joined()] {
            let text = "{\"\u{e9}\":1,\"e\u{301}\":2\(padding)}"
            var document = try JSONValue(parsing: text)

            // Then each name finds its own value, however it is read
            #expect(document.jsonString == text)
            #expect(document["\u{e9}"] == 1)
            #expect(document["e\u{301}"] == 2)
            #expect(try JSONPointer("/e\u{301}").resolve(in: document) == 2)
            for dialect in JSONPath.Dialect.allCases {
                #expect(try JSONPath("$['e\u{301}']", dialect: dialect).values(in: document) == [2])
            }
            struct Composed: Decodable, Equatable {
                let value: Int
                enum CodingKeys: String, CodingKey { case value = "\u{e9}" }
            }
            #expect(try JSONValueDecoder().decode(Composed.self, from: document).value == 1)
            #expect(try JSONValueDecoder().decode(Composed.self, parsing: text).value == 1)
            #expect(
                try JSONValueDecoder().decode(JSONValue.Object.self, parsing: text).count
                    == document.objectValue?.count)

            // And a mutation reaches both
            #expect(try document.replace(JSONPath("$[?@ > 0]"), with: 9) == 2)
            #expect(document["\u{e9}"] == 9)
            #expect(document["e\u{301}"] == 9)
            document.remove(at: ["\u{e9}"])
            #expect(document["\u{e9}"] == nil)
            #expect(document["e\u{301}"] == 9)
        }
    }

    @Test func pathsAndPointersCompareByCodePoint() throws {
        #expect(NormalizedPath(["\u{e9}"]) != ["e\u{301}"])
        #expect(JSONPointer(tokens: ["\u{e9}"]) != JSONPointer(tokens: ["e\u{301}"]))
        #expect(try JSONPath("$['\u{e9}']") != JSONPath("$['e\u{301}']"))
        #expect(try JSONPath("$[?@ == '\u{e9}']").values(in: ["\u{e9}", "e\u{301}"]).count == 1)
    }

    @Test func aNumberTooLargeForAFloatFails() throws {
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(Float.self, parsing: "1e300") }
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode([Float].self, from: [1e300]) }
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode([String: Float].self, from: ["a": -1e300]) }
        #expect(try JSONValueDecoder().decode([Float].self, parsing: "[1.5, 3e38]") == [1.5, 3e38])
    }

    @Test(arguments: ["1e300", "-1e300", "12345678901234567890"])
    func aSizeThatIsNoSizeSelectsNothing(size: String) throws {
        #expect(try JSONPath("$[?(@ size \(size))]", dialect: .jayway).values(in: [[1], "a", 1]) == [])
    }

    /// An expression may fail to parse or select nothing, but never trap.
    @Test(
        arguments: JSONPath.Dialect.allCases,
        [
            "9223372036854775807", "-9223372036854775808", "-9223372036854775807", "9007199254740991",
            "-9007199254740991",
        ])
    func extremeIndicesAreSafe(dialect: JSONPath.Dialect, index: String) {
        for selector in [
            "[\(index)]", "[\(index):]", "[:\(index)]", "[::\(index)]", "[\(index):\(index):\(index)]", "[0,\(index)]",
            "[?@[\(index)] == 1]", ".index(\(index))", "[?(@ size \(index))]",
        ] {
            let values = try? JSONPath("$" + selector, dialect: dialect).values(in: [1, 2, 3])
            #expect((values ?? []).count <= 3)
        }
    }

    @Test func aParseErrorSaysWhere() throws {
        let error = try #require(throws: JSONPath.ParseError.self) { try JSONPath("$.a[?@.b < ]") }
        #expect("\(error)" == "\(error.message) at position \(error.position)")
    }
}
