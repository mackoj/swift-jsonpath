/// A coding key that can represent any string or integer key.
struct JSONCodingKey: CodingKey, Hashable, Sendable {
    var stringValue: String
    var intValue: Int?

    init(_ string: String) {
        stringValue = string
        intValue = nil
    }

    init(stringValue: String) { self.init(stringValue) }

    init(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
    var isASCIILetter: Bool { isASCII && isLetter }
}

extension String {
    func replacingAll(_ target: Character, with replacement: String) -> String {
        var result = ""
        for character in self {
            if character == target { result += replacement } else { result.append(character) }
        }
        return result
    }
}

/// The regular expressions compiled while one query runs. A filter calls `match`, `search` or `=~` once per node,
/// nearly always with the same pattern, and compiling a pattern costs far more than matching it. One cache lives as
/// long as one evaluation, so nothing is shared between queries or threads.
final class RegexCache {
    private struct JaywayKey: Hashable {
        let pattern: String
        let flags: String
    }

    private var iRegexpCompiled: [String: Regex<AnyRegexOutput>?] = [:]
    private var jaywayCompiled: [JaywayKey: Regex<AnyRegexOutput>?] = [:]

    /// The I-Regexp for `pattern`, compiled by `compile` the first time; a pattern that does not compile is remembered
    /// too.
    func iRegexp(_ pattern: String, compile: () -> Regex<AnyRegexOutput>?) -> Regex<AnyRegexOutput>? {
        if let regex = iRegexpCompiled[pattern] { return regex }
        let regex = compile()
        iRegexpCompiled[pattern] = .some(regex)
        return regex
    }

    /// The Jayway regex for `(pattern, flags)`, compiled by `compile` the first time; a pattern that does not compile
    /// is remembered too.
    func jayway(
        pattern: String, flags: String, compile: () -> Regex<AnyRegexOutput>?
    ) -> Regex<AnyRegexOutput>? {
        let key = JaywayKey(pattern: pattern, flags: flags)
        if let regex = jaywayCompiled[key] { return regex }
        let regex = compile()
        jaywayCompiled[key] = .some(regex)
        return regex
    }
}
