#if Serialization
internal import JSONPath
internal import NewCodable

/// A `CommonDecoder` over one `JSONValue`.
struct ValueReader: CommonDecoder {
    typealias StructDecoder = ObjectReader
    typealias DictionaryDecoder = ObjectReader
    typealias ArrayDecoder = ArrayReader
    typealias FieldDecoder = KeyReader

    var value: JSONValue
    var codingPath: CodingPath

    func mismatch(_ expected: String) -> CodingError.Decoding {
        let found: String
        switch value {
        case .null: found = "null"
        case .bool: found = "a boolean"
        case .integer, .number: found = "a number"
        case .string: found = "a string"
        case .array: found = "an array"
        case .object: found = "an object"
        }
        return CodingError.typeMismatch(
            expectedTypeDescription: expected, actualValueDescription: found, at: codingPath)
    }

    // MARK: Collections

    mutating func decodeStruct<T: ~Copyable>(
        _ closure: (inout ObjectReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        guard case .object(let members) = value else { throw mismatch("an object") }
        var reader = ObjectReader(members: members, codingPath: codingPath)
        return try closure(&reader)
    }

    mutating func decodeDictionary<T: ~Copyable>(
        _ closure: (inout ObjectReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        try decodeStruct(closure)
    }

    mutating func decodeArray<T: ~Copyable>(
        _ closure: (inout ArrayReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        guard case .array(let elements) = value else { throw mismatch("an array") }
        var reader = ArrayReader(elements: elements, codingPath: codingPath)
        return try closure(&reader)
    }

    mutating func decodeEnumCase<T: ~Copyable>(
        _ caseDecoder: (inout KeyReader) throws(CodingError.Decoding) -> Void,
        associatedValues valueDecoder: (inout ObjectReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T {
        switch value {
        case .string(let name):
            var field = KeyReader(key: name)
            try caseDecoder(&field)
            var values = ObjectReader(members: [:], codingPath: codingPath.appending(name))
            return try valueDecoder(&values)
        case .object(let members) where members.count == 1:
            let name = members.keys[0]
            var field = KeyReader(key: name)
            try caseDecoder(&field)
            switch members.values[0] {
            case .object(let associated):
                var values = ObjectReader(members: associated, codingPath: codingPath.appending(name))
                return try valueDecoder(&values)
            case .null:
                var values = ObjectReader(members: [:], codingPath: codingPath.appending(name))
                return try valueDecoder(&values)
            default:
                throw ValueReader(value: members.values[0], codingPath: codingPath.appending(name))
                    .mismatch("an object of associated values")
            }
        default:
            throw mismatch("an enum case: its name, or an object from its name to its associated values")
        }
    }

    // MARK: Scalars

    private func integer<I: FixedWidthInteger>(_ type: I.Type) throws(CodingError.Decoding) -> I {
        let exact: I?
        switch value {
        case .integer(let integer): exact = I(exactly: integer)
        case .number(let number): exact = number.isFinite && number.rounded() == number ? I(exactly: number) : nil
        default: throw mismatch("\(I.self)")
        }
        guard let exact else {
            throw CodingError.dataCorrupted(at: codingPath, debugDescription: "\(value) does not fit in \(I.self).")
        }
        return exact
    }

    func decode(_: Bool.Type) throws(CodingError.Decoding) -> Bool {
        guard case .bool(let bool) = value else { throw mismatch("Bool") }
        return bool
    }

    func decode(_ hint: Int.Type) throws(CodingError.Decoding) -> Int { try integer(hint) }
    func decode(_ hint: Int8.Type) throws(CodingError.Decoding) -> Int8 { try integer(hint) }
    func decode(_ hint: Int16.Type) throws(CodingError.Decoding) -> Int16 { try integer(hint) }
    func decode(_ hint: Int32.Type) throws(CodingError.Decoding) -> Int32 { try integer(hint) }
    func decode(_ hint: Int64.Type) throws(CodingError.Decoding) -> Int64 { try integer(hint) }
    func decode(_ hint: Int128.Type) throws(CodingError.Decoding) -> Int128 { try integer(hint) }
    func decode(_ hint: UInt.Type) throws(CodingError.Decoding) -> UInt { try integer(hint) }
    func decode(_ hint: UInt8.Type) throws(CodingError.Decoding) -> UInt8 { try integer(hint) }
    func decode(_ hint: UInt16.Type) throws(CodingError.Decoding) -> UInt16 { try integer(hint) }
    func decode(_ hint: UInt32.Type) throws(CodingError.Decoding) -> UInt32 { try integer(hint) }
    func decode(_ hint: UInt64.Type) throws(CodingError.Decoding) -> UInt64 { try integer(hint) }
    func decode(_ hint: UInt128.Type) throws(CodingError.Decoding) -> UInt128 { try integer(hint) }

    func decode(_ hint: Float.Type) throws(CodingError.Decoding) -> Float { Float(try decode(Double.self)) }

    func decode(_ hint: Double.Type) throws(CodingError.Decoding) -> Double {
        guard let number = value.doubleValue else { throw mismatch("Double") }
        return number
    }

    func decode(_: String.Type) throws(CodingError.Decoding) -> String {
        guard case .string(let string) = value else { throw mismatch("String") }
        return string
    }

    func decodeString<V: DecodingStringVisitor & ~Copyable>(
        _ visitor: borrowing V
    ) throws(CodingError.Decoding) -> V.DecodedValue {
        try visitor.visitString(try decode(String.self))
    }

    func decodeNil() throws(CodingError.Decoding) -> Bool { value.isNull }

    mutating func decodeOptional(
        _ closure: (inout ValueReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        guard !value.isNull else { return }
        try closure(&self)
    }

    var supportsDecodeAny: Bool { true }

    mutating func decodeAny<V: CommonDecodingVisitor>(_ visitor: V) throws(CodingError.Decoding) -> V.DecodedValue {
        switch value {
        case .null: return try visitor.visitNone()
        case .bool(let bool): return try visitor.visit(bool)
        case .integer(let integer): return try visitor.visit(integer)
        case .number(let number): return try visitor.visit(number)
        case .string(let string): return try visitor.visitString(string)
        case .array:
            return try decodeArray { reader throws(CodingError.Decoding) in try visitor.visit(decoder: &reader) }
        case .object:
            return try decodeStruct { reader throws(CodingError.Decoding) in try visitor.visit(decoder: &reader) }
        }
    }

    /// A `Decodable` type that is not `CommonDecodable`, through ``JSONValueDecoder``.
    @_disfavoredOverload
    func decode<D: Decodable>(_: D.Type) throws(CodingError.Decoding) -> D {
        do {
            return try JSONValueDecoder().decode(D.self, from: value)
        } catch {
            throw CodingError.dataCorrupted(at: codingPath, debugDescription: "\(error)")
        }
    }
}

/// The name of a member or of an enum case.
struct KeyReader: CommonFieldDecoder {
    let key: String

    func decode<T: DecodingField>(_: T.Type) throws(CodingError.Decoding) -> T {
        try T.field(for: key)
    }

    func matches(_ field: some DecodingField) -> Bool {
        field.matches(key.utf8Span)
    }

    func matches(_ key: StaticString) -> Bool {
        key.description == self.key
    }
}

/// The members of an object, read in document order.
struct ObjectReader: CommonStructDecoder, CommonDictionaryDecoder {
    typealias FieldDecoder = KeyReader
    typealias ValueDecoder = ValueReader
    typealias KeyDecoder = ValueReader

    private let members: OrderedDictionary<String, JSONValue>
    let codingPath: CodingPath
    private var index = 0

    init(members: OrderedDictionary<String, JSONValue>, codingPath: CodingPath) {
        self.members = members
        self.codingPath = codingPath
    }

    var sizeHint: Int? { members.count }

    private func value(_ index: Int) -> ValueReader {
        ValueReader(value: members.values[index], codingPath: codingPath.appending(members.keys[index]))
    }

    mutating func decodeExpectedOrderField(
        required: Bool, matchingClosure: (UTF8Span) -> Bool,
        andValue valueDecoderClosure: (inout ValueReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) -> Bool {
        guard index < members.count else { return !required }
        let key = members.keys[index]
        guard matchingClosure(key.utf8Span) else { return !required }
        var reader = value(index)
        try valueDecoderClosure(&reader)
        index += 1
        return true
    }

    mutating func decodeEachField(
        _ fieldDecoderClosure: (inout KeyReader) throws(CodingError.Decoding) -> Void,
        andValue valueDecoderClosure: (inout ValueReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        while index < members.count {
            var field = KeyReader(key: members.keys[index])
            try fieldDecoderClosure(&field)
            var reader = value(index)
            try valueDecoderClosure(&reader)
            index += 1
        }
    }

    mutating func decodeEachKeyAndValue(
        _ closure: (String, inout ValueReader) throws(CodingError.Decoding) -> Bool
    ) throws(CodingError.Decoding) {
        while index < members.count {
            var reader = value(index)
            let stop = try closure(members.keys[index], &reader)
            index += 1
            if stop { return }
        }
    }

    mutating func decodeEachKey(
        _ keyDecodingClosure: (inout ValueReader) throws(CodingError.Decoding) -> Void,
        andValue valueDecoderClosure: (inout ValueReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        while try decodeKey(keyDecodingClosure, andValue: valueDecoderClosure) {}
    }

    mutating func decodeKey(
        _ keyDecodingClosure: (inout ValueReader) throws(CodingError.Decoding) -> Void,
        andValue valueDecoderClosure: (inout ValueReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) -> Bool {
        guard index < members.count else { return false }
        let key = members.keys[index]
        var keyReader = ValueReader(value: .string(key), codingPath: codingPath.appending(key))
        try keyDecodingClosure(&keyReader)
        var reader = value(index)
        try valueDecoderClosure(&reader)
        index += 1
        return true
    }
}

/// The elements of an array, read in order.
struct ArrayReader: CommonArrayDecoder {
    typealias ElementDecoder = ValueReader

    private let elements: [JSONValue]
    let codingPath: CodingPath
    private var index = 0

    init(elements: [JSONValue], codingPath: CodingPath) {
        self.elements = elements
        self.codingPath = codingPath
    }

    var sizeHint: Int? { elements.count }

    mutating func decodeNext<T: ~Copyable>(
        _ closure: (inout ValueReader) throws(CodingError.Decoding) -> T
    ) throws(CodingError.Decoding) -> T? {
        guard index < elements.count else { return nil }
        var reader = ValueReader(value: elements[index], codingPath: codingPath.appending(index: index))
        index += 1
        return try closure(&reader)
    }

    mutating func decodeEachElement(
        _ closure: (inout ValueReader) throws(CodingError.Decoding) -> Void
    ) throws(CodingError.Decoding) {
        while try decodeNext(closure) != nil {}
    }
}
#endif
