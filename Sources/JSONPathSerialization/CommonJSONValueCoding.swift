#if Serialization
public import JSONPath
public import NewCodable

/// Decodes swift-serialization's `CommonDecodable` types from a ``JSONPath/JSONValue`` tree, such as the values a
/// query selects.
///
/// ```swift
/// @CommonDecodable
/// struct Book { let title: String; let price: Double }
/// let books = try CommonJSONValueDecoder().decode(Book.self, from: JSONPath("$.store.book[*]").values(in: store))
/// ```
///
/// Reads a value the way ``JSONPath/JSONValueDecoder`` does: a `String` is a JSON string, an integer type accepts an
/// integral number that fits, object members are read in document order. An enum case is a one-member object from
/// its name to its associated values (`{"point": {}}`), as with Codable; a bare string is read as a case without
/// associated values too. A `Decodable` type that is not `CommonDecodable` decodes through
/// ``JSONPath/JSONValueDecoder``. Errors are `CodingError.Decoding`s with the coding path.
///
/// Available with the `Serialization` trait.
public struct CommonJSONValueDecoder: Hashable, Sendable {
    public init() {}

    public func decode<T: CommonDecodable & ~Copyable>(
        _ type: T.Type = T.self, from value: JSONValue
    ) throws(CodingError.Decoding) -> T {
        var reader = ValueReader(value: value, codingPath: CodingPath([]))
        return try T.decode(from: &reader)
    }

    /// Decodes each value of an array, such as the result of a JSONPath query.
    public func decode<T: CommonDecodable>(
        _ type: T.Type = T.self, from values: [JSONValue]
    ) throws(CodingError.Decoding) -> [T] {
        var decoded: [T] = []
        decoded.reserveCapacity(values.count)
        for value in values { decoded.append(try decode(type, from: value)) }
        return decoded
    }
}

/// Encodes swift-serialization's `CommonEncodable` types as a ``JSONPath/JSONValue`` tree, keeping the order in which
/// members are encoded.
///
/// Writes what ``JSONPath/JSONValueEncoder`` writes for the same value: an integer that fits in `Int` is
/// ``JSONPath/JSONValue/integer(_:)``, other numbers ``JSONPath/JSONValue/number(_:)``, a non-finite number is an
/// error, an enum case is a one-member object from its name to its associated values. An `Encodable` type that is
/// not `CommonEncodable` encodes through ``JSONPath/JSONValueEncoder``.
///
/// Available with the `Serialization` trait.
public struct CommonJSONValueEncoder: Hashable, Sendable {
    public init() {}

    public func encode(_ value: borrowing some CommonEncodable & ~Copyable) throws(CodingError.Encoding) -> JSONValue {
        var writer = ValueWriter(codingPath: CodingPath([]))
        try value.encode(to: &writer)
        return writer.value
    }
}

/// `JSONValue` reads and writes itself with any swift-serialization coder: `NewJSONDecoder` parses JSON text into
/// one, and it can be a property of a `@CommonCodable` or `@JSONCodable` type.
///
/// Decoding needs a coder that supports `decodeAny`. An integer that fits in `Int` decodes as
/// ``JSONPath/JSONValue/integer(_:)``, any other number as ``JSONPath/JSONValue/number(_:)``; object members keep
/// their order.
extension JSONValue: CommonEncodable, CommonDecodable {
    public func encode(to encoder: inout some CommonEncoder & ~Copyable & ~Escapable) throws(CodingError.Encoding) {
        switch self {
        case .null: try encoder.encodeNil()
        case .bool(let bool): try encoder.encode(bool)
        case .integer(let integer): try encoder.encode(integer)
        case .number(let number): try encoder.encode(number)
        case .string(let string): try encoder.encodeString(string)
        case .array(let elements):
            try encoder.encodeArray(elementCount: elements.count) { writer throws(CodingError.Encoding) in
                for element in elements { try writer.encode(element) }
            }
        case .object(let members):
            try encoder.encodeDictionary(elementCount: members.count) { writer throws(CodingError.Encoding) in
                for (key, value) in members { try writer.encode(key: key, value: value) }
            }
        }
    }

    public static func decode(from decoder: inout some CommonDecoder & ~Escapable) throws(CodingError.Decoding) -> Self
    {
        try decoder.decodeAny(JSONValueVisitor())
    }
}

/// Builds a `JSONValue` from whatever a decoder visits.
struct JSONValueVisitor: CommonDecodingVisitor {
    typealias DecodedValue = JSONValue

    func visit(_ bool: Bool) throws(CodingError.Decoding) -> JSONValue { .bool(bool) }
    func visit(_ integer: Int64) throws(CodingError.Decoding) -> JSONValue { number(integer) }
    func visit(_ integer: UInt64) throws(CodingError.Decoding) -> JSONValue { number(integer) }
    func visit(_ integer: Int128) throws(CodingError.Decoding) -> JSONValue { number(integer) }
    func visit(_ integer: UInt128) throws(CodingError.Decoding) -> JSONValue { number(integer) }
    func visit(_ double: Double) throws(CodingError.Decoding) -> JSONValue { .number(double) }
    func visitUTF8Bytes(_ buffer: UTF8Span) throws(CodingError.Decoding) -> JSONValue {
        .string(String(copying: buffer))
    }
    func visitString(_ string: String) throws(CodingError.Decoding) -> JSONValue { .string(string) }
    func visitNone() throws(CodingError.Decoding) -> JSONValue { .null }

    func visit(decoder: inout some CommonStructDecoder & ~Escapable) throws(CodingError.Decoding) -> JSONValue {
        // Arrays rather than an `OrderedDictionary`, whose generic code would not be specialized here.
        var keys: [String] = []
        var values: [JSONValue] = []
        try decoder.decodeEachKeyAndValue { key, value throws(CodingError.Decoding) -> Bool in
            keys.append(key)
            values.append(try value.decode(JSONValue.self))
            return false  // Read on to the last member.
        }
        return .object(keys: keys, values: values)
    }

    func visit(decoder: inout some CommonArrayDecoder & ~Escapable) throws(CodingError.Decoding) -> JSONValue {
        var elements: [JSONValue] = []
        elements.reserveCapacity(decoder.sizeHint ?? 0)
        try decoder.decodeEachElement { element throws(CodingError.Decoding) in
            elements.append(try element.decode(JSONValue.self))
        }
        return .array(elements)
    }

    private func number(_ integer: some FixedWidthInteger) -> JSONValue {
        Int(exactly: integer).map(JSONValue.integer) ?? .number(Double(integer))
    }
}
#endif
