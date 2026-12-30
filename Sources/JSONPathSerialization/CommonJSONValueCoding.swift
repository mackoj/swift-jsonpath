#if Serialization
public import JSONPath
public import Serialization

/// Decodes swift-serialization's `CommonDeserializable` types from a ``JSONPath/JSONValue`` tree, such as values a query selects.
///
/// ```swift
/// @CommonSerializable
/// @CommonDeserializable
/// struct Book { let title: String; let price: Double }
/// let books = try CommonJSONValueDecoder().decode(Book.self, from: JSONPath("$.store.book[*]").values(in: store))
/// ```
///
/// Reads a value the way ``JSONPath/JSONValueDecoder`` does: a `String` is a JSON string, an integer type accepts an
/// integral number that fits, object members are read in document order. Enum cases use a one-member object from
/// their name to associated values (`{"point": {}}`); a bare string is accepted for a case without associated values.
/// `Decodable` types that are not `CommonDeserializable` use swift-serialization's consuming `Decodable` adapter.
///
/// Available with the `Serialization` trait.
public struct CommonJSONValueDecoder: Hashable, Sendable {
    public init() {}

    public func decode<T: CommonDeserializable & ~Copyable>(
        _ type: T.Type = T.self, from value: JSONValue
    ) throws(DeserializationError) -> T {
        try T.deserialize(from: ValueReader(value: value))
    }

    /// Decodes each value of an array, such as the result of a JSONPath query.
    public func decode<T: CommonDeserializable>(
        _ type: T.Type = T.self, from values: [JSONValue]
    ) throws(DeserializationError) -> [T] {
        var decoded: [T] = []
        decoded.reserveCapacity(values.count)
        for value in values { decoded.append(try decode(type, from: value)) }
        return decoded
    }

    @_disfavoredOverload
    public func decode<T: Decodable>(
        _ type: T.Type = T.self, from value: JSONValue
    ) throws(DeserializationError) -> T {
        try ValueReader(value: value).deserialize(type)
    }
}

/// Encodes swift-serialization's `CommonSerializable` types as a ``JSONPath/JSONValue`` tree, keeping the order in which
/// members are encoded.
///
/// Writes what ``JSONPath/JSONValueEncoder`` writes for the same value: an integer that fits in `Int` is
/// ``JSONPath/JSONValue/integer(_:)``, other numbers ``JSONPath/JSONValue/number(_:)``, and a non-finite number is an
/// error. Enum cases are one-member objects from their name to associated values. `Encodable` types that are not
/// `CommonSerializable` use ``JSONPath/JSONValueEncoder``.
///
/// Available with the `Serialization` trait.
public struct CommonJSONValueEncoder: Hashable, Sendable {
    public init() {}

    public func encode(_ value: borrowing some CommonSerializable & ~Copyable) throws(SerializationError) -> JSONValue {
        let output = ValueOutput()
        try value.serialize(to: ValueWriter(output: output))
        return output.value ?? .object([:])
    }

    @_disfavoredOverload
    public func encode(_ value: some Encodable) throws(SerializationError) -> JSONValue {
        do {
            return try JSONValueEncoder().encode(value)
        } catch {
            throw .invalidValue("Encodable value", message: "\(error)")
        }
    }
}

/// Reads and writes itself with swift-serialization coders. The JSON coders preserve member order and the precision
/// represented by this library's integer and floating-point cases.
extension JSONValue: CommonSerializable, CommonDeserializable {
    public func serialize(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        try serializeValue(to: serializer)
    }

    public static func deserialize(
        from deserializer: consuming some CommonDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> Self {
        try deserializer.deserializeAny(CommonJSONValueVisitor())
    }

    private func serializeValue(
        to serializer: consuming some CommonSerializer & ~Copyable & ~Escapable
    ) throws(SerializationError) {
        switch self {
        case .null:
            try serializer.serializeNil()
        case .bool(let value):
            try serializer.serialize(value)
        case .integer(let value):
            try serializer.serialize(value)
        case .number(let value):
            try serializer.serialize(value)
        case .string(let value):
            try serializer.serialize(value)
        case .array(let elements):
            var array = try serializer.beginArray(elementCount: elements.count)
            for element in elements { try array.serialize(element) }
            try array.finish()
        case .object(let members):
            var object = try serializer.beginDictionary(pairCount: members.count)
            for (key, value) in members { try object.serialize(key: key, value: value) }
            try object.finish()
        }
    }
}

/// Builds a `JSONValue` from values visited by a common deserializer.
struct CommonJSONValueVisitor: CommonDeserializationVisitor {
    typealias DeserializedValue = JSONValue

    func visit(_ bool: Bool) throws(DeserializationError) -> JSONValue { .bool(bool) }
    func visit(_ integer: Int64) throws(DeserializationError) -> JSONValue { number(integer) }
    func visit(_ integer: UInt64) throws(DeserializationError) -> JSONValue { number(integer) }
    func visit(_ integer: Int128) throws(DeserializationError) -> JSONValue { number(integer) }
    func visit(_ integer: UInt128) throws(DeserializationError) -> JSONValue { number(integer) }
    func visit(_ double: Double) throws(DeserializationError) -> JSONValue { .number(double) }
    func visitUTF8Bytes(_ buffer: UTF8Span) throws(DeserializationError) -> JSONValue {
        .string(String(copying: buffer))
    }
    func visitString(_ string: String) throws(DeserializationError) -> JSONValue { .string(string) }
    func visitNone() throws(DeserializationError) -> JSONValue { .null }

    func visit(
        deserializer: inout some CommonDictionaryDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> JSONValue {
        var keys: [String] = []
        var values: [JSONValue] = []
        while let key = try deserializer.nextKey() {
            keys.append(key)
            values.append(try deserializer.nextValue().deserialize(JSONValue.self))
        }
        return .object(keys: keys, values: values)
    }

    func visit(
        deserializer: inout some CommonArrayDeserializer & ~Copyable & ~Escapable
    ) throws(DeserializationError) -> JSONValue {
        var elements: [JSONValue] = []
        elements.reserveCapacity(deserializer.capacityHint ?? 0)
        try deserializer.deserializeEachElement { element throws(DeserializationError) in
            elements.append(try element.deserialize(JSONValue.self))
        }
        return .array(elements)
    }

    private func number(_ integer: some FixedWidthInteger) -> JSONValue {
        Int(exactly: integer).map(JSONValue.integer) ?? .number(Double(integer))
    }
}

#endif
