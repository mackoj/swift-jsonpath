extension JSONValue {
    /// An error raised while parsing JSON text.
    public struct ParseError: Error, Hashable, Sendable, CustomStringConvertible {
        public let message: String
        /// The byte offset in the UTF-8 input where the error was detected.
        public let offset: Int
        public var description: String { "Invalid JSON at offset \(offset): \(message)" }
    }

    /// Parses JSON text (RFC 8259), preserving the order of object members.
    ///
    /// Integers that fit in `Int` become ``integer(_:)``, larger ones that fit in `UInt64` ``unsignedInteger(_:)``, and
    /// other numbers ``number(_:)``. One too large for a `Double`, such as `1e400`, is an error.
    /// When an object repeats a member name, the last value wins (at the first position).
    ///
    /// - Throws: ``ParseError``, typed (SE-0413), with the byte offset of the problem.
    public init(parsing text: String) throws(ParseError) {
        var copy = text
        // Safety: `withUTF8` keeps `buffer` valid for the closure, and the `Span` built from it cannot escape it.
        // (`withUTF8` rethrows untyped, hence the `Result`.)
        let result = copy.withUTF8 { buffer in
            Result { () throws(ParseError) in try JSONValue(parsing: unsafe buffer.span) }
        }
        self = try result.get()
    }

    /// Parses UTF-8 encoded JSON text from borrowed bytes, without copying them.
    ///
    /// The primary entry point for bytes: `Span` (SE-0447) bounds-checks every read and cannot outlive the storage it
    /// views. Get one from an `Array` or `Data` with `.span`, or from contiguous storage you already hold.
    ///
    /// - Throws: ``ParseError``, typed (SE-0413), with the byte offset of the problem.
    public init(parsing bytes: Span<UInt8>) throws(ParseError) {
        var parser = JSONTextParser()
        self = try parser.parseDocument(bytes)
    }

    /// Parses UTF-8 encoded JSON text.
    ///
    /// Contiguous collections (`Array`, `ContiguousArray`, `ArraySlice`) are read in place; others are copied once.
    ///
    /// - Throws: ``ParseError``, typed (SE-0413), with the byte offset of the problem.
    public init(parsing bytes: some Collection<UInt8>) throws(ParseError) {
        // Safety: `withContiguousStorageIfAvailable` keeps `buffer` valid for the closure, and the `Span` built from
        // it cannot escape it.
        let parse: (UnsafeBufferPointer<UInt8>) -> Result<JSONValue, ParseError> = { buffer in
            Result { () throws(ParseError) in try JSONValue(parsing: unsafe buffer.span) }
        }
        if let result = bytes.withContiguousStorageIfAvailable(parse) {
            self = try result.get()
        } else {
            try self.init(parsing: Array(bytes))
        }
    }
}

/// A recursive-descent RFC 8259 parser. It reads the bytes through a `Span` passed to every call rather than a stored
/// pointer, so each read is bounds-checked and no unsafe pointer outlives the caller's storage. (A stored `Span` would
/// need a `~Escapable` parser and lifetime annotations, which are still experimental in Swift 6.2.)
struct JSONTextParser {
    var index = 0
    var depth = 0
    static let maximumDepth = 512

    func fail(_ message: String) -> JSONValue.ParseError {
        JSONValue.ParseError(message: message, offset: index)
    }

    /// The bytes in `range` decoded as UTF-8, invalid sequences repaired.
    func string(_ bytes: Span<UInt8>, _ range: Range<Int>) -> String {
        // Safety: the buffer is valid for the closure and only read by `String(decoding:)`, which copies it. Swift 6.4
        // no longer counts `withUnsafeBufferPointer` itself as unsafe, only the use of the buffer.
        #if compiler(>=6.4)
        bytes.extracting(range).withUnsafeBufferPointer { unsafe String(decoding: $0, as: UTF8.self) }
        #else
        unsafe bytes.extracting(range).withUnsafeBufferPointer { unsafe String(decoding: $0, as: UTF8.self) }
        #endif
    }

    mutating func parseDocument(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> JSONValue {
        // Skip a UTF-8 byte order mark.
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF { index = 3 }
        skipWhitespace(bytes)
        let value = try parseValue(bytes)
        skipWhitespace(bytes)
        guard index == bytes.count else { throw fail("unexpected trailing characters") }
        return value
    }

    mutating func skipWhitespace(_ bytes: Span<UInt8>) {
        while index < bytes.count {
            switch bytes[index] {
            case 0x20, 0x09, 0x0A, 0x0D: index += 1
            default: return
            }
        }
    }

    mutating func parseValue(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> JSONValue {
        guard index < bytes.count else { throw fail("unexpected end of input") }
        switch bytes[index] {
        case UInt8(ascii: "{"): return try parseObject(bytes)
        case UInt8(ascii: "["): return try parseArray(bytes)
        case UInt8(ascii: "\""): return .string(try parseString(bytes))
        case UInt8(ascii: "t"): try expectLiteral(bytes, length: 4, "t", "r", "u", "e"); return .bool(true)
        case UInt8(ascii: "f"): try expectLiteral(bytes, length: 5, "a", "l", "s", "e"); return .bool(false)
        case UInt8(ascii: "n"): try expectLiteral(bytes, length: 4, "n", "u", "l", "l"); return .null
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return try parseNumber(bytes)
        default: throw fail("unexpected character")
        }
    }

    /// Moves past `true`, `false` or `null`, `length` bytes whose last four are these letters.
    mutating func expectLiteral(
        _ bytes: Span<UInt8>, length: Int, _ a: Unicode.Scalar, _ b: Unicode.Scalar, _ c: Unicode.Scalar,
        _ d: Unicode.Scalar
    ) throws(JSONValue.ParseError) {
        let end = index + length
        guard end <= bytes.count, bytes[end - 4] == UInt8(ascii: a), bytes[end - 3] == UInt8(ascii: b),
            bytes[end - 2] == UInt8(ascii: c), bytes[end - 1] == UInt8(ascii: d)
        else { throw fail("invalid literal") }
        index = end
    }

    mutating func parseObject(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> JSONValue {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.maximumDepth else { throw fail("nesting too deep") }
        index += 1
        var object = OrderedDictionary<String, JSONValue>()
        skipWhitespace(bytes)
        if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
            index += 1
            return .object(object)
        }
        while true {
            skipWhitespace(bytes)
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { throw fail("expected a member name") }
            let key = try parseString(bytes)
            skipWhitespace(bytes)
            guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { throw fail("expected ':'") }
            index += 1
            skipWhitespace(bytes)
            object[key] = try parseValue(bytes)
            skipWhitespace(bytes)
            guard index < bytes.count else { throw fail("unterminated object") }
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
                continue
            }
            if bytes[index] == UInt8(ascii: "}") {
                index += 1
                return .object(object)
            }
            throw fail("expected ',' or '}'")
        }
    }

    mutating func parseArray(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> JSONValue {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.maximumDepth else { throw fail("nesting too deep") }
        index += 1
        var array: [JSONValue] = []
        skipWhitespace(bytes)
        if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
            index += 1
            return .array(array)
        }
        while true {
            skipWhitespace(bytes)
            array.append(try parseValue(bytes))
            skipWhitespace(bytes)
            guard index < bytes.count else { throw fail("unterminated array") }
            if bytes[index] == UInt8(ascii: ",") {
                index += 1
                continue
            }
            if bytes[index] == UInt8(ascii: "]") {
                index += 1
                return .array(array)
            }
            throw fail("expected ',' or ']'")
        }
    }

    mutating func parseNumber(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> JSONValue {
        let start = index
        let isInteger = try scanNumber(bytes)
        if isInteger, let int: Int = integer(bytes, start..<index) { return .integer(int) }
        if isInteger, let large: UInt64 = integer(bytes, start..<index) { return .unsignedInteger(large) }
        let text = string(bytes, start..<index)
        guard let double = Double(text) else { throw fail("invalid number") }
        return .number(double)
    }

    /// Moves past the number at `index`, checking its syntax and that a `Double` can hold it; whether it has
    /// neither fraction nor exponent.
    mutating func scanNumber(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> Bool {
        let start = index
        var isInteger = true
        var exponentDigits = 0
        if bytes[index] == UInt8(ascii: "-") { index += 1 }
        guard index < bytes.count, isDigit(bytes[index]) else { throw fail("invalid number") }
        if bytes[index] == UInt8(ascii: "0") {
            index += 1
            if index < bytes.count, isDigit(bytes[index]) { throw fail("leading zeros are not allowed") }
        } else {
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            isInteger = false
            index += 1
            guard index < bytes.count, isDigit(bytes[index]) else { throw fail("invalid fraction") }
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
            isInteger = false
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                index += 1
            }
            guard index < bytes.count, isDigit(bytes[index]) else { throw fail("invalid exponent") }
            let digits = index
            while index < bytes.count, isDigit(bytes[index]) { index += 1 }
            exponentDigits = index - digits
        }
        // At most 200 digits and an exponent of at most 99 stay below 1e300, so nearly every number skips the conversion.
        if exponentDigits > 2 || index - start > 200, Double(string(bytes, start..<index))?.isFinite == false {
            index = start
            throw fail("number too large for a Double")
        }
        return isInteger
    }

    /// The integer in `range`, an optional `-` and digits, or `nil` when it does not fit in `I`. Read from the
    /// bytes, without making a `String` first; a negative number is built downward so `I.min` fits.
    func integer<I: FixedWidthInteger>(_ bytes: Span<UInt8>, _ range: Range<Int>) -> I? {
        let negative = bytes[range.lowerBound] == UInt8(ascii: "-")
        var value: I = 0
        for index in (negative ? range.lowerBound + 1 : range.lowerBound)..<range.upperBound {
            let digit = I(truncatingIfNeeded: bytes[index] &- UInt8(ascii: "0"))
            let (shifted, overflowed) = value.multipliedReportingOverflow(by: 10)
            let (next, overflowedAgain) =
                negative ? shifted.subtractingReportingOverflow(digit) : shifted.addingReportingOverflow(digit)
            if overflowed || overflowedAgain { return nil }
            value = next
        }
        return value
    }

    func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }

    /// Moves past the bytes of a string that need no attention, 16 at a time, up to the first that does: a
    /// quote, a backslash, a control character or, with `stopsAtNonASCII`, a byte of a longer scalar. It can stop early,
    /// at the last 15 bytes of the document.
    mutating func skipPlainBytes(_ bytes: Span<UInt8>, stopsAtNonASCII: Bool = false) {
        let quote = SIMD16<UInt8>(repeating: UInt8(ascii: "\""))
        let backslash = SIMD16<UInt8>(repeating: UInt8(ascii: "\\"))
        let space = SIMD16<UInt8>(repeating: 0x20)
        let highBits: UInt64 = stopsAtNonASCII ? 0x8080_8080_8080_8080 : 0
        while bytes.count - index >= 16 {
            let chunk = bytes.bytes.load(fromByteOffset: index, as: SIMD16<UInt8>.self)
            let special = (chunk .< space) .| (chunk .== quote) .| (chunk .== backslash)
            // Two words to test rather than `any(special)`, which goes lane by lane and is slower than no SIMD at all.
            let found = bitCast(SIMD16<UInt8>().replacing(with: .max, where: special), to: SIMD2<UInt64>.self)
            let words = bitCast(chunk, to: SIMD2<UInt64>.self)
            for half in 0..<2 {
                let marked = (found[half] | (words[half] & highBits)).littleEndian
                if marked != 0 {
                    index &+= half &* 8 &+ marked.trailingZeroBitCount / 8
                    return
                }
            }
            index &+= 16
        }
    }

    /// A string without escapes is decoded once from its bytes. With escapes, the unescaped UTF-8 is gathered in
    /// a buffer and decoded once, rather than appended scalar by scalar.
    mutating func parseString(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> String {
        index += 1  // opening quote
        var hasEscapes = false
        var unescaped: [UInt8] = []
        var runStart = index
        func flushRun(_ end: Int) {
            // Safety: the buffer is valid for the closure and only copied from (see `string(_:_:)` on the `#if`).
            #if compiler(>=6.4)
            bytes.extracting(runStart..<end).withUnsafeBufferPointer { unsafe unescaped.append(contentsOf: $0) }
            #else
            unsafe bytes.extracting(runStart..<end).withUnsafeBufferPointer {
                unsafe unescaped.append(contentsOf: $0)
            }
            #endif
        }
        skipPlainBytes(bytes)
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                defer { index += 1 }
                guard hasEscapes else {
                    return string(bytes, runStart..<index)
                }
                flushRun(index)
                return String(decoding: unescaped, as: UTF8.self)
            }
            if byte < 0x20 { throw fail("unescaped control character in string") }
            if byte == UInt8(ascii: "\\") {
                hasEscapes = true
                flushRun(index)
                index += 1
                guard index < bytes.count else { throw fail("unterminated escape") }
                let escaped = bytes[index]
                index += 1
                switch escaped {
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): unescaped.append(escaped)
                case UInt8(ascii: "b"): unescaped.append(0x08)
                case UInt8(ascii: "f"): unescaped.append(0x0C)
                case UInt8(ascii: "n"): unescaped.append(0x0A)
                case UInt8(ascii: "r"): unescaped.append(0x0D)
                case UInt8(ascii: "t"): unescaped.append(0x09)
                case UInt8(ascii: "u"):
                    let high = try parseHex4(bytes)
                    if (0xD800...0xDBFF).contains(high) {
                        guard index + 1 < bytes.count, bytes[index] == UInt8(ascii: "\\"),
                            bytes[index + 1] == UInt8(ascii: "u")
                        else { throw fail("unpaired surrogate") }
                        index += 2
                        let low = try parseHex4(bytes)
                        guard (0xDC00...0xDFFF).contains(low) else { throw fail("invalid low surrogate") }
                        let value = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
                        unescaped.append(contentsOf: UTF8.encode(Unicode.Scalar(value)!)!)
                    } else if (0xDC00...0xDFFF).contains(high) {
                        throw fail("unpaired surrogate")
                    } else {
                        unescaped.append(contentsOf: UTF8.encode(Unicode.Scalar(high)!)!)
                    }
                default:
                    throw fail("invalid escape sequence")
                }
                runStart = index
                skipPlainBytes(bytes)
                continue
            }
            index += 1
        }
        throw fail("unterminated string")
    }

    mutating func parseHex4(_ bytes: Span<UInt8>) throws(JSONValue.ParseError) -> UInt32 {
        guard index + 4 <= bytes.count else { throw fail("invalid unicode escape") }
        var value: UInt32 = 0
        for _ in 0..<4 {
            let byte = bytes[index]
            let digit: UInt32
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): digit = UInt32(byte - UInt8(ascii: "0"))
            case UInt8(ascii: "a")...UInt8(ascii: "f"): digit = UInt32(byte - UInt8(ascii: "a") + 10)
            case UInt8(ascii: "A")...UInt8(ascii: "F"): digit = UInt32(byte - UInt8(ascii: "A") + 10)
            default: throw fail("invalid unicode escape")
            }
            value = value * 16 + digit
            index += 1
        }
        return value
    }
}
