#if Serialization
internal import JSONPath
internal import Serialization

/// A consuming deserializer over one `JSONValue`.
struct ValueReader: CommonDeserializer, ~Copyable, ~Escapable {
    typealias StructDeserializer = ObjectReader
    typealias DictionaryDeserializer = ObjectReader
    typealias ArrayDeserializer = ArrayReader
    typealias FieldDeserializer = KeyReader

    let value: JSONValue
    let structurePath: StructurePath

    @_lifetime(immortal)
    init(value: JSONValue, structurePath: StructurePath = StructurePath([])) {
        self.value = value
        self.structurePath = structurePath
    }

    private func mismatch(_ expected: String) -> DeserializationError {
        let found: String
        switch value {
        case .null: found = "null"
        case .bool: found = "a boolean"
        case .integer, .number: found = "a number"
        case .string: found = "a string"
        case .array: found = "an array"
        case .object: found = "an object"
        }
        return .typeMismatch(expected: expected, found: found, at: structurePath)
    }

    @_lifetime(immortal)
    consuming func beginStruct() throws(DeserializationError) -> ObjectReader {
        guard case .object(let members) = value else { throw mismatch("an object") }
        return ObjectReader(members: members, structurePath: structurePath)
    }

    @_lifetime(immortal)
    consuming func beginDictionary() throws(DeserializationError) -> ObjectReader {
        try beginStruct()
    }

    @_lifetime(immortal)
    consuming func beginEnumCase() throws(DeserializationError) -> ObjectReader {
        switch value {
        case .string(let name):
            return ObjectReader(
                members: [name: .object([:])],
                structurePath: structurePath
            )
        case .object(let members):
            return ObjectReader(members: members, structurePath: structurePath)
        default:
            throw mismatch("an enum case object or string")
        }
    }

    @_lifetime(immortal)
    consuming func beginArray() throws(DeserializationError) -> ArrayReader {
        guard case .array(let elements) = value else { throw mismatch("an array") }
        return ArrayReader(elements: elements, structurePath: structurePath)
    }

    private func integer<I: FixedWidthInteger>(_ type: I.Type) throws(DeserializationError) -> I {
        let exact: I?
        switch value {
        case .integer(let integer): exact = I(exactly: integer)
        case .number(let number): exact = number.isFinite && number.rounded() == number ? I(exactly: number) : nil
        default: throw mismatch("\(I.self)")
        }
        guard let exact else {
            throw .dataCorrupted(at: structurePath, message: "The number does not fit in \(I.self).")
        }
        return exact
    }

    consuming func deserialize(_: Bool.Type) throws(DeserializationError) -> Bool {
        guard case .bool(let bool) = value else { throw mismatch("Bool") }
        return bool
    }

    consuming func deserialize(_ type: Int.Type) throws(DeserializationError) -> Int { try integer(type) }
    consuming func deserialize(_ type: Int8.Type) throws(DeserializationError) -> Int8 { try integer(type) }
    consuming func deserialize(_ type: Int16.Type) throws(DeserializationError) -> Int16 { try integer(type) }
    consuming func deserialize(_ type: Int32.Type) throws(DeserializationError) -> Int32 { try integer(type) }
    consuming func deserialize(_ type: Int64.Type) throws(DeserializationError) -> Int64 { try integer(type) }
    consuming func deserialize(_ type: Int128.Type) throws(DeserializationError) -> Int128 { try integer(type) }
    consuming func deserialize(_ type: UInt.Type) throws(DeserializationError) -> UInt { try integer(type) }
    consuming func deserialize(_ type: UInt8.Type) throws(DeserializationError) -> UInt8 { try integer(type) }
    consuming func deserialize(_ type: UInt16.Type) throws(DeserializationError) -> UInt16 { try integer(type) }
    consuming func deserialize(_ type: UInt32.Type) throws(DeserializationError) -> UInt32 { try integer(type) }
    consuming func deserialize(_ type: UInt64.Type) throws(DeserializationError) -> UInt64 { try integer(type) }
    consuming func deserialize(_ type: UInt128.Type) throws(DeserializationError) -> UInt128 { try integer(type) }

    consuming func deserialize(_ type: Float.Type) throws(DeserializationError) -> Float {
        Float(try deserialize(Double.self))
    }

    consuming func deserialize(_ type: Float16.Type) throws(DeserializationError) -> Float16 {
        Float16(try deserialize(Double.self))
    }

    consuming func deserialize(_ type: Double.Type) throws(DeserializationError) -> Double {
        guard let number = value.doubleValue else { throw mismatch("Double") }
        return number
    }

    consuming func deserialize(_: String.Type) throws(DeserializationError) -> String {
        guard case .string(let string) = value else { throw mismatch("String") }
        return string
    }

    @_lifetime(copy self)
    consuming func deserializeString<V: DeserializationStringVisitor & ~Copyable>(
        _ visitor: borrowing V
    ) throws(DeserializationError) -> V.DeserializedValue {
        try visitor.visitString(deserialize(String.self))
    }

    mutating func deserializeNil() throws(DeserializationError) -> Bool {
        value.isNull
    }

    consuming func skip() throws(DeserializationError) {}

    var supportsDeserializeAny: Bool { true }

    @_lifetime(copy self)
    consuming func deserializeAny<V: CommonDeserializationVisitor>(
        _ visitor: V
    ) throws(DeserializationError) -> V.DeserializedValue {
        switch value {
        case .null: return try visitor.visitNone()
        case .bool(let bool): return try visitor.visit(bool)
        case .integer(let integer): return try visitor.visit(integer)
        case .number(let number): return try visitor.visit(number)
        case .string(let string): return try visitor.visitString(string)
        case .array:
            var reader = try beginArray()
            let result = try visitor.visit(deserializer: &reader)
            try reader.finish()
            return result
        case .object:
            var reader = try beginDictionary()
            let result = try visitor.visit(deserializer: &reader)
            try reader.finish()
            return result
        }
    }
}

/// The name of an object member or enum case.
struct KeyReader: CommonFieldDeserializer, ~Escapable {
    let key: String

    @_lifetime(immortal)
    init(key: String) {
        self.key = key
    }

    func deserialize<T: DeserializationField>(_: T.Type) throws(DeserializationError) -> T {
        try T.field(for: key)
    }

    func matches(_ field: some DeserializationField) -> Bool {
        field.matches(key.utf8Span)
    }
}

/// Object members in document order.
struct ObjectReader: CommonStructDeserializer, CommonDictionaryDeserializer, ~Copyable, ~Escapable {
    typealias FieldDeserializer = KeyReader
    typealias ValueDeserializer = ValueReader
    typealias KeyDeserializer = ValueReader

    private let members: OrderedDictionary<String, JSONValue>
    let structurePath: StructurePath
    private var index = 0
    private var hasPendingValue = false

    @_lifetime(immortal)
    init(members: OrderedDictionary<String, JSONValue>, structurePath: StructurePath) {
        self.members = members
        self.structurePath = structurePath
    }

    var capacityHint: Int? { members.count }

    @_lifetime(immortal)
    mutating func nextField() throws(DeserializationError) -> KeyReader? {
        guard index < members.count else { return nil }
        hasPendingValue = true
        return KeyReader(key: members.keys[index])
    }

    mutating func nextKey() throws(DeserializationError) -> String? {
        guard index < members.count else { return nil }
        hasPendingValue = true
        return members.keys[index]
    }

    @_lifetime(immortal)
    mutating func nextKeyDeserializer() throws(DeserializationError) -> ValueReader? {
        guard let key = try nextKey() else { return nil }
        return ValueReader(value: .string(key), structurePath: structurePath.appending(key))
    }

    @_lifetime(immortal)
    mutating func nextValue() throws(DeserializationError) -> ValueReader {
        guard hasPendingValue else {
            throw .dataCorrupted(at: structurePath, message: "A value was requested without first reading its key.")
        }
        hasPendingValue = false
        let key = members.keys[index]
        let value = members.values[index]
        index += 1
        return ValueReader(value: value, structurePath: structurePath.appending(key))
    }

    @_lifetime(immortal)
    mutating func expectField(
        required: Bool, matchingClosure: (UTF8Span) -> Bool
    ) throws(DeserializationError) -> ValueReader? {
        guard index < members.count, matchingClosure(members.keys[index].utf8Span) else {
            if required {
                throw .dataCorrupted(at: structurePath, message: "A required field is missing.")
            }
            return nil
        }
        hasPendingValue = true
        return try nextValue()
    }

    consuming func finish() throws(DeserializationError) {}
}

/// Array elements in document order.
struct ArrayReader: CommonArrayDeserializer, ~Copyable, ~Escapable {
    typealias ElementDeserializer = ValueReader

    private let elements: [JSONValue]
    let structurePath: StructurePath
    private var index = 0

    @_lifetime(immortal)
    init(elements: [JSONValue], structurePath: StructurePath) {
        self.elements = elements
        self.structurePath = structurePath
    }

    var capacityHint: Int? { elements.count }

    @_lifetime(immortal)
    mutating func nextElement() throws(DeserializationError) -> ValueReader? {
        guard index < elements.count else { return nil }
        defer { index += 1 }
        return ValueReader(value: elements[index], structurePath: structurePath.appending(index: index))
    }

    consuming func finish() throws(DeserializationError) {}
}
#endif
