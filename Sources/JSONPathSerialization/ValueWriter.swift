#if Serialization
internal import JSONPath
internal import NewCodable

/// A `CommonEncoder` that builds one `JSONValue`; a value that encodes nothing is an empty object, as with
/// ``JSONValueEncoder``.
struct ValueWriter: CommonEncoder {
    typealias ArrayEncoder = ArrayWriter
    typealias DictionaryEncoder = ObjectWriter
    typealias StructEncoder = ObjectWriter

    var value: JSONValue = .object([:])
    let codingPath: CodingPath

    init(codingPath: CodingPath) {
        self.codingPath = codingPath
    }

    /// An integer that fits in `Int` is ``JSONValue/integer(_:)``, a larger one ``JSONValue/number(_:)``.
    private mutating func set(_ integer: some FixedWidthInteger) {
        value = Int(exactly: integer).map(JSONValue.integer) ?? .number(Double(integer))
    }

    mutating func encodeNil() throws(CodingError.Encoding) { value = .null }
    mutating func encode(_ bool: Bool) throws(CodingError.Encoding) { value = .bool(bool) }
    mutating func encode(_ value: Int) throws(CodingError.Encoding) { self.value = .integer(value) }
    mutating func encode(_ value: Int8) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: Int16) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: Int32) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: Int64) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: Int128) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: UInt) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: UInt8) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: UInt16) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: UInt32) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: UInt64) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: UInt128) throws(CodingError.Encoding) { set(value) }
    mutating func encode(_ value: Float) throws(CodingError.Encoding) { try encode(Double(value)) }

    mutating func encode(_ value: Double) throws(CodingError.Encoding) {
        guard value.isFinite else {
            throw CodingError.invalidEncodedValue(
                valueDescription: "\(value)", at: codingPath, debugDescription: "\(value) is not valid JSON.")
        }
        self.value = .number(value)
    }

    mutating func encodeString(_ string: String) throws(CodingError.Encoding) { value = .string(string) }
    mutating func encodeString(_ span: UTF8Span) throws(CodingError.Encoding) { value = .string(String(copying: span)) }

    /// Bytes as an array of numbers, as the default `encodeBytes(_:count:)` writes them.
    mutating func encodeBytes(_ span: RawSpan) throws(CodingError.Encoding) {
        // Every byte of the span is initialized, and a byte has no alignment to respect.
        value = .array(span.withUnsafeBytes { buffer in unsafe buffer.map { .integer(Int($0)) } })
    }

    mutating func encodeStructFields(
        count: Int?, _ closure: (inout ObjectWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var writer = ObjectWriter(capacity: count, codingPath: codingPath)
        try closure(&writer)
        value = .object(keys: writer.keys, values: writer.values)
    }

    mutating func encodeDictionary(
        elementCount: Int?, _ closure: (inout ObjectWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        try encodeStructFields(count: elementCount, closure)
    }

    mutating func encodeArray(
        elementCount: Int?, _ closure: (inout ArrayWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var writer = ArrayWriter(capacity: elementCount, codingPath: codingPath)
        try closure(&writer)
        value = .array(writer.elements)
    }

    mutating func encodeEnumCase(_ name: UTF8Span) throws(CodingError.Encoding) {
        value = .object(keys: [String(copying: name)], values: [.object([:])])
    }

    mutating func encodeEnumCase(
        _ name: UTF8Span, associatedValueCount: Int,
        _ associatedValueClosure: (inout ObjectWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        let key = String(copying: name)
        var values = ValueWriter(codingPath: codingPath.appending(key))
        try values.encodeStructFields(count: associatedValueCount, associatedValueClosure)
        value = .object(keys: [key], values: [values.value])
    }

    /// An `Encodable` type that is not `CommonEncodable`, through ``JSONValueEncoder``.
    @_disfavoredOverload
    mutating func encode(_ value: some Encodable) throws(CodingError.Encoding) {
        do {
            self.value = try JSONValueEncoder().encode(value)
        } catch {
            throw CodingError.invalidEncodedValue(
                valueDescription: "\(value)", at: codingPath, debugDescription: "\(error)")
        }
    }
}

/// The members of an object, in the order they are encoded; a repeated key keeps its first place and its last value.
/// Arrays rather than an `OrderedDictionary`, whose generic code would not be specialized here.
struct ObjectWriter: CommonStructEncoder, CommonDictionaryEncoder {
    typealias KeyEncoder = ValueWriter
    typealias ValueEncoder = ValueWriter

    private(set) var keys: [String] = []
    private(set) var values: [JSONValue] = []
    let codingPath: CodingPath

    init(capacity: Int?, codingPath: CodingPath) {
        self.codingPath = codingPath
        keys.reserveCapacity(capacity ?? 0)
        values.reserveCapacity(capacity ?? 0)
    }

    mutating func encode(
        key: UTF8Span, valueEncoder: (inout ValueWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        let key = String(copying: key)
        var writer = ValueWriter(codingPath: codingPath.appending(key))
        try valueEncoder(&writer)
        keys.append(key)
        values.append(writer.value)
    }

    mutating func encodeKey(
        keyEncoder: (inout ValueWriter) throws(CodingError.Encoding) -> Void,
        valueEncoder: (inout ValueWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var keyWriter = ValueWriter(codingPath: codingPath)
        try keyEncoder(&keyWriter)
        let key: String
        switch keyWriter.value {
        case .string(let string): key = string
        case .integer(let integer): key = String(integer)
        default:
            throw CodingError.invalidEncodedValue(
                valueDescription: "\(keyWriter.value)", at: codingPath,
                debugDescription: "A JSON object key must be a string.")
        }
        var writer = ValueWriter(codingPath: codingPath.appending(key))
        try valueEncoder(&writer)
        keys.append(key)
        values.append(writer.value)
    }
}

/// The elements of an array, in the order they are encoded.
struct ArrayWriter: CommonArrayEncoder {
    typealias ElementEncoder = ValueWriter

    private(set) var elements: [JSONValue] = []
    let codingPath: CodingPath

    init(capacity: Int?, codingPath: CodingPath) {
        self.codingPath = codingPath
        elements.reserveCapacity(capacity ?? 0)
    }

    mutating func encodeElement(
        _ elementEncoder: (inout ValueWriter) throws(CodingError.Encoding) -> Void
    ) throws(CodingError.Encoding) {
        var writer = ValueWriter(codingPath: codingPath.appending(index: elements.count))
        try elementEncoder(&writer)
        elements.append(writer.value)
    }
}
#endif
