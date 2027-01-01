/// A dictionary that remembers the order in which keys were inserted: the members of a ``JSONValue/object(_:)``.
///
/// Assigning to an existing key keeps its position; removing a key closes the gap. `JSONValue(parsing:)`
/// and ``JSONValueEncoder`` fill it in document order, and ``JSONValueDecoder`` reads it in that order.
///
/// Equality and hashing are **order-insensitive**, matching JSON object semantics. `String` keys are the same when their
/// Unicode code points are, as JSON's are: `"\u{e9}"` and `"e\u{301}"` are two keys, where `String` equality has one.
///
/// Next to another `OrderedDictionary`, such as swift-collections', write ``JSONValue/Object``.
public struct OrderedDictionary<Key: Hashable, Value> {
    // Everything a lookup, an insertion or an iteration runs is `@inlinable`, so a caller in another module gets code
    // specialized for its `Key` and `Value` instead of generic code that boxes them: this is what every `JSONValue`
    // object is made of. The stored properties are therefore `@usableFromInline` rather than private.

    /// The keys, in insertion order.
    @inlinable public var keys: [Key] { orderedKeys }
    /// The values, in the order of ``keys``.
    @inlinable public var values: [Value] { orderedValues }

    @usableFromInline var orderedKeys: [Key]
    @usableFromInline var orderedValues: [Value]
    /// The position of each key in ``keys`` and ``values``, once there are more than ``linearSearchLimit``; empty
    /// before that, when a linear search costs no more than hashing the key and saves an allocation per object.
    /// Iterating reads the two arrays and never hashes.
    @usableFromInline var positions: [ExactKey<Key>: Int]
    @inlinable static var linearSearchLimit: Int { 8 }

    @inlinable public init() {
        orderedKeys = []
        orderedValues = []
        positions = [:]
    }

    /// Creates an ordered dictionary from a sequence of pairs. Later duplicates win
    /// but keep the position of the first occurrence.
    @inlinable public init<S: Sequence>(_ elements: S) where S.Element == (Key, Value) {
        self.init()
        for (key, value) in elements { self[key] = value }
    }

    @inlinable public var count: Int { orderedKeys.count }

    @inlinable func position(of key: Key) -> Int? {
        orderedKeys.count > Self.linearSearchLimit
            ? positions[ExactKey(key)] : orderedKeys.firstIndex { ExactKey($0) == ExactKey(key) }
    }
    @inlinable public var isEmpty: Bool { orderedKeys.isEmpty }

    @inlinable public subscript(key: Key) -> Value? {
        get { position(of: key).map { orderedValues[$0] } }
        set {
            if let newValue {
                if let position = position(of: key) {
                    orderedValues[position] = newValue
                } else {
                    orderedKeys.append(key)
                    orderedValues.append(newValue)
                    if orderedKeys.count == Self.linearSearchLimit + 1 {
                        positions = Dictionary(
                            uniqueKeysWithValues: zip(orderedKeys.lazy.map(ExactKey.init), orderedKeys.indices))
                    } else if orderedKeys.count > Self.linearSearchLimit + 1 {
                        positions[ExactKey(key)] = orderedKeys.count - 1
                    }
                }
            } else {
                removeValue(forKey: key)
            }
        }
    }

    @inlinable @discardableResult
    public mutating func removeValue(forKey key: Key) -> Value? {
        guard let position = position(of: key) else { return nil }
        orderedKeys.remove(at: position)
        if orderedKeys.count > Self.linearSearchLimit {
            positions[ExactKey(key)] = nil
            for later in orderedKeys[position...] { positions[ExactKey(later)]! -= 1 }
        } else {
            positions = [:]
        }
        return orderedValues.remove(at: position)
    }

    /// An ordered dictionary of `keys`, which must be unique, and their `values`, keeping both arrays as they are.
    init(uniqueKeys keys: [Key], values: [Value]) {
        orderedKeys = keys
        orderedValues = values
        positions =
            keys.count > Self.linearSearchLimit
            ? Dictionary(uniqueKeysWithValues: zip(keys.lazy.map(ExactKey.init), keys.indices)) : [:]
    }

    /// Reserves room for `count` members, so adding up to that many does not grow the storage again.
    mutating func reserveCapacity(_ count: Int) {
        orderedKeys.reserveCapacity(count)
        orderedValues.reserveCapacity(count)
    }

    /// Calls `body` with the value for `key` in place, so a uniquely referenced value is not copied, or returns `nil`
    /// when there is no such key.
    mutating func modifyValue<R, E: Error>(forKey key: Key, _ body: (inout Value) throws(E) -> R) throws(E) -> R? {
        guard let position = position(of: key) else { return nil }
        return try body(&orderedValues[position])
    }

    /// An ordered dictionary with the same keys, in the same order, and each value transformed.
    @inlinable public func mapValues<T>(_ transform: (Value) throws -> T) rethrows -> OrderedDictionary<Key, T> {
        var result = OrderedDictionary<Key, T>()
        for (key, value) in self { result[key] = try transform(value) }
        return result
    }

    /// An ordered dictionary of the members `isIncluded` accepts, in their order. (`Collection`'s `filter` would
    /// return an array.)
    @inlinable public func filter(_ isIncluded: ((key: Key, value: Value)) throws -> Bool) rethrows -> OrderedDictionary
    {
        var result = OrderedDictionary()
        for element in self where try isIncluded(element) { result[element.key] = element.value }
        return result
    }
}

/// A key compared by its code points when it is a `String`, rather than by canonical equivalence. Equal code points are
/// also canonically equivalent, so the key's own hash still fits.
@usableFromInline struct ExactKey<Key: Hashable>: Hashable {
    @usableFromInline let key: Key

    @inlinable init(_ key: Key) { self.key = key }

    @inlinable static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.key == rhs.key else { return false }
        guard let left = lhs.key as? String, let right = rhs.key as? String else { return true }
        return left.utf8.elementsEqual(right.utf8)
    }

    @inlinable func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

extension ExactKey: Sendable where Key: Sendable {}

extension OrderedDictionary: RandomAccessCollection {
    public typealias Element = (key: Key, value: Value)
    public typealias Index = Int

    @inlinable public var startIndex: Int { 0 }
    @inlinable public var endIndex: Int { orderedKeys.count }

    @inlinable public subscript(position: Int) -> Element {
        (orderedKeys[position], orderedValues[position])
    }
}

extension OrderedDictionary: ExpressibleByDictionaryLiteral {
    @inlinable public init(dictionaryLiteral elements: (Key, Value)...) {
        self.init(elements)
    }
}

extension OrderedDictionary: Equatable where Value: Equatable {
    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.count == rhs.count && lhs.allSatisfy { rhs[$0.key] == $0.value }
    }
}

extension OrderedDictionary: Hashable where Value: Hashable {
    /// Order-insensitive, like `Dictionary`'s: the members' hashes are combined with XOR, which ignores order.
    @inlinable public func hash(into hasher: inout Hasher) {
        var members = 0
        for (key, value) in self {
            var member = Hasher()
            member.combine(key)
            member.combine(value)
            members ^= member.finalize()
        }
        hasher.combine(count)
        hasher.combine(members)
    }
}

extension OrderedDictionary: Sendable where Key: Sendable, Value: Sendable {}

extension OrderedDictionary: CustomStringConvertible {
    public var description: String {
        "[" + map { "\($0.key): \($0.value)" }.joined(separator: ", ") + "]"
    }
}

extension OrderedDictionary: Decodable where Key == String, Value: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: JSONCodingKey.self)
        self.init()
        for key in container.allKeys {
            self[key.stringValue] = try container.decode(Value.self, forKey: key)
        }
    }
}

extension OrderedDictionary: Encodable where Key == String, Value: Encodable {
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: JSONCodingKey.self)
        for (key, value) in self {
            try container.encode(value, forKey: JSONCodingKey(key))
        }
    }
}
