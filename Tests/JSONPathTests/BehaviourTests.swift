import JSONPath
import Testing

/// The behaviours the README's "Behaviour" section documents, one test per paragraph.
@Suite("Documented behaviour")
struct BehaviourTests {
    static let document: JSONValue = [
        "b": ["x": 1, "a": [10, 20]],
        "a": nil,
        "c": [["a": 1], ["a": 2]],
    ]

    @Test(arguments: JSONPath.Dialect.allCases)
    func resultsComeInDocumentOrder(dialect: JSONPath.Dialect) throws {
        // A descendant segment lists a node's children, then descends into each child in turn (RFC 9535 §2.5.2.2)
        #expect(
            try JSONPath("$..*", dialect: dialect).values(in: Self.document) == [
                ["x": 1, "a": [10, 20]], nil, [["a": 1], ["a": 2]], 1, [10, 20], 10, 20, ["a": 1], ["a": 2], 1, 2,
            ])
        #expect(
            try JSONPath("$..a", dialect: dialect).paths(in: Self.document) == [
                ["a"], ["b", "a"], ["c", 0, "a"], ["c", 1, "a"],
            ])
        // A union lists its selectors' results in the order the selectors are written
        #expect(try JSONPath("$.c[1,0].a", dialect: dialect).values(in: Self.document) == [2, 1])
    }

    @Test(arguments: JSONPath.Dialect.allCases)
    func aMissingMemberIsNotNull(dialect: JSONPath.Dialect) throws {
        #expect(try JSONPath("$.a", dialect: dialect).values(in: Self.document) == [nil])
        #expect(try JSONPath("$.missing", dialect: dialect).values(in: Self.document) == [])
        #expect(Self.document["a"] == .some(.null))
        #expect(Self.document["missing"] == .none)
        #expect(try JSONPointer("/a").resolve(in: Self.document) == .some(.null))
        #expect(try JSONPointer("/missing").resolve(in: Self.document) == .none)
    }

    @Test func aDuplicateKeyKeepsTheLastValueAtTheFirstPosition() throws {
        let value = try JSONValue(parsing: #"{"k": 1, "z": 0, "k": 2}"#)
        #expect(value.objectValue?.keys == ["k", "z"])
        #expect(value["k"] == 2)
        #expect(value.jsonString == #"{"k":2,"z":0}"#)
    }

    @Test func numbersKeepIntegersExactAndPrintWholeDoublesWithoutAFraction() throws {
        // Integers that fit in `Int` stay exact, beyond 2^53 too
        #expect(try JSONValue(parsing: "9007199254740993") == .integer(9_007_199_254_740_993))
        // ... and so do larger ones that fit in `UInt64`
        #expect(try JSONValue(parsing: "12345678901234567890") == .unsignedInteger(12_345_678_901_234_567_890))
        // Anything else is a `Double`: a fraction, an exponent, or an integer too large for `UInt64`
        #expect(try JSONValue(parsing: "1.0") == .number(1))
        #expect(try JSONValue(parsing: "1e2") == .number(100))
        // ... which keeps 53 bits of precision
        #expect(try JSONValue(parsing: "18446744073709551616") == .number(18_446_744_073_709_551_616))
        // A whole `Double` prints without a fraction, so `1.0` prints as `1`
        #expect(try JSONValue(parsing: "1.0").jsonString == "1")
        #expect(try JSONValue(parsing: "0.1").jsonString == "0.1")
        // `==` compares cases, filters and `intValue` compare numbers by value
        #expect(JSONValue.integer(1) != JSONValue.number(1))
        #expect(JSONValue.number(1).intValue == 1)
        #expect(try JSONPath("$[?@ == 1]").values(in: [1, 1.0, "1"]) == [1, 1.0])
    }

    @Test func overlappingMatchesChangeTheDescendantFirstSoTheAncestorWins() throws {
        var value: JSONValue = ["a": ["a": 1, "b": 2]]
        #expect(try value.replace(JSONPath("$..a"), with: "X") == 2)
        #expect(value == ["a": "X"])

        var visited: [JSONValue] = []
        value = ["a": ["a": 1, "b": 2]]
        try value.map(JSONPath("$..*")) { node in
            visited.append(node)
            return .replace(node)
        }
        #expect(visited == [2, 1, ["a": 1, "b": 2]])
    }

    @Test func eachLocationChangesOnceHighestIndexFirst() throws {
        var value: JSONValue = [0, 1, 2, 3, 4]
        #expect(try value.remove(JSONPath("$[0,2,4,2]")) == 3)
        #expect(value == [1, 3])
    }

    @Test func aThrowingTransformKeepsTheChangesBeforeIt() throws {
        struct Stop: Error {}
        var value: JSONValue = [1, 2, 3]
        #expect(throws: Stop.self) {
            try value.map(JSONPath("$[*]")) { node in
                if node == 2 { throw Stop() }
                return .replace(.integer(node.intValue! * 10))
            }
        }
        #expect(value == [1, 2, 30])
    }

    @Test func evaluationAndMutationThrowTypedErrors() throws {
        // Given a valid path that fails at evaluation, and a pointer past the end of an array
        let average = try JSONPath("$.a.avg()", dialect: .jayway)
        let pastTheEnd = try JSONPointer("/5")
        var array: JSONValue = [1]

        // When / Then: `error` is the library's own type, no cast needed
        do {
            _ = try average.values(in: ["a": []])
            Issue.record("expected an evaluation error")
        } catch {
            #expect(error.message == "Aggregation function attempted to calculate value using empty array")
        }
        do {
            try array.set(0, at: pastTheEnd)
            Issue.record("expected a mutation error")
        } catch {
            #expect(error.message == "'5' is not a valid array index in /5")
        }
    }

    /// Text from a user can't exhaust the stack: brackets, parentheses and functions nest at most 32 deep.
    @Test(arguments: [
        (JSONPath.Dialect.rfc9535, "[?@", "]"), (.rfc9535, "[?(@", ")]"), (.rfc9535, "[?length(@", ")==1]"),
        (.jayway, "[?(@", ")]"), (.jayway, "[?length(@", ")==1]"), (.jayway, ".concat($", ")"),
    ])
    func aPathNestedTooDeeplyFailsToParse(dialect: JSONPath.Dialect, open: String, close: String) throws {
        // Given a path nested far deeper than any thread's stack allows
        let path = "$" + String(repeating: open, count: 100_000) + String(repeating: close, count: 100_000)

        // Then parsing it throws instead of crashing
        let error = #expect(throws: JSONPath.ParseError.self) { try JSONPath(path, dialect: dialect) }
        #expect(error?.message == "Nesting too deep")
    }

    @Test(arguments: JSONPath.Dialect.allCases)
    func parenthesesNestUpToTheLimit(dialect: JSONPath.Dialect) throws {
        func path(_ depth: Int) -> String {
            "$[?" + String(repeating: "(", count: depth) + "@.a" + String(repeating: ")", count: depth) + "]"
        }
        // The brackets are the first of the 32 levels
        #expect(try JSONPath(path(31), dialect: dialect).values(in: [["a": 1], ["b": 1]]) == [["a": 1]])
        #expect(throws: JSONPath.ParseError.self) { try JSONPath(path(32), dialect: dialect) }
    }

    /// Evaluating a path doesn't recurse per segment, so a long one can't exhaust the stack either.
    @Test(arguments: ["[?(@.a)]", "..[?(@.a)]", ".sum(1, $.a)"])
    func aPathOfManySegmentsEvaluates(segment: String) throws {
        let path = try JSONPath("$" + String(repeating: segment, count: 20_000), dialect: .jayway)
        #expect(try path.values(in: ["a": 1]).count == 1)
    }

    /// RFC 6901, section 6: a fragment is percent-decoded before it is read as a pointer.
    @Test func aPointerFragmentIsPercentDecoded() throws {
        #expect(try JSONPointer("#/a%20b/caf%C3%A9/%7E1").tokens == ["a b", "café", "/"])
        #expect(try JSONPointer("#/a%2fb").tokens == ["a", "b"])
        #expect(try JSONPointer("/a%20b").tokens == ["a%20b"])
        for malformed in ["#/%", "#/%2", "#/%zz", "#/%+1", "#/%FF"] {
            #expect(throws: JSONPointer.ParseError.self) { try JSONPointer(malformed) }
        }
    }

    /// A combining mark after `/` or `~` joins it in one `Character`, but RFC 6901 is defined on code points.
    @Test func aPointerIsReadByCodePoint() throws {
        #expect(try JSONPointer("/a/\u{301}b").tokens == ["a", "\u{301}b"])
        #expect(try JSONPointer("#/a%2F%CC%81b").tokens == ["a", "\u{301}b"])
        #expect(try JSONPointer("/\u{301}").tokens == ["\u{301}"])
        #expect(try JSONPointer("/~1\u{301}").tokens == ["/\u{301}"])
        #expect(JSONPointer(tokens: ["a/\u{301}", "~\u{301}"]).description == "/a~1\u{301}/~0\u{301}")
    }

    /// Each level used to be parsed twice, as a plain argument and then as a logical expression, so 30 of them took
    /// minutes.
    @Test(.timeLimit(.minutes(1)), arguments: JSONPath.Dialect.allCases)
    func nestedFunctionsParseInLinearTime(dialect: JSONPath.Dialect) throws {
        let unclosed = "$[?" + String(repeating: "length(", count: 30)
        #expect(throws: JSONPath.ParseError.self) { try JSONPath(unclosed, dialect: dialect) }
        let compared =
            "$[?" + String(repeating: "length(", count: 30) + "@.a" + String(repeating: ")==1", count: 30) + "]"
        _ = try? JSONPath(compared, dialect: dialect)  // ill-typed in RFC 9535, accepted by Jayway
    }
}
