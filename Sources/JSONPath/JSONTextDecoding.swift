// Decoding `Decodable` values straight from JSON text, without building a `JSONValue` tree first.

extension JSONValueDecoder {
    /// Decodes a `T` from UTF-8 encoded JSON text, without building a ``JSONValue`` first.
    ///
    /// Reads the same text as `JSONValue(parsing:)` and decodes what decoding that value would: checking the text
    /// takes one pass, and strings and numbers are only read from the bytes when a property asks for them, so the
    /// members a type ignores cost nothing.
    ///
    /// ```swift
    /// let store = try JSONValueDecoder().decode(Store.self, parsing: bytes.span)
    /// ```
    ///
    /// - Throws: `DecodingError.dataCorrupted` whose `underlyingError` is a ``JSONValue/ParseError``, with its byte
    ///   offset, when the text is not JSON; any other `DecodingError` as when decoding from a ``JSONValue``.
    public func decode<T: Decodable>(_ type: T.Type, parsing json: Span<UInt8>) throws -> T {
        // Safety: the buffer is valid for the closure and only copied from. Swift 6.4 no longer counts
        // `withUnsafeBufferPointer` itself as unsafe, only the use of the buffer.
        #if compiler(>=6.4)
        let bytes = json.withUnsafeBufferPointer { unsafe Array($0) }
        #else
        let bytes = unsafe json.withUnsafeBufferPointer { unsafe Array($0) }
        #endif
        return try decode(type, parsingOwned: bytes)
    }

    /// Decodes a `T` from JSON text, without building a ``JSONValue`` first. See the `Span<UInt8>` overload.
    public func decode<T: Decodable>(_ type: T.Type, parsing json: String) throws -> T {
        try decode(type, parsingOwned: Array(json.utf8))
    }

    /// Decodes a `T` from UTF-8 encoded JSON text, without building a ``JSONValue`` first. See
    /// the `Span<UInt8>` overload.
    public func decode<T: Decodable>(_ type: T.Type, parsing json: some Collection<UInt8>) throws -> T {
        try decode(type, parsingOwned: Array(json))
    }

    private func decode<T: Decodable>(_ type: T.Type, parsingOwned bytes: [UInt8]) throws -> T {
        let tape: JSONTape
        do {
            tape = try JSONTape(bytes: bytes)
        } catch {
            throw DecodingError.dataCorrupted(
                .init(codingPath: [], debugDescription: error.description, underlyingError: error))
        }
        return try TapeDecoder(tape: tape, entry: 0, path: .root, userInfo: userInfo)
            .decode(type)
    }
}

// MARK: - The tape

/// A JSON document checked once and listed as a flat array of its values, in document order: a container's entry is
/// followed by its elements, or by each member's name and then its value. Decoders walk the entries and read a
/// string or a number from the bytes only when it is decoded.
final class JSONTape {
    struct Entry {
        enum Kind: UInt8 {
            case null, bool, number, string, array, object
        }

        var kind: Kind
        /// For a string: whether its bytes between the quotes are its text, ASCII without escapes.
        var isPlainASCII = false
        /// For a number: whether it has neither fraction nor exponent.
        var isInteger = false
        /// Where the value starts in the bytes.
        var offset: Int
        /// For a string or a number: just past its last byte.
        var end = 0
        /// For an array its elements, for an object its members.
        var count = 0
        /// The entry after this value and everything in it.
        var next = 0
    }

    let bytes: [UInt8]
    let entries: [Entry]

    init(bytes: [UInt8]) throws(JSONValue.ParseError) {
        var entries: [Entry] = []
        entries.reserveCapacity(bytes.count / 16)
        var parser = JSONTextParser()
        try Self.withSpan(of: bytes) { span in
            Result { () throws(JSONValue.ParseError) in try parser.scanDocument(span, into: &entries) }
        }.get()
        self.bytes = bytes
        self.entries = entries
    }

    /// Calls `body` with `bytes` as a `Span`. (`withUnsafeBufferPointer` rethrows untyped, so `body` returns a
    /// `Result` for typed errors.)
    private static func withSpan<R>(of bytes: [UInt8], _ body: (Span<UInt8>) -> R) -> R {
        // Safety: `withUnsafeBufferPointer` keeps `buffer` valid for the closure, and the `Span` built from it cannot
        // escape it. Swift 6.4 no longer counts `withUnsafeBufferPointer` itself as unsafe, only the use of the buffer.
        #if compiler(>=6.4)
        bytes.withUnsafeBufferPointer { buffer in body(unsafe buffer.span) }
        #else
        unsafe bytes.withUnsafeBufferPointer { buffer in body(unsafe buffer.span) }
        #endif
    }

    /// The value at `entry` and everything in it, read from the bytes. The scan checked them, so this does not fail
    /// in practice; it throws rather than trap if it ever did.
    func value(at entry: Int) throws(JSONValue.ParseError) -> JSONValue {
        var parser = JSONTextParser()
        parser.index = entries[entry].offset
        return try Self.withSpan(of: bytes) { span in
            Result { () throws(JSONValue.ParseError) in try parser.parseValue(span) }
        }.get()
    }

    /// The text of the string at `entry`.
    func string(at entry: Int) throws(JSONValue.ParseError) -> String {
        let string = entries[entry]
        guard string.isPlainASCII else { return try value(at: entry).stringValue ?? "" }
        return String(decoding: bytes[(string.offset + 1)..<(string.end - 1)], as: UTF8.self)
    }

    /// The number at `entry`, when it is written without fraction or exponent and fits in `I`.
    func integer<I: FixedWidthInteger>(at entry: Int) -> I? {
        let number = entries[entry]
        guard number.kind == .number, number.isInteger else { return nil }
        return Self.withSpan(of: bytes) { JSONTextParser().integer($0, number.offset..<number.end) }
    }

    /// The number at `entry`, or `nil` when it is not one.
    func double(at entry: Int) -> Double? {
        let number = entries[entry]
        guard number.kind == .number else { return nil }
        if let integer: Int = integer(at: entry) { return Double(integer) }
        return Double(String(decoding: bytes[number.offset..<number.end], as: UTF8.self))
    }

    /// Whether the string at `entry` is `name`, in UTF-8: the same bytes are the same code points.
    func string(at entry: Int, equals name: Span<UInt8>) -> Bool {
        let string = entries[entry]
        guard string.isPlainASCII else {
            guard let text = try? self.string(at: entry), text.utf8.count == name.count else { return false }
            return zip(text.utf8, name.indices).allSatisfy { byte, index in byte == name[index] }
        }
        let start = string.offset + 1
        guard string.end - 1 - start == name.count else { return false }
        for index in name.indices where bytes[start + index] != name[index] { return false }
        return true
    }
}

extension JSONTextParser {
    /// Checks a document as `parseDocument` does, failing with the same message at the same offset, and lists its
    /// values in `entries`. It keeps the containers it is in on a stack of its own rather than recursing, so no
    /// nesting the depth limit allows can exhaust a thread's stack.
    mutating func scanDocument(
        _ bytes: Span<UInt8>, into entries: inout [JSONTape.Entry]
    ) throws(JSONValue.ParseError) {
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { index = 3 }
        skipWhitespace(bytes)
        // The open containers, innermost last: the entry of each, whether it is an object, its members so far.
        var open: [(entry: Int, isObject: Bool, count: Int)] = []
        value: while true {
            guard index < bytes.count else { throw fail("unexpected end of input") }
            let start = index
            switch bytes[index] {
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                guard open.count < Self.maximumDepth else { throw fail("nesting too deep") }
                let isObject = bytes[index] == UInt8(ascii: "{")
                open.append((entries.count, isObject, 0))
                entries.append(JSONTape.Entry(kind: isObject ? .object : .array, offset: start))
                index += 1
                skipWhitespace(bytes)
                if index < bytes.count, bytes[index] == (isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")) {
                    index += 1
                    let empty = open.removeLast()
                    entries[empty.entry].next = entries.count
                } else {
                    if isObject { try scanMemberName(bytes, into: &entries) }
                    continue value
                }
            case UInt8(ascii: "\""): try scanString(bytes, into: &entries)
            case UInt8(ascii: "t"):
                try expectLiteral(bytes, length: 4, "t", "r", "u", "e")
                entries.append(JSONTape.Entry(kind: .bool, offset: start, next: entries.count + 1))
            case UInt8(ascii: "f"):
                try expectLiteral(bytes, length: 5, "a", "l", "s", "e")
                entries.append(JSONTape.Entry(kind: .bool, offset: start, next: entries.count + 1))
            case UInt8(ascii: "n"):
                try expectLiteral(bytes, length: 4, "n", "u", "l", "l")
                entries.append(JSONTape.Entry(kind: .null, offset: start, next: entries.count + 1))
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                let isInteger = try scanNumber(bytes)
                entries.append(
                    JSONTape.Entry(
                        kind: .number, isInteger: isInteger, offset: start, end: index, next: entries.count + 1))
            default: throw fail("unexpected character")
            }
            // A value is complete: move on in the containers it closes.
            while let container = open.last {
                open[open.count - 1].count += 1
                skipWhitespace(bytes)
                guard index < bytes.count else {
                    throw fail(container.isObject ? "unterminated object" : "unterminated array")
                }
                if bytes[index] == UInt8(ascii: ",") {
                    index += 1
                    skipWhitespace(bytes)
                    if container.isObject { try scanMemberName(bytes, into: &entries) }
                    continue value
                }
                guard bytes[index] == (container.isObject ? UInt8(ascii: "}") : UInt8(ascii: "]")) else {
                    throw fail(container.isObject ? "expected ',' or '}'" : "expected ',' or ']'")
                }
                index += 1
                let closed = open.removeLast()
                entries[closed.entry].count = closed.count
                entries[closed.entry].next = entries.count
            }
            break
        }
        skipWhitespace(bytes)
        guard index == bytes.count else { throw fail("unexpected trailing characters") }
    }

    /// A member's name and its colon, as `parseObject` reads them, up to its value.
    mutating func scanMemberName(
        _ bytes: Span<UInt8>, into entries: inout [JSONTape.Entry]
    ) throws(JSONValue.ParseError) {
        guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw fail("expected a member name") }
        try scanString(bytes, into: &entries)
        skipWhitespace(bytes)
        guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw fail("expected ':'") }
        index += 1
        skipWhitespace(bytes)
    }

    /// A string, checked as `parseString` checks it but not decoded.
    mutating func scanString(_ bytes: Span<UInt8>, into entries: inout [JSONTape.Entry]) throws(JSONValue.ParseError) {
        let start = index
        index += 1  // opening quote
        var isPlainASCII = true
        skipPlainBytes(bytes, stopsAtNonASCII: true)
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                index += 1
                entries.append(
                    JSONTape.Entry(
                        kind: .string, isPlainASCII: isPlainASCII, offset: start, end: index, next: entries.count + 1))
                return
            }
            if byte < 0x20 { throw fail("unescaped control character in string") }
            index += 1
            if byte >= 0x80, isPlainASCII {
                isPlainASCII = false
                skipPlainBytes(bytes)
            }
            guard byte == UInt8(ascii: "\\") else { continue }
            isPlainASCII = false
            guard index < bytes.count else { throw fail("unterminated escape") }
            let escaped = bytes[index]
            index += 1
            switch escaped {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"), UInt8(ascii: "b"), UInt8(ascii: "f"),
                UInt8(ascii: "n"), UInt8(ascii: "r"), UInt8(ascii: "t"):
                break
            case UInt8(ascii: "u"):
                let high = try parseHex4(bytes)
                if (0xD800...0xDBFF).contains(high) {
                    guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"),
                        bytes[index + 1] == UInt8(ascii: "u")
                    else { throw fail("unpaired surrogate") }
                    index += 2
                    let low = try parseHex4(bytes)
                    guard (0xDC00...0xDFFF).contains(low) else { throw fail("invalid low surrogate") }
                } else if (0xDC00...0xDFFF).contains(high) {
                    throw fail("unpaired surrogate")
                }
            default:
                throw fail("invalid escape sequence")
            }
            skipPlainBytes(bytes)
        }
        throw fail("unterminated string")
    }
}

// MARK: - Decoding from the tape

/// Decodes one value of a ``JSONTape``. What the bytes do not give directly, and every error, comes from a
/// ``ValueDecoder`` over the value read from them, so decoding text and decoding the ``JSONValue`` parsed from it agree.
private struct TapeDecoder: Decoder {
    let tape: JSONTape
    let entry: Int
    let path: LazyCodingPath
    let userInfo: [CodingUserInfoKey: Any]

    var codingPath: [any CodingKey] { path.resolved }
    var kind: JSONTape.Entry.Kind { tape.entries[entry].kind }

    init(tape: JSONTape, entry: Int, path: LazyCodingPath, userInfo: [CodingUserInfoKey: Any]) {
        self.tape = tape
        self.entry = entry
        self.path = path
        self.userInfo = userInfo
    }

    /// The decoder of the value itself, read from the bytes: for scalars and for errors.
    func valueDecoder() throws -> ValueDecoder {
        ValueDecoder(value: try tape.value(at: entry), path: path, anyUserInfo: userInfo)
    }

    /// A string read straight from the bytes, the most common scalar.
    func decodeString() throws -> String {
        guard kind == .string else { throw try valueDecoder().mismatch("a string") }
        return try tape.string(at: entry)
    }

    // The other scalars, read straight from the bytes too. What they cannot read goes to the `ValueDecoder`, which also
    // takes `1.0` for an integer and words the errors.

    func decodeBool() throws -> Bool {
        guard kind == .bool else { throw try valueDecoder().mismatch("a boolean") }
        return tape.bytes[tape.entries[entry].offset] == UInt8(ascii: "t")
    }

    func decodeDouble() throws -> Double {
        if let double = tape.double(at: entry) { return double }
        return try valueDecoder().decodeDouble()
    }

    func decodeInteger<I: FixedWidthInteger>(_ type: I.Type) throws -> I {
        if let integer: I = tape.integer(at: entry) { return integer }
        return try valueDecoder().decodeInteger(type)
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if type == JSONValue.self { return try tape.value(at: entry) as! T }
        if type == String.self { return try decodeString() as! T }
        return try T(from: self)
    }

    func child(_ entry: Int, in container: LazyCodingPath.Container, at last: LazyCodingPath.Last) -> TapeDecoder {
        TapeDecoder(
            tape: tape, entry: entry, path: LazyCodingPath(parent: container, last: last), userInfo: userInfo)
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard kind == .object else { throw try valueDecoder().mismatch("an object") }
        return KeyedDecodingContainer(TapeKeyedContainer<Key>(decoder: self, container: .init(path)))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard kind == .array else { throw try valueDecoder().mismatch("an array") }
        return TapeUnkeyedContainer(decoder: self, container: .init(path))
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        TapeSingleValueContainer(decoder: self)
    }
}

private struct TapeKeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let decoder: TapeDecoder
    let container: LazyCodingPath.Container
    var codingPath: [any CodingKey] { container.path.resolved }
    /// The entry of each member's value by name, for an object too large to search member by member; `nil` for the
    /// others. A repeated name maps to its last value, as in a parsed ``JSONValue``.
    let index: [ExactKey<String>: Int]?

    init(decoder: TapeDecoder, container: LazyCodingPath.Container) {
        self.decoder = decoder
        self.container = container
        guard decoder.tape.entries[decoder.entry].count > OrderedDictionary<String, JSONValue>.linearSearchLimit else {
            index = nil
            return
        }
        var index: [ExactKey<String>: Int] = [:]
        for (name, value) in Self.members(of: decoder) {
            index[ExactKey((try? decoder.tape.string(at: name)) ?? "")] = value
        }
        self.index = index
    }

    /// The entries of each member's name and value, in document order.
    static func members(of decoder: TapeDecoder) -> [(name: Int, value: Int)] {
        var members: [(name: Int, value: Int)] = []
        var name = decoder.entry + 1
        for _ in 0..<decoder.tape.entries[decoder.entry].count {
            members.append((name, name + 1))
            name = decoder.tape.entries[name + 1].next
        }
        return members
    }

    /// The entry of the value of the member named `name`: the last one when the name repeats.
    func valueEntry(_ name: String) -> Int? {
        if let index { return index[ExactKey(name)] }
        let tape = decoder.tape
        var name = name
        return name.withUTF8 { utf8 in
            // Safety: `withUTF8` keeps `utf8` valid for the closure, and the `Span` built from it cannot escape it.
            let name = unsafe utf8.span
            var found: Int?
            var entry = decoder.entry + 1
            for _ in 0..<tape.entries[decoder.entry].count {
                if tape.string(at: entry, equals: name) { found = entry + 1 }
                entry = tape.entries[entry + 1].next
            }
            return found
        }
    }

    var allKeys: [Key] {
        var seen: Set<ExactKey<String>> = []
        return Self.members(of: decoder).compactMap { member in
            let name = (try? decoder.tape.string(at: member.name)) ?? ""
            guard seen.insert(ExactKey(name)).inserted else { return nil }
            return Key(stringValue: name)
        }
    }

    func contains(_ key: Key) -> Bool { valueEntry(key.stringValue) != nil }

    func child(_ key: Key) throws -> TapeDecoder {
        guard let entry = valueEntry(key.stringValue) else {
            throw DecodingError.keyNotFound(
                key,
                .init(codingPath: codingPath, debugDescription: "No value associated with key '\(key.stringValue)'."))
        }
        return decoder.child(entry, in: container, at: .key(key))
    }

    func decodeNil(forKey key: Key) throws -> Bool { try child(key).kind == .null }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool {
        try child(key).decodeBool()
    }
    func decode(_ type: String.Type, forKey key: Key) throws -> String {
        try child(key).decodeString()
    }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double {
        try child(key).decodeDouble()
    }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float {
        try child(key).valueDecoder().decodeFloat()
    }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try integer(type, key) }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { try integer(type, key) }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { try integer(type, key) }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { try integer(type, key) }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { try integer(type, key) }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { try integer(type, key) }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { try integer(type, key) }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { try integer(type, key) }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { try integer(type, key) }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { try integer(type, key) }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try child(key).decode(type) }

    private func integer<I: FixedWidthInteger>(_ type: I.Type, _ key: Key) throws -> I {
        try child(key).decodeInteger(type)
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let entry = valueEntry(key.stringValue), decoder.tape.entries[entry].kind != .null else { return nil }
        return try decoder.child(entry, in: container, at: .key(key)).decode(type)
    }

    func nestedContainer<NestedKey: CodingKey>(
        keyedBy type: NestedKey.Type, forKey key: Key
    ) throws -> KeyedDecodingContainer<NestedKey> {
        try child(key).container(keyedBy: type)
    }

    func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer {
        try child(key).unkeyedContainer()
    }

    func superDecoder() throws -> any Decoder { superDecoder(named: JSONCodingKey("super")) }
    func superDecoder(forKey key: Key) throws -> any Decoder { superDecoder(named: key) }

    /// The decoder of a member, or of `null` when there is no such member.
    private func superDecoder(named key: any CodingKey) -> any Decoder {
        let path = LazyCodingPath(parent: container, last: .key(key))
        guard let entry = valueEntry(key.stringValue) else {
            return ValueDecoder(value: .null, path: path, anyUserInfo: decoder.userInfo)
        }
        return TapeDecoder(tape: decoder.tape, entry: entry, path: path, userInfo: decoder.userInfo)
    }
}

private struct TapeUnkeyedContainer: UnkeyedDecodingContainer {
    let decoder: TapeDecoder
    let container: LazyCodingPath.Container
    var codingPath: [any CodingKey] { container.path.resolved }
    let count: Int?
    var currentIndex = 0
    /// The entry of the element at `currentIndex`.
    private var currentEntry: Int

    init(decoder: TapeDecoder, container: LazyCodingPath.Container) {
        self.decoder = decoder
        self.container = container
        count = decoder.tape.entries[decoder.entry].count
        currentEntry = decoder.entry + 1
    }

    var isAtEnd: Bool { currentIndex >= count! }

    mutating func next() throws -> TapeDecoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                Any.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container is at end."))
        }
        let child = decoder.child(currentEntry, in: container, at: .index(currentIndex))
        currentEntry = decoder.tape.entries[currentEntry].next
        currentIndex += 1
        return child
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd, decoder.tape.entries[currentEntry].kind == .null else { return false }
        _ = try next()
        return true
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool { try next().decodeBool() }
    mutating func decode(_ type: String.Type) throws -> String { try next().decodeString() }
    mutating func decode(_ type: Double.Type) throws -> Double { try next().decodeDouble() }
    mutating func decode(_ type: Float.Type) throws -> Float { try next().valueDecoder().decodeFloat() }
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
    ) throws -> KeyedDecodingContainer<NestedKey> {
        try next().container(keyedBy: type)
    }

    mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer {
        try next().unkeyedContainer()
    }

    mutating func superDecoder() throws -> any Decoder { try next() }
}

private struct TapeSingleValueContainer: SingleValueDecodingContainer {
    let decoder: TapeDecoder
    var codingPath: [any CodingKey] { decoder.codingPath }

    func decodeNil() -> Bool { decoder.kind == .null }
    func decode(_ type: Bool.Type) throws -> Bool { try decoder.decodeBool() }
    func decode(_ type: String.Type) throws -> String { try decoder.decodeString() }
    func decode(_ type: Double.Type) throws -> Double { try decoder.decodeDouble() }
    func decode(_ type: Float.Type) throws -> Float { try decoder.valueDecoder().decodeFloat() }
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
