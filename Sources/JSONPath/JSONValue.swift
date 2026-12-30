/// A JSON value, with object members in document order.
///
/// An integer that fits in `Int` is ``integer(_:)``; any other number is ``number(_:)``. `==` compares cases and
/// object members regardless of order, so `.integer(1) != .number(1)`; JSONPath filters compare numbers by value.
/// `JSONValue` is a `Sendable` value type: copies are cheap until one changes.
public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case integer(Int)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object(OrderedDictionary<String, JSONValue>)
}

// MARK: - Accessors

extension JSONValue {
    public var isNull: Bool { if case .null = self { true } else { false } }

    public var boolValue: Bool? { if case .bool(let v) = self { v } else { nil } }

    public var stringValue: String? { if case .string(let v) = self { v } else { nil } }

    public var intValue: Int? {
        switch self {
        case .integer(let v): v
        case .number(let v) where v.rounded() == v && abs(v) < 9.0e18: Int(exactly: v)
        default: nil
        }
    }

    /// The numeric value of `.integer` or `.number`.
    public var doubleValue: Double? {
        switch self {
        case .integer(let v): Double(v)
        case .number(let v): v
        default: nil
        }
    }

    public var arrayValue: [JSONValue]? { if case .array(let v) = self { v } else { nil } }

    public var objectValue: OrderedDictionary<String, JSONValue>? {
        if case .object(let v) = self { v } else { nil }
    }

    /// Object member lookup. Returns `nil` for non-objects or missing keys.
    public subscript(key: String) -> JSONValue? {
        objectValue?[key]
    }

    /// Object member lookup comparing names by Unicode code points (as JSON requires) rather than
    /// Swift's canonical equivalence (`"ü" == "u\u{308}"`).
    func member(_ name: String) -> JSONValue? {
        guard case .object(let object) = self, let entry = object.entry(forKey: name),
            entry.key.unicodeScalars.elementsEqual(name.unicodeScalars)
        else { return nil }
        return entry.value
    }

    /// Faster variant when the caller already knows whether `name` is pure ASCII.
    ///
    /// The only non-ASCII Unicode scalars canonically equivalent to ASCII (`U+037E` == `;`, `U+1FEF` == `` ` ``,
    /// `U+212A` == `K`) each take more UTF-8 bytes than their ASCII counterpart, so once `entry.key == name` holds,
    /// equal UTF-8 byte count guarantees code-point equality for any ASCII `name`.
    func member(_ name: String, isASCII: Bool) -> JSONValue? {
        guard case .object(let object) = self, let entry = object.entry(forKey: name) else { return nil }
        if isASCII {
            guard entry.key.utf8.count == name.utf8.count else { return nil }
        } else {
            guard entry.key.unicodeScalars.elementsEqual(name.unicodeScalars) else { return nil }
        }
        return entry.value
    }

    /// Array element lookup. Returns `nil` for non-arrays or out-of-range indices.
    public subscript(index: Int) -> JSONValue? {
        guard let array = arrayValue, array.indices.contains(index) else { return nil }
        return array[index]
    }

    /// `true` for objects and arrays.
    var isStructured: Bool {
        switch self {
        case .array, .object: true
        default: false
        }
    }
}

// MARK: - Literals

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral
{
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .integer(value) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(OrderedDictionary(elements)) }
}

// MARK: - Codable

extension JSONValue: Codable {
    public init(from decoder: any Decoder) throws {
        if let container = try? decoder.container(keyedBy: JSONCodingKey.self) {
            var object = OrderedDictionary<String, JSONValue>()
            for key in container.allKeys {
                object[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
            }
            self = .object(object)
            return
        }
        if var container = try? decoder.unkeyedContainer() {
            var array: [JSONValue] = []
            if let count = container.count { array.reserveCapacity(count) }
            while !container.isAtEnd {
                array.append(try container.decode(JSONValue.self))
            }
            self = .array(array)
            return
        }
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Unsupported JSON value.")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .integer(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .number(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .string(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .array(let values):
            var container = encoder.unkeyedContainer()
            for value in values { try container.encode(value) }
        case .object(let object):
            var container = encoder.container(keyedBy: JSONCodingKey.self)
            for (key, value) in object {
                try container.encode(value, forKey: JSONCodingKey(key))
            }
        }
    }
}

// MARK: - Serialization

extension JSONValue: CustomStringConvertible {
    /// A compact JSON (RFC 8259) serialization of the value. Object members keep their order.
    public var description: String { jsonString }

    /// A compact JSON (RFC 8259) serialization of the value. Object members keep their order.
    public var jsonString: String { jsonString(prettyPrinted: false) }

    /// Serializes the value as JSON text.
    /// - Parameters:
    ///   - prettyPrinted: indent nested values with two spaces.
    ///   - sortedKeys: sort object members by name instead of keeping their order.
    public func jsonString(prettyPrinted: Bool, sortedKeys: Bool = false) -> String {
        String(decoding: jsonBytes(prettyPrinted: prettyPrinted, sortedKeys: sortedKeys), as: UTF8.self)
    }

    /// Serializes the value as UTF-8 encoded JSON text, ready to write to a file or a socket without going through a
    /// `String`. The same text as ``jsonString(prettyPrinted:sortedKeys:)``.
    /// - Parameters:
    ///   - prettyPrinted: indent nested values with two spaces.
    ///   - sortedKeys: sort object members by name instead of keeping their order.
    public func jsonBytes(prettyPrinted: Bool = false, sortedKeys: Bool = false) -> [UInt8] {
        var writer = JSONTextWriter(prettyPrinted: prettyPrinted, sortedKeys: sortedKeys)
        writer.write(self)
        return writer.bytes
    }
}

/// Writes JSON text as UTF-8 bytes into one buffer, turned into a `String` at most once, rather than appending to a
/// `String` piece by piece. A string's bytes that need no escaping are copied a run at a time, and integers are
/// written digit by digit.
struct JSONTextWriter {
    private(set) var bytes: [UInt8] = []
    let prettyPrinted: Bool
    let sortedKeys: Bool
    private var level = 0

    init(prettyPrinted: Bool, sortedKeys: Bool) {
        self.prettyPrinted = prettyPrinted
        self.sortedKeys = sortedKeys
    }

    mutating func write(_ value: JSONValue) {
        switch value {
        case .null: bytes.append(contentsOf: "null".utf8)
        case .bool(let bool): bytes.append(contentsOf: (bool ? "true" : "false").utf8)
        case .integer(let integer): write(Int64(integer))
        case .number(let number):
            if number.isFinite, number.rounded() == number, abs(number) < 1e15 {
                write(Int64(number))
            } else if number.isFinite {
                bytes.append(contentsOf: String(number).utf8)
            } else {
                bytes.append(contentsOf: "null".utf8)
            }
        case .string(let string): write(string)
        case .array(let values):
            bytes.append(UInt8(ascii: "["))
            guard !values.isEmpty else { return bytes.append(UInt8(ascii: "]")) }
            level += 1
            for (index, value) in values.enumerated() {
                if index > 0 { bytes.append(UInt8(ascii: ",")) }
                newline()
                write(value)
            }
            level -= 1
            newline()
            bytes.append(UInt8(ascii: "]"))
        case .object(let object):
            bytes.append(UInt8(ascii: "{"))
            guard !object.isEmpty else { return bytes.append(UInt8(ascii: "}")) }
            level += 1
            if sortedKeys {
                for (index, key) in object.keys.sorted().enumerated() { write(member: key, object[key]!, at: index) }
            } else {
                for (index, member) in object.enumerated() { write(member: member.key, member.value, at: index) }
            }
            level -= 1
            newline()
            bytes.append(UInt8(ascii: "}"))
        }
    }

    private mutating func write(member key: String, _ value: JSONValue, at index: Int) {
        if index > 0 { bytes.append(UInt8(ascii: ",")) }
        newline()
        write(key)
        bytes.append(UInt8(ascii: ":"))
        if prettyPrinted { bytes.append(UInt8(ascii: " ")) }
        write(value)
    }

    private mutating func newline() {
        guard prettyPrinted else { return }
        bytes.append(UInt8(ascii: "\n"))
        bytes.append(contentsOf: repeatElement(UInt8(ascii: " "), count: 2 * level))
    }

    /// The decimal digits of `integer`, written from the last; its magnitude keeps `Int.min` exact.
    /// `Int64`, not `Int`: a whole `Double` below 1e15 does not fit a 32-bit `Int` (watchOS on arm64_32).
    private mutating func write(_ integer: Int64) {
        if integer < 0 { bytes.append(UInt8(ascii: "-")) }
        var magnitude = integer.magnitude
        var digits = 1
        var rest = magnitude / 10
        while rest > 0 {
            digits += 1
            rest /= 10
        }
        bytes.append(contentsOf: repeatElement(0, count: digits))
        var index = bytes.count - 1
        repeat {
            bytes[index] = UInt8(ascii: "0") + UInt8(magnitude % 10)
            magnitude /= 10
            index -= 1
        } while magnitude > 0
    }

    /// Only ASCII bytes are ever escaped, so the runs between them, multibyte UTF-8 included, are copied whole.
    private mutating func write(_ string: String) {
        bytes.append(UInt8(ascii: "\""))
        var string = string
        // Safety: `withUTF8` keeps `buffer` valid for the closure, and the `Span` built from it cannot escape it.
        string.withUTF8 { buffer in writeEscaped(unsafe buffer.span) }
        bytes.append(UInt8(ascii: "\""))
    }

    private mutating func writeEscaped(_ utf8: Span<UInt8>) {
        var runStart = 0
        for index in 0..<utf8.count {
            let byte = utf8[index]
            guard byte < 0x20 || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "\\") else { continue }
            append(utf8, runStart..<index)
            runStart = index + 1
            bytes.append(UInt8(ascii: "\\"))
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"): bytes.append(byte)
            case 0x0A: bytes.append(UInt8(ascii: "n"))
            case 0x0D: bytes.append(UInt8(ascii: "r"))
            case 0x09: bytes.append(UInt8(ascii: "t"))
            case 0x08: bytes.append(UInt8(ascii: "b"))
            case 0x0C: bytes.append(UInt8(ascii: "f"))
            default:
                bytes.append(contentsOf: "u00".utf8)
                bytes.append(Self.hexDigit(byte >> 4))
                bytes.append(Self.hexDigit(byte & 0x0F))
            }
        }
        append(utf8, runStart..<utf8.count)
    }

    /// The lowercase hexadecimal digit of `nibble`, 0 to 15.
    private static func hexDigit(_ nibble: UInt8) -> UInt8 {
        nibble < 10 ? UInt8(ascii: "0") + nibble : UInt8(ascii: "a") + nibble - 10
    }

    /// Copies `range` of `utf8` at once.
    private mutating func append(_ utf8: Span<UInt8>, _ range: Range<Int>) {
        guard !range.isEmpty else { return }
        // Safety: the buffer is valid for the closure and only copied from. Swift 6.4 no longer counts
        // `withUnsafeBufferPointer` itself as unsafe, only the use of the buffer.
        #if compiler(>=6.4)
        utf8.extracting(range).withUnsafeBufferPointer { unsafe bytes.append(contentsOf: $0) }
        #else
        unsafe utf8.extracting(range).withUnsafeBufferPointer { unsafe bytes.append(contentsOf: $0) }
        #endif
    }
}
