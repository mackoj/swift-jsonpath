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
        return try TapeDecoder(tape: tape, entry: 0, path: .root, userInfo: userInfo).decode(type)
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
        /// For a string: whether its bytes between the quotes are plain ASCII without escapes.
        /// For a number: whether it has integer syntax (no fraction or exponent).
        var isPlainASCII = false
        /// Where the value starts in the bytes.
        var offset: Int
        /// For a string: just past its closing quote. For a number: just past its last byte.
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
        guard string.isPlainASCII else {
            var parser = JSONTextParser()
            parser.index = string.offset
            return try Self.withSpan(of: bytes) { span in
                Result { () throws(JSONValue.ParseError) in try parser.parseString(span) }
            }.get()
        }
        return String(decoding: bytes[(string.offset + 1)..<(string.end - 1)], as: UTF8.self)
    }

    /// The integer value of an integer-syntax `.number` entry, or `nil` when it does not fit in `Int`.
    func integer(at entry: Int) -> Int? {
        let number = entries[entry]
        let parser = JSONTextParser()
        return Self.withSpan(of: bytes) { span in
            parser.integer(span, number.offset..<number.end)
        }
    }

    /// The numeric value of a `.number` entry as `Double`, or `nil` if parsing fails.
    func double(at entry: Int) -> Double? {
        let number = entries[entry]
        if number.isPlainASCII, let int = integer(at: entry) { return Double(int) }
        return Double(String(decoding: bytes[number.offset..<number.end], as: UTF8.self))
    }

    /// Whether the bytes in `tapeBase[start..<(start + length)]` match `nameBase[0..<length]`.
    static func bytesEqual(
        _ tapeBase: UnsafePointer<UInt8>, start: Int, _ nameBase: UnsafePointer<UInt8>, length: Int
    ) -> Bool {
        var i = 0
        while length &- i >= 8 {
            // Safety: caller guarantees `start..<(start + length)` and `0..<length` are in bounds.
            let a = unsafe UnsafeRawPointer(tapeBase.advanced(by: start &+ i)).loadUnaligned(as: UInt64.self)
            let b = unsafe UnsafeRawPointer(nameBase.advanced(by: i)).loadUnaligned(as: UInt64.self)
            if a != b { return false }
            i &+= 8
        }
        while i < length {
            if unsafe tapeBase[start &+ i] != nameBase[i] { return false }
            i &+= 1
        }
        return true
    }

    /// Whether the string at `entry` is `name`, as `String` equality has it, compared byte by byte when the string is
    /// plain ASCII.
    func string(at entry: Int, equals name: String) -> Bool {
        let string = entries[entry]
        guard string.isPlainASCII else { return (try? self.string(at: entry)) == name }
        let start = string.offset &+ 1
        let length = string.end &- 1 &- start
        guard name.utf8.count == length else { return false }
        guard length > 0 else { return true }
        var name = name
        return name.withUTF8 { utf8 in
            guard utf8.count == length, let nameBase = utf8.baseAddress else { return false }
            // Safety: `string` came from `scanString`, so `start..<(start + length)` lies within `bytes`;
            // `utf8.count == length` so `0..<length` lies within `utf8`.
            #if compiler(>=6.4)
            return bytes.withUnsafeBufferPointer { tapeBuffer in
                guard let tapeBase = tapeBuffer.baseAddress else { return false }
                return unsafe Self.bytesEqual(tapeBase, start: start, nameBase, length: length)
            }
            #else
            return unsafe bytes.withUnsafeBufferPointer { tapeBuffer in
                guard let tapeBase = tapeBuffer.baseAddress else { return false }
                return unsafe Self.bytesEqual(tapeBase, start: start, nameBase, length: length)
            }
            #endif
        }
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
                try expectTrue(bytes)
                entries.append(JSONTape.Entry(kind: .bool, offset: start, next: entries.count + 1))
            case UInt8(ascii: "f"):
                try expectFalse(bytes)
                entries.append(JSONTape.Entry(kind: .bool, offset: start, next: entries.count + 1))
            case UInt8(ascii: "n"):
                try expectNull(bytes)
                entries.append(JSONTape.Entry(kind: .null, offset: start, next: entries.count + 1))
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                let isInteger = try scanNumber(bytes)
                entries.append(
                    JSONTape.Entry(
                        kind: .number, isPlainASCII: isInteger, offset: start, end: index, next: entries.count + 1))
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
        while true {
            index =
                isPlainASCII
                ? Self.nextNonPlainASCIIStringByte(bytes, from: index)
                : Self.nextStringSpecial(bytes, from: index)
            guard index < bytes.count else { throw fail("unterminated string") }
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                index += 1
                entries.append(
                    JSONTape.Entry(
                        kind: .string, isPlainASCII: isPlainASCII, offset: start, end: index, next: entries.count + 1))
                return
            }
            if byte < 0x20 { throw fail("unescaped control character in string") }
            if byte >= 0x80 {
                isPlainASCII = false
                index += 1
                continue
            }
            // Must be `\\`.
            isPlainASCII = false
            index += 1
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
        }
    }
}

// MARK: - Decoding from the tape

/// Decodes one value of a ``JSONTape``. Scalars are converted, and errors worded, by a ``ValueDecoder`` over the
/// value read from the bytes, so decoding text and decoding the ``JSONValue`` parsed from it agree.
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

    /// A boolean read straight from the bytes.
    func decodeBool() throws -> Bool {
        guard kind == .bool else { throw try valueDecoder().mismatch("a boolean") }
        return tape.bytes[tape.entries[entry].offset] == UInt8(ascii: "t")
    }

    /// A string read straight from the bytes, the most common scalar.
    func decodeString() throws -> String {
        guard kind == .string else { throw try valueDecoder().mismatch("a string") }
        return try tape.string(at: entry)
    }

    /// A number read straight from the bytes as `Double`.
    func decodeDouble() throws -> Double {
        guard kind == .number else { throw try valueDecoder().mismatch("a number") }
        if let value = tape.double(at: entry) { return value }
        return try valueDecoder().decodeDouble()
    }

    /// An integer read straight from the bytes when integer syntax fits in `I`, falling back to `ValueDecoder` for
    /// whole floats (`4.0`, `1e2`), overflows and mismatches.
    func decodeInteger<I: FixedWidthInteger>(_ type: I.Type) throws -> I {
        let e = tape.entries[entry]
        if e.kind == .number, e.isPlainASCII, let int = tape.integer(at: entry), let result = I(exactly: int) {
            return result
        }
        return try valueDecoder().decodeInteger(type)
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if type == JSONValue.self { return try tape.value(at: entry) as! T }
        if type == String.self { return try decodeString() as! T }
        if type == String?.self {
            let value: String? = kind == .null ? nil : try decodeString()
            return value as! T
        }
        return try T(from: self)
    }

    func child(_ entry: Int, in containerNode: LazyCodingPath.Node?, at last: LazyCodingPath.Last) -> TapeDecoder {
        TapeDecoder(
            tape: tape, entry: entry, path: LazyCodingPath(parent: containerNode, last: last), userInfo: userInfo)
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        guard kind == .object else { throw try valueDecoder().mismatch("an object") }
        return KeyedDecodingContainer(TapeKeyedContainer<Key>(decoder: self))
    }

    func unkeyedContainer() throws -> any UnkeyedDecodingContainer {
        guard kind == .array else { throw try valueDecoder().mismatch("an array") }
        return TapeUnkeyedContainer(decoder: self)
    }

    func singleValueContainer() throws -> any SingleValueDecodingContainer {
        TapeSingleValueContainer(decoder: self)
    }
}

private struct TapeKeyedContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let decoder: TapeDecoder
    /// The entry of each member's value by name, for an object too large to search member by member; `nil` for the
    /// others. A repeated name maps to its last value, as in a parsed ``JSONValue``.
    let index: [String: Int]?

    var codingPath: [any CodingKey] { decoder.codingPath }

    init(decoder: TapeDecoder) {
        self.decoder = decoder
        guard decoder.tape.entries[decoder.entry].count > OrderedDictionary<String, JSONValue>.linearSearchLimit else {
            index = nil
            return
        }
        var index: [String: Int] = [:]
        for (name, value) in Self.members(of: decoder) { index[(try? decoder.tape.string(at: name)) ?? ""] = value }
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
        if let index { return index[name] }
        let tape = decoder.tape
        let memberCount = tape.entries[decoder.entry].count
        let firstEntry = decoder.entry &+ 1
        var nameCopy = name
        return nameCopy.withUTF8 { utf8 in
            let nameLength = utf8.count
            // Safety: `bytes` and `utf8` stay valid for the closure; every plain-ASCII entry's slice lies in `bytes`.
            #if compiler(>=6.4)
            return tape.bytes.withUnsafeBufferPointer { tapeBuffer in
                var found: Int?
                var entry = firstEntry
                for _ in 0..<memberCount {
                    let key = tape.entries[entry]
                    if key.isPlainASCII {
                        let start = key.offset &+ 1
                        let length = key.end &- 1 &- start
                        if length == nameLength {
                            if length == 0 {
                                found = entry &+ 1
                            } else if let tapeBase = tapeBuffer.baseAddress, let nameBase = utf8.baseAddress,
                                unsafe JSONTape.bytesEqual(tapeBase, start: start, nameBase, length: length)
                            {
                                found = entry &+ 1
                            }
                        }
                    } else if (try? tape.string(at: entry)) == name {
                        found = entry &+ 1
                    }
                    entry = tape.entries[entry &+ 1].next
                }
                return found
            }
            #else
            return unsafe tape.bytes.withUnsafeBufferPointer { tapeBuffer in
                var found: Int?
                var entry = firstEntry
                for _ in 0..<memberCount {
                    let key = tape.entries[entry]
                    if key.isPlainASCII {
                        let start = key.offset &+ 1
                        let length = key.end &- 1 &- start
                        if length == nameLength {
                            if length == 0 {
                                found = entry &+ 1
                            } else if let tapeBase = tapeBuffer.baseAddress, let nameBase = utf8.baseAddress,
                                unsafe JSONTape.bytesEqual(tapeBase, start: start, nameBase, length: length)
                            {
                                found = entry &+ 1
                            }
                        }
                    } else if (try? tape.string(at: entry)) == name {
                        found = entry &+ 1
                    }
                    entry = tape.entries[entry &+ 1].next
                }
                return found
            }
            #endif
        }
    }

    var allKeys: [Key] {
        var seen: Set<String> = []
        return Self.members(of: decoder).compactMap { member in
            let name = (try? decoder.tape.string(at: member.name)) ?? ""
            guard seen.insert(name).inserted else { return nil }
            return Key(stringValue: name)
        }
    }

    func contains(_ key: Key) -> Bool { valueEntry(key.stringValue) != nil }

    func child(_ key: Key) throws -> TapeDecoder {
        guard let entry = valueEntry(key.stringValue) else {
            throw keyNotFound(key)
        }
        return decoder.child(entry, in: decoder.path.node, at: .key(key))
    }

    private func keyNotFound(_ key: Key) -> DecodingError {
        DecodingError.keyNotFound(
            key,
            .init(codingPath: codingPath, debugDescription: "No value associated with key '\(key.stringValue)'."))
    }

    private func requiredEntry(_ key: Key) throws -> Int {
        guard let entry = valueEntry(key.stringValue) else { throw keyNotFound(key) }
        return entry
    }

    func decodeNil(forKey key: Key) throws -> Bool {
        let entry = try requiredEntry(key)
        return decoder.tape.entries[entry].kind == .null
    }

    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool {
        let entry = try requiredEntry(key)
        let tape = decoder.tape
        if tape.entries[entry].kind == .bool {
            return tape.bytes[tape.entries[entry].offset] == UInt8(ascii: "t")
        }
        return try decoder.child(entry, in: decoder.path.node, at: .key(key)).decodeBool()
    }

    func decode(_ type: String.Type, forKey key: Key) throws -> String {
        let entry = try requiredEntry(key)
        let tape = decoder.tape
        if tape.entries[entry].kind == .string {
            return try tape.string(at: entry)
        }
        return try decoder.child(entry, in: decoder.path.node, at: .key(key)).decodeString()
    }

    func decode(_ type: Double.Type, forKey key: Key) throws -> Double {
        let entry = try requiredEntry(key)
        let tape = decoder.tape
        if tape.entries[entry].kind == .number, let value = tape.double(at: entry) {
            return value
        }
        return try decoder.child(entry, in: decoder.path.node, at: .key(key)).decodeDouble()
    }

    func decode(_ type: Float.Type, forKey key: Key) throws -> Float {
        Float(try decode(Double.self, forKey: key))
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
        let entry = try requiredEntry(key)
        let tape = decoder.tape
        let e = tape.entries[entry]
        if e.kind == .number, e.isPlainASCII, let int = tape.integer(at: entry), let result = I(exactly: int) {
            return result
        }
        return try decoder.child(entry, in: decoder.path.node, at: .key(key)).decodeInteger(type)
    }

    func decodeIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let entry = valueEntry(key.stringValue), decoder.tape.entries[entry].kind != .null else { return nil }
        return try decoder.child(entry, in: decoder.path.node, at: .key(key)).decode(type)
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
        let path = LazyCodingPath(parent: decoder.path.node, last: .key(key))
        guard let entry = valueEntry(key.stringValue) else {
            return ValueDecoder(value: .null, path: path, anyUserInfo: decoder.userInfo)
        }
        return TapeDecoder(tape: decoder.tape, entry: entry, path: path, userInfo: decoder.userInfo)
    }
}

private struct TapeUnkeyedContainer: UnkeyedDecodingContainer {
    let decoder: TapeDecoder
    let count: Int?
    var currentIndex = 0
    /// The entry of the element at `currentIndex`.
    private var currentEntry: Int
    private var cachedNode: LazyCodingPath.Node?
    private var hasCachedNode = false

    init(decoder: TapeDecoder) {
        self.decoder = decoder
        count = decoder.tape.entries[decoder.entry].count
        currentEntry = decoder.entry + 1
    }

    var codingPath: [any CodingKey] { decoder.codingPath }
    var isAtEnd: Bool { currentIndex >= count! }

    private mutating func containerNode() -> LazyCodingPath.Node? {
        if !hasCachedNode {
            cachedNode = decoder.path.node
            hasCachedNode = true
        }
        return cachedNode
    }

    mutating func next() throws -> TapeDecoder {
        guard !isAtEnd else {
            throw DecodingError.valueNotFound(
                Any.self, .init(codingPath: codingPath, debugDescription: "Unkeyed container is at end."))
        }
        let child = decoder.child(currentEntry, in: containerNode(), at: .index(currentIndex))
        currentEntry = decoder.tape.entries[currentEntry].next
        currentIndex += 1
        return child
    }

    private mutating func advance() {
        currentEntry = decoder.tape.entries[currentEntry].next
        currentIndex += 1
    }

    mutating func decodeNil() throws -> Bool {
        guard !isAtEnd, decoder.tape.entries[currentEntry].kind == .null else { return false }
        advance()
        return true
    }

    mutating func decode(_ type: Bool.Type) throws -> Bool {
        let tape = decoder.tape
        if !isAtEnd, tape.entries[currentEntry].kind == .bool {
            let result = tape.bytes[tape.entries[currentEntry].offset] == UInt8(ascii: "t")
            advance()
            return result
        }
        return try next().decodeBool()
    }

    mutating func decode(_ type: String.Type) throws -> String {
        let tape = decoder.tape
        if !isAtEnd, tape.entries[currentEntry].kind == .string {
            let result = try tape.string(at: currentEntry)
            advance()
            return result
        }
        return try next().decodeString()
    }

    mutating func decode(_ type: Double.Type) throws -> Double {
        let tape = decoder.tape
        if !isAtEnd, tape.entries[currentEntry].kind == .number, let result = tape.double(at: currentEntry) {
            advance()
            return result
        }
        return try next().decodeDouble()
    }

    mutating func decode(_ type: Float.Type) throws -> Float { Float(try decode(Double.self)) }
    mutating func decode(_ type: Int.Type) throws -> Int { try integer(type) }
    mutating func decode(_ type: Int8.Type) throws -> Int8 { try integer(type) }
    mutating func decode(_ type: Int16.Type) throws -> Int16 { try integer(type) }
    mutating func decode(_ type: Int32.Type) throws -> Int32 { try integer(type) }
    mutating func decode(_ type: Int64.Type) throws -> Int64 { try integer(type) }
    mutating func decode(_ type: UInt.Type) throws -> UInt { try integer(type) }
    mutating func decode(_ type: UInt8.Type) throws -> UInt8 { try integer(type) }
    mutating func decode(_ type: UInt16.Type) throws -> UInt16 { try integer(type) }
    mutating func decode(_ type: UInt32.Type) throws -> UInt32 { try integer(type) }
    mutating func decode(_ type: UInt64.Type) throws -> UInt64 { try integer(type) }

    private mutating func integer<I: FixedWidthInteger>(_ type: I.Type) throws -> I {
        let tape = decoder.tape
        if !isAtEnd {
            let e = tape.entries[currentEntry]
            if e.kind == .number, e.isPlainASCII, let int = tape.integer(at: currentEntry),
                let result = I(exactly: int)
            {
                advance()
                return result
            }
        }
        return try next().decodeInteger(type)
    }

    mutating func decode<T: Decodable>(_ type: T.Type) throws -> T {
        if !isAtEnd {
            if type == String.self { return try decode(String.self) as! T }
            if type == String?.self {
                let tape = decoder.tape
                let kind = tape.entries[currentEntry].kind
                if kind == .null {
                    advance()
                    let value: String? = nil
                    return value as! T
                }
                if kind == .string {
                    let value: String? = try tape.string(at: currentEntry)
                    advance()
                    return value as! T
                }
            }
        }
        return try next().decode(type)
    }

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
    func decode(_ type: Float.Type) throws -> Float { Float(try decoder.decodeDouble()) }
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
