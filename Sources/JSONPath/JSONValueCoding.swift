// Codable bridging between Swift types and `JSONValue`, preserving object member order
// (unlike `JSONDecoder`, whose keyed containers expose keys in no particular order).

/// Decodes `Decodable` values from a ``JSONValue`` tree, exposing object keys in document order.
///
/// ```swift
/// struct Pet: Decodable { let name: String }
/// let pets = try JSONValueDecoder().decode(Pet.self, from: JSONPath("$.pets[*]").values(in: document))
/// ```
///
/// `Sendable`, so one decoder can be shared across tasks. Not `Hashable`: `userInfo` holds `any Sendable` values.
public struct JSONValueDecoder: Sendable {
    public var userInfo: [CodingUserInfoKey: any Sendable]

    public init(userInfo: [CodingUserInfoKey: any Sendable] = [:]) {
        self.userInfo = userInfo
    }

    @inlinable public func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        if type == JSONValue.self { return value as! T }
        return try T(from: decoder(for: value))
    }

    /// Decodes each value of an array (e.g. the result of a JSONPath query). An error's coding path starts with the
    /// index of the value at fault.
    @inlinable public func decode<T: Decodable>(_ type: T.Type, from values: [JSONValue]) throws -> [T] {
        try values.enumerated().map { index, value in
            if type == JSONValue.self { return value as! T }
            return try T(from: decoder(for: value, at: index))
        }
    }

    @usableFromInline func decoder(for value: JSONValue) -> any Decoder {
        ValueDecoder(value: value, path: .root, userInfo: userInfo)
    }

    @usableFromInline func decoder(for value: JSONValue, at index: Int) -> any Decoder {
        ValueDecoder(value: value, path: LazyCodingPath(parent: nil, last: .index(index)), userInfo: userInfo)
    }
}

/// Encodes `Encodable` values into a ``JSONValue`` tree, keeping the order in which keys are encoded.
///
/// `Sendable`, so one encoder can be shared across tasks. Not `Hashable`: `userInfo` holds `any Sendable` values.
public struct JSONValueEncoder: Sendable {
    /// How a `nil` optional property is written.
    public enum NilEncoding: Hashable, Sendable {
        /// Leave the member out, as synthesized `Encodable` conformances ask: the default.
        case omit
        /// Write the member with a `null` value, as swift-serialization's macros do.
        case null
    }

    public var userInfo: [CodingUserInfoKey: any Sendable]
    /// How a `nil` optional property is written: left out (``NilEncoding/omit``, the default) or as `null`.
    public var nilEncoding: NilEncoding = .omit

    public init(userInfo: [CodingUserInfoKey: any Sendable] = [:]) {
        self.userInfo = userInfo
    }

    public func encode<T: Encodable>(_ value: T) throws -> JSONValue {
        let encoder = ValueEncoder(userInfo: userInfo, writesNil: nilEncoding == .null)
        try encoder.encode(value)
        return encoder.arena.value(at: EncodingArena.root)
    }
}

// MARK: - Coding paths

/// The coding path of one decoder or encoder: its container's path, which its siblings share, and its own key or
/// index. The array of keys is built only when something reads it, usually an error, so decoding or encoding without
/// error costs one small object per container.
struct LazyCodingPath {
    enum Last {
        case none
        case key(any CodingKey)
        case index(Int)
    }

    /// The path of a container, as a link to the path of the container it is in.
    final class Container {
        let path: LazyCodingPath

        init(_ path: LazyCodingPath) { self.path = path }
    }

    static var root: LazyCodingPath { LazyCodingPath(parent: nil, last: .none) }

    let parent: Container?
    let last: Last

    var resolved: [any CodingKey] {
        var keys: [any CodingKey] = []
        var path = self
        while true {
            switch path.last {
            case .none: break
            case .key(let key): keys.append(key)
            case .index(let index): keys.append(JSONCodingKey(intValue: index))
            }
            guard let parent = path.parent else { return keys.reversed() }
            path = parent.path
        }
    }
}

// MARK: - Decoding

struct ValueDecoder: Decoder {
    let value: JSONValue
    let path: LazyCodingPath
    let userInfo: [CodingUserInfoKey: Any]

    var codingPath: [any CodingKey] { path.resolved }

    init(value: JSONValue, path: LazyCodingPath, userInfo: [CodingUserInfoKey: any Sendable]) {
        self.value = value
        self.path = path
        self.userInfo = userInfo
    }

    init(value: JSONValue, path: LazyCodingPath, anyUserInfo: [CodingUserInfoKey: Any]) {
        self.value = value
        self.path = path
        self.userInfo = anyUserInfo
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if type == JSONValue.self { return value as! T }
        return try T(from: self)
    }

    func mismatch(_ expected: String) -> DecodingError {
        DecodingError.typeMismatch(
            Any.self,
            .init(codingPath: codingPath, debugDescription: "Expected \(expected) but found \(value.typeName)."))
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard case .object(let object) = value else { throw mismatch("an object") }
        return KeyedDecodingContainer(KeyedContainer<Key>(object: object, decoder: self, container: .init(path)))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard case .array(let array) = value else { throw mismatch("an array") }
        return UnkeyedContainer(array: array, decoder: self, container: .init(path))
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        SingleValueContainer(decoder: self)
    }

    /// The decoder of a member or element of this decoder's container, `container`.
    func child(_ value: JSONValue, in container: LazyCodingPath.Container, at last: LazyCodingPath.Last) -> ValueDecoder
    {
        ValueDecoder(value: value, path: LazyCodingPath(parent: container, last: last), anyUserInfo: userInfo)
    }

    // Scalar conversions shared by the containers.

    func decodeBool() throws -> Bool {
        guard case .bool(let b) = value else { throw mismatch("a boolean") }
        return b
    }

    func decodeString() throws -> String {
        guard case .string(let s) = value else { throw mismatch("a string") }
        return s
    }

    func decodeDouble() throws -> Double {
        guard let d = value.doubleValue else { throw mismatch("a number") }
        return d
    }

    /// A `Float`, or an error for a number it would turn into infinity.
    func decodeFloat() throws -> Float {
        let double = try decodeDouble()
        let float = Float(double)
        guard float.isFinite || !double.isFinite else { throw overflow(Float.self) }
        return float
    }

    func decodeInteger<I: FixedWidthInteger>(_ type: I.Type) throws -> I {
        switch value {
        case .integer(let i):
            guard let result = I(exactly: i) else { throw overflow(type) }
            return result
        case .unsignedInteger(let i):
            guard let result = I(exactly: i) else { throw overflow(type) }
            return result
        case .number(let d):
            guard d.isFinite, d.rounded() == d, let result = I(exactly: d) else { throw overflow(type) }
            return result
        default:
            throw mismatch("an integer")
        }
    }

    func overflow<I>(_ type: I.Type) -> DecodingError {
        DecodingError.dataCorrupted(
            .init(codingPath: codingPath, debugDescription: "\(value) does not fit in \(type)."))
    }
}

private struct KeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let object: OrderedDictionary<String, JSONValue>
    let decoder: ValueDecoder
    let container: LazyCodingPath.Container
    var codingPath: [any CodingKey] { container.path.resolved }

    var allKeys: [Key] { object.keys.compactMap { Key(stringValue: $0) } }

    func contains(_ key: Key) -> Bool { object[key.stringValue] != nil }

    func child(_ key: Key) throws -> ValueDecoder {
        guard let value = object[key.stringValue] else {
            throw DecodingError.keyNotFound(
                key,
                .init(codingPath: codingPath, debugDescription: "No value associated with key '\(key.stringValue)'."))
        }
        return decoder.child(value, in: container, at: .key(key))
    }

    func decodeNil(forKey key: Key) throws -> Bool { try child(key).value.isNull }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try child(key).decodeBool() }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { try child(key).decodeString() }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try child(key).decodeDouble() }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { try child(key).decodeFloat() }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try child(key).decodeInteger(type) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try child(key).decodeInteger(type) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try child(key).decodeInteger(type) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try child(key).decodeInteger(type) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try child(key).decodeInteger(type) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try child(key).decodeInteger(type) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try child(key).decodeInteger(type) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try child(key).decodeInteger(type) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try child(key).decodeInteger(type) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try child(key).decodeInteger(type) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try child(key).decode(type) }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let value = object[key.stringValue], !value.isNull else { return nil }
        return try decoder.child(value, in: container, at: .key(key)).decode(type)
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try child(key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try child(key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder {
        decoder.child(object["super"] ?? .null, in: container, at: .key(JSONCodingKey("super")))
    }

    func superDecoder(forKey key: Key) throws -> any Decoder {
        decoder.child(object[key.stringValue] ?? .null, in: container, at: .key(key))
    }
}

private struct UnkeyedContainer: UnkeyedDecodingContainer {
    let array: [JSONValue]
    let decoder: ValueDecoder
    let container: LazyCodingPath.Container
    var codingPath: [any CodingKey] { container.path.resolved }
    var currentIndex = 0

    init(array: [JSONValue], decoder: ValueDecoder, container: LazyCodingPath.Container) {
        self.array = array
        self.decoder = decoder
        self.container = container
    }

    var count: Int? { array.count }
    var isAtEnd: Bool { currentIndex >= array.count }

    mutating func next() throws -> ValueDecoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                Any.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container is at end."))
        }
        defer { currentIndex += 1 }
        return decoder.child(array[currentIndex], in: container, at: .index(currentIndex))
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd else { return false }
        if array[currentIndex].isNull {
            currentIndex += 1
            return true
        }
        return false
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try next().decodeBool() }
    mutating func decode(_ type: String.Type) throws -> String { try next().decodeString() }
    mutating func decode(_ type: Double.Type) throws -> Double { try next().decodeDouble() }
    mutating func decode(_ type: Float.Type) throws -> Float { try next().decodeFloat() }
    mutating func decode(_ type: Int.Type) throws -> Int { try next().decodeInteger(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try next().decodeInteger(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try next().decodeInteger(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try next().decodeInteger(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try next().decodeInteger(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try next().decodeInteger(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try next().decodeInteger(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try next().decodeInteger(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try next().decodeInteger(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try next().decodeInteger(type) }
    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next().decode(type) }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type
    ) throws
        -> KeyedDecodingContainer<NestedKey>
    {
        try next().container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try next().unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder { try next() }
}

private struct SingleValueContainer: SingleValueDecodingContainer {
    let decoder: ValueDecoder
    var codingPath: [any CodingKey] { decoder.codingPath }

    func decodeNil() -> Bool { decoder.value.isNull }
    func decode(_ type: Bool.Type) throws -> Bool { try decoder.decodeBool() }
    func decode(_ type: String.Type) throws -> String { try decoder.decodeString() }
    func decode(_ type: Double.Type) throws -> Double { try decoder.decodeDouble() }
    func decode(_ type: Float.Type) throws -> Float { try decoder.decodeFloat() }
    func decode(_ type: Int.Type) throws -> Int { try decoder.decodeInteger(type) }
    func decode(_ type: Int8.Type) throws -> Int8 { try decoder.decodeInteger(type) }
    func decode(_ type: Int16.Type) throws -> Int16 { try decoder.decodeInteger(type) }
    func decode(_ type: Int32.Type) throws -> Int32 { try decoder.decodeInteger(type) }
    func decode(_ type: Int64.Type) throws -> Int64 { try decoder.decodeInteger(type) }
    func decode(_ type: UInt.Type) throws -> UInt { try decoder.decodeInteger(type) }
    func decode(_ type: UInt8.Type) throws -> UInt8 { try decoder.decodeInteger(type) }
    func decode(_ type: UInt16.Type) throws -> UInt16 { try decoder.decodeInteger(type) }
    func decode(_ type: UInt32.Type) throws -> UInt32 { try decoder.decodeInteger(type) }
    func decode(_ type: UInt64.Type) throws -> UInt64 { try decoder.decodeInteger(type) }
    func decode<T: Decodable>(_ type: T.Type) throws -> T { try decoder.decode(type) }
}

// MARK: - Encoding

/// The tree one `encode` call builds, shared by all its encoders and containers. Codable's containers outlive the
/// calls that create them and write into their parent afterwards, so each refers to its value's slot by index: one
/// object for the whole tree instead of one per value. A member or element that encodes as a single value is stored
/// in place; only a nested container takes a slot.
private final class EncodingArena {
    enum Member {
        case value(JSONValue)
        case slot(Int)
    }

    enum Slot {
        case empty
        case value(JSONValue)
        case object(OrderedDictionary<String, Member>)
        case array([Member])
    }

    static let root = 0
    static let initialCapacity = 8
    private var slots: [Slot] = [.empty]
    /// Whether a `nil` optional member is written as `null` rather than left out.
    let writesNil: Bool

    init(writesNil: Bool) {
        self.writesNil = writesNil
    }

    func makeSlot() -> Int {
        slots.append(.empty)
        return slots.count - 1
    }

    func set(_ value: JSONValue, at slot: Int) { slots[slot] = .value(value) }

    /// Makes `slot` an object unless it is one: a type may ask for its keyed container more than once.
    func makeObject(at slot: Int) {
        if case .object = slots[slot] { return }
        // Most objects have a few members: room for them up front spares growing the storage one member at a time.
        var members = OrderedDictionary<String, Member>()
        members.reserveCapacity(Self.initialCapacity)
        slots[slot] = .object(members)
    }

    /// Makes `slot` an array unless it is one.
    func makeArray(at slot: Int) {
        if case .array = slots[slot] { return }
        var elements: [Member] = []
        elements.reserveCapacity(Self.initialCapacity)
        slots[slot] = .array(elements)
    }

    /// Sets a member of the object in `slot`; a repeated key keeps its first place and takes the last value.
    func setMember(_ member: Member, forKey key: String, in slot: Int) {
        guard case .object(var members) = slots[slot] else { return }
        slots[slot] = .empty  // Leaves `members` uniquely referenced, so it grows in place.
        members[key] = member
        slots[slot] = .object(members)
    }

    func append(_ member: Member, to slot: Int) {
        guard case .array(var elements) = slots[slot] else { return }
        slots[slot] = .empty
        elements.append(member)
        slots[slot] = .array(elements)
    }

    func count(of slot: Int) -> Int {
        if case .array(let elements) = slots[slot] { return elements.count }
        return 0
    }

    /// What a finished child slot contributes to its parent: its value in place when it holds a single value.
    func member(for slot: Int) -> Member {
        if case .value(let value) = slots[slot] { return .value(value) }
        return .slot(slot)
    }

    func value(at slot: Int) -> JSONValue {
        switch slots[slot] {
        case .empty: .object([:])
        case .value(let value): value
        case .object(let members):
            .object(OrderedDictionary(uniqueKeys: members.keys, values: members.values.map(value)))
        case .array(let elements): .array(elements.map(value))
        }
    }

    private func value(_ member: Member) -> JSONValue {
        switch member {
        case .value(let value): value
        case .slot(let slot): value(at: slot)
        }
    }
}

private struct ValueEncoder: Encoder {
    let arena: EncodingArena
    let slot: Int
    let path: LazyCodingPath
    let userInfo: [CodingUserInfoKey: Any]

    var codingPath: [any CodingKey] { path.resolved }

    init(userInfo: [CodingUserInfoKey: any Sendable], writesNil: Bool) {
        arena = EncodingArena(writesNil: writesNil)
        slot = EncodingArena.root
        path = .root
        self.userInfo = userInfo
    }

    init(arena: EncodingArena, slot: Int, path: LazyCodingPath, userInfo: [CodingUserInfoKey: Any]) {
        self.arena = arena
        self.slot = slot
        self.path = path
        self.userInfo = userInfo
    }

    func encode<T: Encodable>(_ value: T) throws {
        if T.self == JSONValue.self {
            arena.set(value as! JSONValue, at: slot)
            return
        }
        try value.encode(to: self)
    }

    /// The encoder of a new slot, a member or element of this encoder's container, `container`.
    func child(in container: LazyCodingPath.Container, at last: LazyCodingPath.Last) -> ValueEncoder {
        ValueEncoder(
            arena: arena, slot: arena.makeSlot(), path: LazyCodingPath(parent: container, last: last),
            userInfo: userInfo)
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        arena.makeObject(at: slot)
        return KeyedEncodingContainer(KeyedEncoder<Key>(encoder: self, container: .init(path)))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        arena.makeArray(at: slot)
        return UnkeyedEncoder(encoder: self, container: .init(path))
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        SingleValueEncoder(encoder: self)
    }

    /// `codingPath` is only built when `value` is not a JSON number.
    static func number(_ value: Double, at codingPath: @autoclosure () -> [any CodingKey]) throws -> JSONValue {
        guard value.isFinite else {
            throw EncodingError.invalidValue(
                value, .init(codingPath: codingPath(), debugDescription: "\(value) is not valid JSON."))
        }
        return .number(value)
    }

    static func integer<I: FixedWidthInteger>(_ value: I) -> JSONValue {
        if let int = Int(exactly: value) { return .integer(int) }
        if let large = UInt64(exactly: value) { return .unsignedInteger(large) }
        return .number(Double(value))
    }
}

private struct KeyedEncoder<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let encoder: ValueEncoder
    let container: LazyCodingPath.Container
    var codingPath: [any CodingKey] { container.path.resolved }

    func set(_ value: JSONValue, _ key: Key) {
        encoder.arena.setMember(.value(value), forKey: key.stringValue, in: encoder.slot)
    }

    /// The encoder of a new member, already in place, for a container or encoder the caller keeps.
    func child(_ key: Key) -> ValueEncoder {
        let child = encoder.child(in: container, at: .key(key))
        encoder.arena.setMember(.slot(child.slot), forKey: key.stringValue, in: encoder.slot)
        return child
    }

    mutating func encodeNil(forKey key: Key) throws { set(.null, key) }

    // Synthesized conformances encode an optional property with `encodeIfPresent`, whose default implementations leave
    // a `nil` out. These write it as `null` when the encoder asks for it.
    mutating func encodeIfPresent(_ value: Bool?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: String?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Double?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Float?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Int?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Int8?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Int16?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Int32?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: Int64?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: UInt?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: UInt8?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: UInt16?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: UInt32?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent(_ value: UInt64?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }
    mutating func encodeIfPresent<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { absent(key) }
    }

    /// A `nil` optional property: `null`, or nothing.
    private func absent(_ key: Key) {
        if encoder.arena.writesNil { set(.null, key) }
    }

    mutating func encode(_ value: Bool, forKey key: Key) throws { set(.bool(value), key) }
    mutating func encode(_ value: String, forKey key: Key) throws { set(.string(value), key) }
    mutating func encode(_ value: Double, forKey key: Key) throws {
        set(try ValueEncoder.number(value, at: codingPath + [key]), key)
    }
    mutating func encode(_ value: Float, forKey key: Key) throws {
        set(try ValueEncoder.number(Double(value), at: codingPath + [key]), key)
    }
    mutating func encode(_ value: Int, forKey key: Key) throws { set(.integer(value), key) }
    mutating func encode(_ value: Int8, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: Int16, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: Int32, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: Int64, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: UInt, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: UInt8, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: UInt16, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: UInt32, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }
    mutating func encode(_ value: UInt64, forKey key: Key) throws { set(ValueEncoder.integer(value), key) }

    /// The member is added once its value is encoded, so a value that fails to encode leaves no member behind.
    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        let child = encoder.child(in: container, at: .key(key))
        try child.encode(value)
        encoder.arena.setMember(encoder.arena.member(for: child.slot), forKey: key.stringValue, in: encoder.slot)
    }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy keyType: NestedKey.Type, forKey key: Key
    )
        -> KeyedEncodingContainer<NestedKey>
    {
        child(key).container(keyedBy: keyType)
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        child(key).unkeyedContainer()
    }

    mutating func superEncoder() -> any Encoder {
        let child = encoder.child(in: container, at: .key(JSONCodingKey("super")))
        encoder.arena.setMember(.slot(child.slot), forKey: "super", in: encoder.slot)
        return child
    }

    mutating func superEncoder(forKey key: Key) -> any Encoder { child(key) }
}

private struct UnkeyedEncoder: UnkeyedEncodingContainer {
    let encoder: ValueEncoder
    let container: LazyCodingPath.Container
    var codingPath: [any CodingKey] { container.path.resolved }
    var count: Int { encoder.arena.count(of: encoder.slot) }

    func append(_ value: JSONValue) { encoder.arena.append(.value(value), to: encoder.slot) }

    /// The encoder of a new element, already in place, for a container or encoder the caller keeps.
    func child() -> ValueEncoder {
        let child = encoder.child(in: container, at: .index(count))
        encoder.arena.append(.slot(child.slot), to: encoder.slot)
        return child
    }

    mutating func encodeNil() throws { append(.null) }
    mutating func encode(_ value: Bool) throws { append(.bool(value)) }
    mutating func encode(_ value: String) throws { append(.string(value)) }
    mutating func encode(_ value: Double) throws {
        append(try ValueEncoder.number(value, at: codingPath + [JSONCodingKey(intValue: count)]))
    }
    mutating func encode(_ value: Float) throws {
        append(try ValueEncoder.number(Double(value), at: codingPath + [JSONCodingKey(intValue: count)]))
    }
    mutating func encode(_ value: Int) throws { append(.integer(value)) }
    mutating func encode(_ value: Int8) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: Int16) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: Int32) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: Int64) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt8) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt16) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt32) throws { append(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt64) throws { append(ValueEncoder.integer(value)) }

    /// The element is appended once its value is encoded, as a keyed member is.
    mutating func encode<T: Encodable>(_ value: T) throws {
        let child = encoder.child(in: container, at: .index(count))
        try child.encode(value)
        append(encoder.arena.member(for: child.slot))
    }

    private func append(_ member: EncodingArena.Member) { encoder.arena.append(member, to: encoder.slot) }

    mutating func nestedContainer<NestedKey: CodingKey>(
        keyedBy keyType: NestedKey.Type
    ) -> KeyedEncodingContainer<NestedKey> {
        child().container(keyedBy: keyType)
    }

    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        child().unkeyedContainer()
    }

    mutating func superEncoder() -> any Encoder { child() }
}

private struct SingleValueEncoder: SingleValueEncodingContainer {
    let encoder: ValueEncoder
    var codingPath: [any CodingKey] { encoder.codingPath }

    func set(_ value: JSONValue) { encoder.arena.set(value, at: encoder.slot) }

    mutating func encodeNil() throws { set(.null) }
    mutating func encode(_ value: Bool) throws { set(.bool(value)) }
    mutating func encode(_ value: String) throws { set(.string(value)) }
    mutating func encode(_ value: Double) throws { set(try ValueEncoder.number(value, at: codingPath)) }
    mutating func encode(_ value: Float) throws { set(try ValueEncoder.number(Double(value), at: codingPath)) }
    mutating func encode(_ value: Int) throws { set(.integer(value)) }
    mutating func encode(_ value: Int8) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: Int16) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: Int32) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: Int64) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt8) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt16) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt32) throws { set(ValueEncoder.integer(value)) }
    mutating func encode(_ value: UInt64) throws { set(ValueEncoder.integer(value)) }
    mutating func encode<T: Encodable>(_ value: T) throws { try encoder.encode(value) }
}
