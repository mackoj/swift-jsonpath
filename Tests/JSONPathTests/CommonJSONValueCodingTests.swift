#if Serialization
import Foundation
import JSONPath
import JSONPathSerialization
import Serialization
import SerializationJSON
import Testing

@CommonSerializable
@CommonDeserializable
private struct Book: Codable, Equatable {
    let title: String
    let price: Double
    let pages: Int?
    let tags: [String]
    let ratings: [String: Int]
}

@CommonSerializable
@CommonDeserializable
private enum Shape: Codable, Equatable {
    case circle(radius: Double)
    case point
}

@CommonSerializable
@CommonDeserializable
private struct Drawing: Equatable {
    let shapes: [Shape]
}

@CommonSerializable
@CommonDeserializable
private struct Counter: Equatable {
    let count: UInt8
}

@CommonSerializable
@CommonDeserializable
private struct Label: Equatable {
    let text: String
}

@CommonSerializable
@CommonDeserializable
private struct Reading: Equatable {
    let value: Double
}

@CommonSerializable
@CommonDeserializable
private struct Envelope: Equatable {
    let id: Int
    let payload: JSONValue
}

/// Codable only: it goes through `JSONValueDecoder`.
private struct Version: Codable, Equatable {
    let major: Int
    let minor: Int
}

@CommonSerializable
@CommonDeserializable
private struct Release: Equatable {
    let version: Version
}

private struct RawBytes: CommonSerializable {
    let bytes: [UInt8]

    func serialize(to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable) throws(SerializationError) {
        try serializer.serializeBytes(bytes.span.bytes)
    }
}

private let document: JSONValue = [
    "books": [
        ["title": "A", "price": 1, "tags": [], "ratings": [:]],
        ["title": "B", "price": 2.5, "pages": 300, "tags": ["x"], "ratings": ["z": 1]],
    ]
]

@Suite("JSONValue swift-serialization bridge")
struct CommonJSONValueCodingTests {
    @Test func decodesQueryResults() throws {
        let books = try CommonJSONValueDecoder().decode(
            Book.self, from: JSONPath("$.books[?@.price > 2]").values(in: document))
        #expect(books == [Book(title: "B", price: 2.5, pages: 300, tags: ["x"], ratings: ["z": 1])])
    }

    @Test func decodesWhatJSONValueDecoderDecodes() throws {
        let values = try JSONPath("$.books[*]").values(in: document)
        #expect(
            try CommonJSONValueDecoder().decode(Book.self, from: values)
                == JSONValueDecoder().decode(Book.self, from: values))
    }

    @Test func encodesWhatJSONValueEncoderEncodes() throws {
        let book = Book(title: "B", price: 2.5, pages: 300, tags: ["x"], ratings: ["z": 1])
        #expect(try CommonJSONValueEncoder().encode(book) == JSONValueEncoder().encode(book))
        #expect(try CommonJSONValueEncoder().encode(Shape.point) == JSONValueEncoder().encode(Shape.point))
        #expect(
            try CommonJSONValueEncoder().encode(Shape.circle(radius: 2))
                == JSONValueEncoder().encode(Shape.circle(radius: 2)))
    }

    /// Common serialization writes a `nil` property as `null`; synthesized Codable leaves the key out.
    @Test func writesNilAsNullAsTheMacroAsks() throws {
        let book = Book(title: "B", price: 2.5, pages: nil, tags: [], ratings: [:])
        #expect(try CommonJSONValueEncoder().encode(book)["pages"] == .null)
        #expect(try JSONValueEncoder().encode(book)["pages"] == nil)
    }

    @Test func roundTripsEnums() throws {
        let drawing = Drawing(shapes: [.circle(radius: 2), .point])
        let value = try CommonJSONValueEncoder().encode(drawing)
        #expect(value == ["shapes": [["circle": ["radius": 2.0]], ["point": [:]]]])
        #expect(try CommonJSONValueDecoder().decode(Drawing.self, from: value) == drawing)
        #expect(
            try CommonJSONValueDecoder().decode(Drawing.self, from: ["shapes": ["point"]]) == Drawing(shapes: [.point]))
    }

    @Test func readsIntegralNumbersAsIntegers() throws {
        #expect(try CommonJSONValueDecoder().decode(Counter.self, from: ["count": 3.0]) == Counter(count: 3))
        #expect(throws: DeserializationError.self) {
            try CommonJSONValueDecoder().decode(Counter.self, from: ["count": 3.5])
        }
    }

    @Test func reportsTheCodingPath() throws {
        let error = try #require(throws: DeserializationError.self) {
            try CommonJSONValueDecoder().decode(Counter.self, from: ["count": 300])
        }
        #expect(error.structurePath?.description == "count")
        #expect(throws: DeserializationError.self) {
            try CommonJSONValueDecoder().decode(Label.self, from: ["text": 1])
        }
    }

    @Test func rejectsNonFiniteNumbers() {
        #expect(throws: SerializationError.self) {
            try CommonJSONValueEncoder().encode(Reading(value: .infinity))
        }
    }

    @Test func serializesRawBytesAsIntegerArrays() throws {
        #expect(try CommonJSONValueEncoder().encode(RawBytes(bytes: [0, 127, 255])) == [0, 127, 255])
    }

    @Test func bridgesCodableOnlyTypes() throws {
        let release = Release(version: Version(major: 1, minor: 2))
        let value = try CommonJSONValueEncoder().encode(release)
        #expect(value == ["version": ["major": 1, "minor": 2]])
        #expect(try CommonJSONValueDecoder().decode(Release.self, from: value) == release)
    }

    // MARK: JSONValue with swift-serialization's JSON coders

    @Test func jsonDeserializerReadsJSONValues() throws {
        let text = #"{"id": 7, "payload": {"b": [1, 2.5, -3e2, true, null, "é\n"], "a": {}}}"#
        let envelope = try JSONDeserializer().deserialize(Envelope.self, from: Array(text.utf8).span.bytes)
        #expect(envelope.id == 7)
        #expect(envelope.payload == (try JSONValue(parsing: text))["payload"])
        #expect(envelope.payload.objectValue?.keys == ["b", "a"])
    }

    /// The compliance suite's 232 KB of real-world JSON reads the same through both parsers.
    @Test func jsonDeserializerReadsTheComplianceSuiteAsJSONValueParsingDoes() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(
            "Fixtures/cts.json")
        let bytes = Array(try Data(contentsOf: url))
        #expect(try JSONDeserializer().deserialize(JSONValue.self, from: bytes.span.bytes) == JSONValue(parsing: bytes))
    }

    @Test func jsonSerializerWritesJSONValues() throws {
        let value: JSONValue = ["b": [1, 2.5, true, nil, "é\n"], "a": [:]]
        let bytes: [UInt8] = try JSONSerializer().serialize(value) { span in
            span.withUnsafeBytes { unsafe Array($0) }
        }
        let text = String(decoding: bytes, as: UTF8.self)
        #expect(try JSONValue(parsing: text) == value)
        #expect(text.hasPrefix(#"{"b":"#))
    }
}
#endif
