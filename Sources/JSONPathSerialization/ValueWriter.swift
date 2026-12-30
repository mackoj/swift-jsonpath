#if Serialization
internal import JSONPath
internal import Serialization

/// A consuming serializer that builds one `JSONValue`.
struct ValueWriter: CommonSerializer {
    typealias ArraySerializer = ArrayWriter
    typealias DictionarySerializer = ObjectWriter
    typealias StructSerializer = ObjectWriter
    typealias BytesSerializer = BytesWriter

    let output: ValueOutput
    let structurePath: StructurePath

    init(output: ValueOutput, structurePath: StructurePath = StructurePath([])) {
        self.output = output
        self.structurePath = structurePath
    }

    consuming func serializeNil() throws(SerializationError) { output.write(.null) }
    consuming func serialize(_ bool: Bool) throws(SerializationError) { output.write(.bool(bool)) }

    consuming func serialize(_ value: Int) throws(SerializationError) { output.write(.integer(value)) }
    consuming func serialize(_ value: Int8) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: Int16) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: Int32) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: Int64) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: Int128) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: UInt) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: UInt8) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: UInt16) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: UInt32) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: UInt64) throws(SerializationError) { writeInteger(value) }
    consuming func serialize(_ value: UInt128) throws(SerializationError) { writeInteger(value) }

    private func writeInteger(_ value: some FixedWidthInteger) {
        output.write(Int(exactly: value).map(JSONValue.integer) ?? .number(Double(value)))
    }

    consuming func serialize(_ value: Float) throws(SerializationError) {
        try serialize(Double(value))
    }

    consuming func serialize(_ value: Float16) throws(SerializationError) {
        try serialize(Double(value))
    }

    consuming func serialize(_ value: Double) throws(SerializationError) {
        guard value.isFinite else {
            throw .invalidValue("non-finite number", at: structurePath)
        }
        output.write(.number(value))
    }

    consuming func serialize(_ string: String) throws(SerializationError) {
        output.write(.string(string))
    }

    consuming func serializeString(_ span: UTF8Span) throws(SerializationError) {
        output.write(.string(String(copying: span)))
    }

    consuming func beginStruct(fieldCount: Int?) throws(SerializationError) -> ObjectWriter {
        ObjectWriter(output: output, structurePath: structurePath, capacity: fieldCount)
    }

    consuming func beginDictionary(pairCount: Int?) throws(SerializationError) -> ObjectWriter {
        ObjectWriter(output: output, structurePath: structurePath, capacity: pairCount)
    }

    consuming func beginArray(elementCount: Int?) throws(SerializationError) -> ArrayWriter {
        ArrayWriter(output: output, structurePath: structurePath, capacity: elementCount)
    }

    consuming func beginBytes(byteCount: Int?) throws(SerializationError) -> BytesWriter {
        BytesWriter(output: output)
    }

    consuming func serializeEnumCase(_ field: some SerializationField) throws(SerializationError) {
        try field.withUTF8Span { name throws(SerializationError) in
            let key = String(copying: name)
            output.write(.object(keys: [key], values: [.object([:])]))
        }
    }

    consuming func serializeEnumCase(_ name: UTF8Span) throws(SerializationError) {
        let name = String(copying: name)
        output.write(.object(keys: [name], values: [.object([:])]))
    }

    consuming func beginEnumCase(
        _ field: some SerializationField, associatedValueCount: Int
    ) throws(SerializationError) -> ObjectWriter {
        try field.withUTF8Span { name throws(SerializationError) in
            let key = String(copying: name)
            let caseOutput = ValueOutput { associatedValues in
                output.write(.object(keys: [key], values: [associatedValues]))
            }
            return ObjectWriter(
                output: caseOutput,
                structurePath: structurePath.appending(key),
                capacity: associatedValueCount
            )
        }
    }

    consuming func beginEnumCase(
        _ name: UTF8Span, associatedValueCount: Int
    ) throws(SerializationError) -> ObjectWriter {
        let key = String(copying: name)
        let caseOutput = ValueOutput { associatedValues in
            output.write(.object(keys: [key], values: [associatedValues]))
        }
        return ObjectWriter(
            output: caseOutput,
            structurePath: structurePath.appending(key),
            capacity: associatedValueCount
        )
    }

    @_disfavoredOverload
    consuming func serialize(_ value: some Encodable) throws(SerializationError) {
        do {
            output.write(try JSONValueEncoder().encode(value))
        } catch {
            throw .invalidValue("Encodable value", at: structurePath, message: "\(error)")
        }
    }
}

/// Holds a produced value and notifies its parent when it is complete.
final class ValueOutput {
    private(set) var value: JSONValue?
    private let onWrite: ((JSONValue) -> Void)?

    init(onWrite: ((JSONValue) -> Void)? = nil) {
        self.onWrite = onWrite
    }

    func write(_ value: JSONValue) {
        self.value = value
        onWrite?(value)
    }
}

/// Object fields collected in their encoded order.
final class ObjectFields {
    private(set) var keys: [String] = []
    private(set) var values: [JSONValue] = []
    var pendingKey: String?
    var hasInvalidKey = false

    init(capacity: Int?) {
        keys.reserveCapacity(capacity ?? 0)
        values.reserveCapacity(capacity ?? 0)
    }

    func append(key: String, value: JSONValue) {
        if let index = keys.firstIndex(of: key) {
            values[index] = value
        } else {
            keys.append(key)
            values.append(value)
        }
    }
}

/// An object serializer used for both structs and dictionaries.
struct ObjectWriter: CommonStructSerializer, CommonDictionarySerializer {
    typealias ValueSerializer = ValueWriter
    typealias KeySerializer = ValueWriter

    private let output: ValueOutput
    private let fields: ObjectFields
    let structurePath: StructurePath

    init(output: ValueOutput, structurePath: StructurePath, capacity: Int?) {
        self.output = output
        self.fields = ObjectFields(capacity: capacity)
        self.structurePath = structurePath
    }

    mutating func valueSerializer(forKey key: UTF8Span) throws(SerializationError) -> ValueWriter {
        let key = String(copying: key)
        let fields = self.fields
        let structurePath = self.structurePath
        return ValueWriter(
            output: ValueOutput { value in fields.append(key: key, value: value) },
            structurePath: structurePath.appending(key))
    }

    mutating func keySerializer() throws(SerializationError) -> ValueWriter {
        fields.pendingKey = nil
        fields.hasInvalidKey = false
        let fields = self.fields
        let structurePath = self.structurePath
        return ValueWriter(
            output: ValueOutput { value in
                switch value {
                case .string(let key): fields.pendingKey = key
                case .integer(let key): fields.pendingKey = String(key)
                default: fields.hasInvalidKey = true
                }
            }, structurePath: structurePath)
    }

    mutating func valueSerializer() throws(SerializationError) -> ValueWriter {
        guard !fields.hasInvalidKey, let key = fields.pendingKey else {
            throw .invalidValue(
                "JSON object key", at: structurePath, message: "A JSON object key must be a string or integer.")
        }
        fields.pendingKey = nil
        let fields = self.fields
        let structurePath = self.structurePath
        return ValueWriter(
            output: ValueOutput { value in fields.append(key: key, value: value) },
            structurePath: structurePath.appending(key))
    }

    consuming func finish() throws(SerializationError) {
        output.write(.object(keys: fields.keys, values: fields.values))
    }
}

/// An array serializer that appends each completed element.
struct ArrayWriter: CommonArraySerializer {
    typealias ElementSerializer = ValueWriter

    private let output: ValueOutput
    private let elements: ArrayElements
    let structurePath: StructurePath

    init(output: ValueOutput, structurePath: StructurePath, capacity: Int?) {
        self.output = output
        self.elements = ArrayElements(capacity: capacity)
        self.structurePath = structurePath
    }

    mutating func elementSerializer() throws(SerializationError) -> ValueWriter {
        let index = elements.values.count
        let elements = self.elements
        let structurePath = self.structurePath
        return ValueWriter(
            output: ValueOutput { value in elements.values.append(value) },
            structurePath: structurePath.appending(index: index))
    }

    consuming func finish() throws(SerializationError) {
        output.write(.array(elements.values))
    }
}

/// An array-backed byte string.
struct BytesWriter: CommonBytesSerializer {
    private let output: ValueOutput
    private var bytes: [JSONValue] = []

    init(output: ValueOutput) {
        self.output = output
    }

    mutating func serialize(_ byte: UInt8) throws(SerializationError) {
        bytes.append(.integer(Int(byte)))
    }

    mutating func serialize(_ span: RawSpan) throws(SerializationError) {
        span.withUnsafeBytes { rawBytes in
            unsafe bytes.append(contentsOf: rawBytes.map { .integer(Int($0)) })
        }
    }

    consuming func finish() throws(SerializationError) {
        output.write(.array(bytes))
    }
}

/// Array storage shared with element callbacks.
final class ArrayElements {
    var values: [JSONValue] = []

    init(capacity: Int?) {
        values.reserveCapacity(capacity ?? 0)
    }
}
#endif
