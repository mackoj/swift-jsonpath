import JSONPath
import Testing

/// Expressions made of random pieces, in both Dialects: each one evaluates or throws, and none crashes the process.
/// The seeds are fixed, so a crash repeats: run that seed alone and print `expression` to see the cause.
@Suite("Fuzzing")
struct FuzzTests {
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private static let numbers = [
        "0", "-0", "1", "-1", "1.5", "1e300", "1e-300", "9223372036854775807", "-9223372036854775808",
        "18446744073709551615",
    ]
    private static let operators = [
        "==", "!=", "<", ">=", "=~", "in", "nin", "contains", "size", "empty", "subsetof", "anyof", "noneof", "all",
        "type",
    ]
    private static let functions = [
        "length()", "avg()", "sum()", "min()", "max()", "stddev()", "keys()", "first()", "last()", "size()",
        "index(-1)", "index(-9223372036854775808)", "index(9223372036854775807)", "concat(1)", "append(1)",
    ]
    private static let values = [
        "@", "@.a", "$.b", "true", "null", "'a'", "'.*'", "'[a-'", "/a.*/i", "[1,2]", #"{"a":1}"#, "length(@)",
        "count(@.*)", "match(@, 'a')", "value(@..a)", "é", "e\u{301}", #"'\ud800'"#,
    ]
    private static let pieces =
        numbers + operators + functions + values + [
            "$", ".", "..", "*", "[", "]", "(", ")", "?", "[?", "[?(", ",", ":", "::", "!", "&&", "||", " ", "\\", "'",
            "\"", "\u{0}", "~",
        ]
    /// `N` stands for a number, `O` an operator, `F` a function and `V` a value or a number.
    private static let shapes = [
        "$[N]", "$..[N,N]", "$[N:N:N]", "$[::N]", "$[?(@ O V)]", "$[?(V O @.a)]", "$..[?(@.a O V)]", "$[?@[N] == V]",
        "$.F", "$..F", "$.a.F", "$[?V && V]",
    ]
    private static let documents: [JSONValue] = [
        [1, 2.5, "a", nil, [], [:], [1, 2, 3], ["a": [1, 2]], ["a": "x", "é": 1, "e\u{301}": 2]],
        ["a": [1, .unsignedInteger(.max), .integer(.min), .number(1e300)], "b": ["a": ["b": 1]]],
        "a", nil,
    ]

    @Test(arguments: 1...8 as ClosedRange<UInt64>)
    func noExpressionCrashes(seed: UInt64) {
        var generator = Generator(state: seed)
        var evaluated = 0
        for round in 0..<1000 {
            var expression = ""
            if round.isMultiple(of: 4) {
                expression = "$"
                for _ in 0..<Int.random(in: 1...8, using: &generator) {
                    expression += Self.pieces.randomElement(using: &generator)!
                }
            } else {
                for character in Self.shapes.randomElement(using: &generator)! {
                    switch character {
                    case "N": expression += Self.numbers.randomElement(using: &generator)!
                    case "O": expression += Self.operators.randomElement(using: &generator)!
                    case "F": expression += Self.functions.randomElement(using: &generator)!
                    case "V": expression += (Self.values + Self.numbers).randomElement(using: &generator)!
                    default: expression.append(character)
                    }
                }
            }
            for dialect in JSONPath.Dialect.allCases {
                _ = JSONPath.tokens(in: expression, dialect: dialect)
                guard let path = try? JSONPath(expression, dialect: dialect) else { continue }
                evaluated += 1
                for document in Self.documents {
                    _ = try? path.nodes(in: document)
                    var changed = document
                    _ = try? changed.map(path) { Bool.random(using: &generator) ? .replace($0) : .remove }
                }
            }
        }
        #expect(evaluated > 100)
    }
}
