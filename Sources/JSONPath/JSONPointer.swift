/// A [JSON Pointer (RFC 6901)](https://www.rfc-editor.org/rfc/rfc6901).
public struct JSONPointer: Hashable, Sendable, CustomStringConvertible, Codable {
    /// The unescaped reference tokens.
    public var tokens: [String]

    public init(tokens: [String]) {
        self.tokens = tokens
    }

    /// Tokens are equal when their code points are, as member names are.
    public static func == (lhs: JSONPointer, rhs: JSONPointer) -> Bool {
        lhs.tokens.elementsEqual(rhs.tokens) { ExactKey($0) == ExactKey($1) }
    }

    /// The pointer that references the whole document (`""`).
    public static let root = JSONPointer(tokens: [])

    public struct ParseError: Error, Hashable, Sendable, CustomStringConvertible {
        public let pointer: String
        public let message: String
        public var description: String { "Invalid JSON Pointer '\(pointer)': \(message)" }
    }

    /// Parses a pointer such as `/paths/~1pets/get`. After a leading `#` (the URI fragment form), the
    /// pointer is percent-decoded first: `#/a%20b` is `/a b` (RFC 6901, section 6).
    ///
    /// - Throws: ``ParseError``, typed (SE-0413).
    public init(_ string: String) throws(ParseError) {
        // By code point, as RFC 6901 is defined: a combining mark after `/` joins it in one `Character`.
        var text = Substring(string).unicodeScalars
        if text.first == "#" {
            guard let decoded = Self.percentDecoded(Substring(text.dropFirst())) else {
                throw ParseError(pointer: string, message: "'%' must be followed by two hex digits, encoding UTF-8")
            }
            text = Substring(decoded).unicodeScalars
        }
        if text.isEmpty {
            tokens = []
            return
        }
        guard text.first == "/" else {
            throw ParseError(pointer: string, message: "a non-empty pointer must start with '/'")
        }
        var tokens: [String] = []
        for rawToken in text.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            var token = ""
            var iterator = rawToken.makeIterator()
            while let scalar = iterator.next() {
                if scalar == "~" {
                    switch iterator.next() {
                    case "0": token.unicodeScalars.append("~")
                    case "1": token.unicodeScalars.append("/")
                    default:
                        throw ParseError(pointer: string, message: "'~' must be followed by '0' or '1'")
                    }
                } else {
                    token.unicodeScalars.append(scalar)
                }
            }
            tokens.append(token)
        }
        self.tokens = tokens
    }

    /// `text` with each `%XX` replaced by its byte, or `nil` when one is malformed or the bytes are not UTF-8.
    private static func percentDecoded(_ text: Substring) -> String? {
        var bytes: [UInt8] = []
        var utf8 = text.utf8.makeIterator()
        while let byte = utf8.next() {
            guard byte == UInt8(ascii: "%") else {
                bytes.append(byte)
                continue
            }
            guard let high = utf8.next().flatMap({ Character(Unicode.Scalar($0)).hexDigitValue }),
                let low = utf8.next().flatMap({ Character(Unicode.Scalar($0)).hexDigitValue })
            else { return nil }
            bytes.append(UInt8(high * 16 + low))
        }
        let decoded = String(decoding: bytes, as: UTF8.self)
        // Decoding replaces what is not UTF-8, so only valid bytes come back unchanged.
        return decoded.utf8.elementsEqual(bytes) ? decoded : nil
    }

    /// The escaped string form, e.g. `/paths/~1pets/get`.
    public var description: String {
        tokens.map { "/" + $0.replacingAll("~", with: "~0").replacingAll("/", with: "~1") }.joined()
    }

    /// Resolves the pointer against a JSON value. Returns `nil` when a token cannot be resolved.
    public func resolve(in value: JSONValue) -> JSONValue? {
        var current = value
        for token in tokens {
            switch current {
            case .object(let object):
                guard let next = object[token] else { return nil }
                current = next
            case .array(let array):
                guard let index = Self.arrayIndex(token), array.indices.contains(index) else { return nil }
                current = array[index]
            default:
                return nil
            }
        }
        return current
    }

    static func arrayIndex(_ token: String) -> Int? {
        guard !token.isEmpty, token.allSatisfy(\.isASCIIDigit) else { return nil }
        if token.count > 1 && token.first == "0" { return nil }
        return Int(token)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        do {
            try self.init(string)
        } catch {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "\(error)")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
