import JSONPath
import Testing

@Suite("JSONValue Codable bridge")
struct JSONValueCodingTests {
    struct Book: Codable, Equatable {
        enum Kind: String, Codable { case reference, fiction }
        var title: String
        var kind: Kind
        var price: Double
        var pages: Int?
        var tags: [String]
        var ratings: [String: Int]
    }

    @Test func roundTripsCodableTypes() throws {
        let book = Book(title: "Moby Dick", kind: .fiction, price: 8.99, pages: nil, tags: ["sea"], ratings: ["a": 5])
        let value = try JSONValueEncoder().encode(book)
        #expect(
            value == ["title": "Moby Dick", "kind": "fiction", "price": 8.99, "tags": ["sea"], "ratings": ["a": 5]])
        #expect(try JSONValueDecoder().decode(Book.self, from: value) == book)
    }

    @Test func decodesQueryResults() throws {
        let document = try JSONValue(
            parsing:
                #"{"books": [{"title": "A", "kind": "reference", "price": 1, "tags": [], "ratings": {}}, {"title": "B", "kind": "fiction", "price": 2.5, "pages": 300, "tags": ["x"], "ratings": {"z": 1}}]}"#
        )
        let books = try JSONValueDecoder().decode(
            Book.self, from: JSONPath("$.books[?@.price > 2]").values(in: document))
        #expect(books.map(\.title) == ["B"])
        #expect(books[0].pages == 300)
    }

    @Test func keyedContainersExposeKeysInDocumentOrder() throws {
        struct Keys: Decodable {
            let keys: [String]
            init(from decoder: any Decoder) throws {
                struct Key: CodingKey {
                    var stringValue: String
                    var intValue: Int? { nil }
                    init(stringValue: String) { self.stringValue = stringValue }
                    init?(intValue: Int) { nil }
                }
                keys = try decoder.container(keyedBy: Key.self).allKeys.map(\.stringValue)
            }
        }
        let value = try JSONValue(parsing: #"{"z": 1, "a": 2, "m": 3}"#)
        #expect(try JSONValueDecoder().decode(Keys.self, from: value).keys == ["z", "a", "m"])
    }

    @Test func numbersAndErrors() throws {
        #expect(try JSONValueDecoder().decode(Double.self, from: JSONValue.integer(3)) == 3)
        #expect(try JSONValueDecoder().decode(Int.self, from: JSONValue.number(4.0)) == 4)
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(Int.self, from: JSONValue.number(4.5)) }
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(UInt8.self, from: JSONValue.integer(300)) }
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode(Int.self, from: JSONValue.string("x")) }
        #expect(throws: DecodingError.self) { try JSONValueDecoder().decode([Int].self, from: JSONValue.object([:])) }
        #expect(throws: EncodingError.self) { try JSONValueEncoder().encode(Double.infinity) }
        #expect(try JSONValueEncoder().encode(UInt64.max) == .number(Double(UInt64.max)))
        #expect(try JSONValueEncoder().encode(Optional<Int>.none) == .null)
    }

    /// The path of every container and value, as `init(from:)` and `encode(to:)` see it and as errors report it.
    struct PathRecorder: Codable {
        let paths: [String]

        init(paths: [String]) { self.paths = paths }

        init(from decoder: any Decoder) throws {
            var paths = [Self.describe(decoder.codingPath)]
            var array = try decoder.unkeyedContainer()
            paths.append(Self.describe(array.codingPath))
            let object = try array.nestedContainer(keyedBy: JSONCodingKeyForTests.self)
            paths.append(Self.describe(object.codingPath))
            let leaf = try object.superDecoder(forKey: JSONCodingKeyForTests(stringValue: "leaf"))
            paths.append(Self.describe(leaf.codingPath))
            self.paths = paths
        }

        func encode(to encoder: any Encoder) throws {
            var array = encoder.unkeyedContainer()
            var object = array.nestedContainer(keyedBy: JSONCodingKeyForTests.self)
            let leaf = object.superEncoder(forKey: JSONCodingKeyForTests(stringValue: "leaf"))
            var single = leaf.singleValueContainer()
            try single.encode(Self.describe(leaf.codingPath))
        }

        static func describe(_ path: [any CodingKey]) -> String {
            path.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: "/")
        }
    }

    struct JSONCodingKeyForTests: CodingKey {
        var stringValue: String
        var intValue: Int?
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }

    @Test func decodersAndContainersReportTheirCodingPath() throws {
        // Given a recorder nested under a key and an index
        struct Outer: Decodable { let items: [PathRecorder] }
        let value: JSONValue = ["items": [[["leaf": 1]], [["leaf": 2]]]]

        // When it is decoded
        let outer = try JSONValueDecoder().decode(Outer.self, from: value)

        // Then each level sees the path down to it
        #expect(outer.items[1].paths == ["items/1", "items/1", "items/1/0", "items/1/0/leaf"])
    }

    @Test func encodersReportTheirCodingPath() throws {
        struct Outer: Encodable { let items: [PathRecorder] }
        let value = try JSONValueEncoder().encode(Outer(items: [PathRecorder(paths: []), PathRecorder(paths: [])]))
        #expect(value["items"]?[1]?[0]?["leaf"] == "items/1/0/leaf")
    }

    @Test func errorsReportTheCodingPath() throws {
        // Given a value whose fault sits deep inside arrays and objects
        struct Review: Codable { let stars: Int }
        struct Book: Codable { let reviews: [Review] }
        let value: JSONValue = [["reviews": [["stars": 5], ["stars": "many"]]]]
        let infinite = [Book(reviews: []), Book(reviews: [Review(stars: 1)])]

        // When it is decoded, or a non-finite number is encoded
        let decoding = try #require(throws: DecodingError.self) {
            try JSONValueDecoder().decode([Book].self, from: value)
        }
        struct Price: Encodable { let amounts: [Double] }
        let encoding = try #require(throws: EncodingError.self) {
            try JSONValueEncoder().encode(["shop": Price(amounts: [1, .infinity])])
        }

        // Then the errors carry the path to the fault
        guard case .typeMismatch(_, let context) = decoding else { Issue.record("\(decoding)"); return }
        #expect(PathRecorder.describe(context.codingPath) == "0/reviews/1/stars")
        guard case .invalidValue(_, let encodingContext) = encoding else { Issue.record("\(encoding)"); return }
        #expect(PathRecorder.describe(encodingContext.codingPath) == "shop/amounts/1")
        #expect(try JSONValueEncoder().encode(infinite)[1]?["reviews"]?[0]?["stars"] == 1)
    }

    @Test func decodingQueryResultsReportsTheIndex() throws {
        struct Pet: Decodable { let name: String }
        let error = try #require(throws: DecodingError.self) {
            try JSONValueDecoder().decode(Pet.self, from: [["name": "Rex"], ["name": 3]])
        }
        guard case .typeMismatch(_, let context) = error else { Issue.record("\(error)"); return }
        #expect(PathRecorder.describe(context.codingPath) == "1/name")
        #expect(try JSONValueDecoder().decode(JSONValue.self, from: [1, "a"]) == [1, "a"])
    }

    @Test func printsEveryKindOfValue() throws {
        // Given strings that need escaping, multibyte text, every number shape and empty containers
        let value: JSONValue = [
            "text": .string("quote \" backslash \\ slash / tab \t newline \n bell \u{07} nul \u{00} é 🎈"),
            "integers": [0, 7, -42, .integer(Int.max), .integer(Int.min)],
            "numbers": [.number(2.5), .number(-0.125), .number(1e20), .number(3), .number(-0.0), .number(1e-7)],
            "other": [true, false, nil, [], [:], .number(.infinity)],
        ]

        // When it is printed compactly and pretty
        let compact = value.jsonString
        let pretty = value.jsonString(prettyPrinted: true, sortedKeys: true)

        // Then the text is exactly what it was
        #expect(
            compact
                == #"{"text":"quote \" backslash \\ slash / tab \t newline \n bell \u0007 nul \u0000 é 🎈","integers":[0,7,-42,9223372036854775807,-9223372036854775808],"numbers":[2.5,-0.125,1e+20,3,0,1e-07],"other":[true,false,null,[],{},null]}"#
        )
        #expect(pretty.hasPrefix("{\n  \"integers\": [\n    0,\n    7,"))
        #expect(
            pretty.hasSuffix(
                "\"text\": \"quote \\\" backslash \\\\ slash / tab \\t newline \\n bell \\u0007 nul \\u0000 é 🎈\"\n}"))
        #expect(try JSONValue(parsing: compact) == JSONValue(parsing: pretty))
    }

    @Test func nilPropertiesAreLeftOutUnlessAskedFor() throws {
        // Given optional properties of every kind, nil, in an encoder that writes them and one that does not
        struct Optionals: Encodable {
            var text: String? = nil
            var count: Int? = nil
            var ratio: Double? = nil
            var flag: Bool? = nil
            var small: UInt8? = nil
            var nested: [String]? = nil
            var present: Int? = 1
        }
        var writesNull = JSONValueEncoder()
        writesNull.nilEncoding = .null

        // When they are encoded
        let omitted = try JSONValueEncoder().encode(Optionals())
        let written = try writesNull.encode(Optionals())

        // Then the default leaves them out, as synthesized Codable asks, and `.null` writes them in order
        #expect(omitted == ["present": 1])
        #expect(
            written == [
                "text": nil, "count": nil, "ratio": nil, "flag": nil, "small": nil, "nested": nil, "present": 1,
            ])
        #expect(written.objectValue?.keys == ["text", "count", "ratio", "flag", "small", "nested", "present"])
    }

    @Test func prettyPrinting() throws {
        let value: JSONValue = ["b": [1, ["c": true]], "a": [:], "e": []]
        #expect(
            value.jsonString(prettyPrinted: true)
                == "{\n  \"b\": [\n    1,\n    {\n      \"c\": true\n    }\n  ],\n  \"a\": {},\n  \"e\": []\n}")
        #expect(value.jsonString(prettyPrinted: false, sortedKeys: true) == #"{"a":{},"b":[1,{"c":true}],"e":[]}"#)
        #expect(try JSONValue(parsing: value.jsonString(prettyPrinted: true)) == value)
    }
}
