import Foundation
@testable import JSONPath
import Testing

@Suite("Fast paths and edge cases")
struct FastPathTests {
    // MARK: - SIMD16 string scanning boundaries

    @Test func parsesAndTapeDecodesPlainASCIIStringsAcrossSIMDBoundaries() throws {
        // Given plain ASCII strings of every length 0...64, both standalone and inside an object
        for length in 0...64 {
            let content = String((0..<length).map { Character(Unicode.Scalar(UInt8(ascii: "a") + UInt8($0 % 26))) })
            let json = "\"\(content)\""

            // When parsed into JSONValue and decoded straight from text
            let parsed = try JSONValue(parsing: json)
            let decoded = try JSONValueDecoder().decode(String.self, parsing: json)

            // Then both produce the exact string
            #expect(parsed == .string(content), "length \(length)")
            #expect(decoded == content, "length \(length)")
        }
    }

    @Test func handlesSpecialBytesAtEverySIMDLaneBoundary() throws {
        // Given escapes, quotes, printable boundary bytes (0x20, 0x7F) and multi-byte UTF-8 at exact lane offsets
        let lanes = [0, 1, 7, 8, 9, 14, 15, 16, 17, 31, 32, 33]
        for lane in lanes {
            let prefix = String(repeating: "x", count: lane)
            let cases: [(raw: String, expected: String)] = [
                ("\"\(prefix)\\n\(prefix)\"", "\(prefix)\n\(prefix)"),
                ("\"\(prefix)\\\"\(prefix)\\\\tail\"", "\(prefix)\"\(prefix)\\tail"),
                ("\"\(prefix)\\u00e9\\ud83d\\ude80\(prefix)\"", "\(prefix)é🚀\(prefix)"),
                ("\"\(prefix) \u{7F}\(prefix)\"", "\(prefix) \u{7F}\(prefix)"),
                ("\"\(prefix)é\(prefix)\"", "\(prefix)é\(prefix)"),
                ("\"\(prefix)日本\(prefix)\\t\(prefix)\"", "\(prefix)日本\(prefix)\t\(prefix)"),
                ("\"\(prefix)🚀\(prefix)\"", "\(prefix)🚀\(prefix)"),
            ]
            for (raw, expected) in cases {
                // When parsed and tape-decoded
                let parsed = try JSONValue(parsing: raw)
                let decoded = try JSONValueDecoder().decode(String.self, parsing: raw)

                // Then both match expected
                #expect(parsed == .string(expected), "lane \(lane): \(raw)")
                #expect(decoded == expected, "lane \(lane): \(raw)")
            }
        }
    }

    @Test func repairsInvalidUTF8BytesAtSIMDBoundaries() throws {
        // Given invalid UTF-8 bytes at lanes 0, 15, 16, 17 with and without trailing escapes
        for lane in [0, 7, 8, 15, 16, 17, 31, 32] {
            let prefix = Array(repeating: UInt8(ascii: "a"), count: lane)
            let plainBytes: [UInt8] = [0x22] + prefix + [0xFF] + prefix + [0x22]
            let escapedBytes: [UInt8] =
                [0x22] + prefix + [0xC3, UInt8(ascii: "\\"), UInt8(ascii: "n"), 0x80] + prefix + [0x22]

            let expectedPlain = String(repeating: "a", count: lane) + "\u{FFFD}" + String(repeating: "a", count: lane)
            let expectedEscaped =
                String(repeating: "a", count: lane) + "\u{FFFD}\n\u{FFFD}" + String(repeating: "a", count: lane)

            #expect(try JSONValue(parsing: plainBytes) == .string(expectedPlain))
            #expect(try JSONValueDecoder().decode(String.self, parsing: plainBytes) == expectedPlain)
            #expect(try JSONValue(parsing: escapedBytes) == .string(expectedEscaped))
            #expect(try JSONValueDecoder().decode(String.self, parsing: escapedBytes) == expectedEscaped)
        }
    }

    @Test func rejectsControlCharsAndUnterminatedStringsAtExactOffsets() throws {
        // Given control characters (< 0x20) at every SIMD boundary lane, both before and after non-ASCII bytes
        let lanes = [0, 1, 7, 8, 15, 16, 17, 31, 32, 33]
        for lane in lanes {
            for control: UInt8 in [0x00, 0x09, 0x0A, 0x1F] {
                let bytes: [UInt8] =
                    [0x22] + Array(repeating: UInt8(ascii: "a"), count: lane) + [control]
                    + Array(repeating: UInt8(ascii: "b"), count: 20) + [0x22]
                let expectedOffset = 1 + lane

                var domError: JSONValue.ParseError?
                do { _ = try JSONValue(parsing: bytes) } catch { domError = error }
                let tapeError = try #require(throws: DecodingError.self) {
                    try JSONValueDecoder().decode(String.self, parsing: bytes)
                }

                #expect(domError?.message == "unescaped control character in string")
                #expect(domError?.offset == expectedOffset)
                guard case .dataCorrupted(let ctx) = tapeError else {
                    Issue.record("expected dataCorrupted")
                    continue
                }
                #expect(ctx.underlyingError as? JSONValue.ParseError == domError)
            }

            // Control char placed >16 bytes after a non-ASCII byte (exercises post-UTF-8 SIMD scan in scanString)
            let utf8ThenControl: [UInt8] =
                [0x22, 0xC3, 0xA9] + Array(repeating: UInt8(ascii: "z"), count: lane) + [0x01, 0x22]
            var domError: JSONValue.ParseError?
            do { _ = try JSONValue(parsing: utf8ThenControl) } catch { domError = error }
            let tapeError = try #require(throws: DecodingError.self) {
                try JSONValueDecoder().decode(String.self, parsing: utf8ThenControl)
            }
            #expect(domError?.offset == 3 + lane)
            if case .dataCorrupted(let ctx) = tapeError {
                #expect(ctx.underlyingError as? JSONValue.ParseError == domError)
            } else {
                Issue.record("expected dataCorrupted")
            }

            // Unterminated string at every boundary length
            let unterminated = "\"" + String(repeating: "k", count: lane)
            var unterminatedDomError: JSONValue.ParseError?
            do { _ = try JSONValue(parsing: unterminated) } catch { unterminatedDomError = error }
            let unterminatedTapeError = try #require(throws: DecodingError.self) {
                try JSONValueDecoder().decode(String.self, parsing: unterminated)
            }
            #expect(unterminatedDomError?.message == "unterminated string")
            #expect(unterminatedDomError?.offset == 1 + lane)
            if case .dataCorrupted(let ctx) = unterminatedTapeError {
                #expect(ctx.underlyingError as? JSONValue.ParseError == unterminatedDomError)
            } else {
                Issue.record("expected dataCorrupted")
            }
        }
    }

    // MARK: - Direct literal matching

    @Test func validatesTrueFalseNullLiteralsAndExactErrorOffsets() throws {
        // Given valid literals at end of input and inside containers
        #expect(try JSONValue(parsing: "true") == .bool(true))
        #expect(try JSONValue(parsing: "false") == .bool(false))
        #expect(try JSONValue(parsing: "null") == .null)
        #expect(try JSONValueDecoder().decode([Bool?].self, parsing: "[true,false,null]") == [true, false, nil])

        // Given truncated and single-byte-corrupted literals at every position
        let badLiterals = [
            "t", "tr", "tru", "txue", "trxe", "trux",
            "f", "fa", "fal", "fals", "fxalse", "faxse", "falxe", "falsx",
            "n", "nu", "nul", "nxll", "nuxl", "nulx",
        ]
        for bad in badLiterals {
            let wrapped = "[\(bad)]"
            var domError: JSONValue.ParseError?
            do { _ = try JSONValue(parsing: wrapped) } catch { domError = error }
            let tapeError = try #require(throws: DecodingError.self) {
                try JSONValueDecoder().decode(JSONValue.self, parsing: wrapped)
            }

            #expect(domError?.message == "invalid literal", "\(bad)")
            #expect(domError?.offset == 1, "\(bad)")
            if case .dataCorrupted(let ctx) = tapeError {
                #expect(ctx.underlyingError as? JSONValue.ParseError == domError, "\(bad)")
            } else {
                Issue.record("expected dataCorrupted for \(bad)")
            }
        }
    }

    // MARK: - Tape key matching, scalar decoding, and lazy coding paths

    @Test func matchesTapeKeysAcrossWordBoundariesAndUnicode() throws {
        // Given keys of lengths 0..33 including same-length near-misses differing at start, byte 7, byte 8, and end
        for length in [0, 1, 7, 8, 9, 15, 16, 17, 24, 31, 32] {
            let key = String(repeating: "a", count: length)
            var bytes = Array(key.utf8)
            var jsonParts: [String] = []
            if length > 0 {
                // Near-miss differing at first byte
                bytes[0] = UInt8(ascii: "z")
                jsonParts.append("\"\(String(decoding: bytes, as: UTF8.self))\": 10")
                bytes[0] = UInt8(ascii: "a")
                // Near-miss differing at last byte
                bytes[length - 1] = UInt8(ascii: "y")
                jsonParts.append("\"\(String(decoding: bytes, as: UTF8.self))\": 20")
                bytes[length - 1] = UInt8(ascii: "a")
                if length > 8 {
                    // Near-miss differing at byte 8 (second UInt64 word)
                    bytes[8] = UInt8(ascii: "q")
                    jsonParts.append("\"\(String(decoding: bytes, as: UTF8.self))\": 30")
                    bytes[8] = UInt8(ascii: "a")
                }
            }
            jsonParts.append("\"\(key)\": 42")
            let json = "{\(jsonParts.joined(separator: ","))}"

            struct Probe: Decodable {
                let expectedKey: String
                let value: Int
                init(from decoder: any Decoder) throws {
                    let container = try decoder.container(keyedBy: JSONCodingKey.self)
                    expectedKey = container.allKeys.last?.stringValue ?? ""
                    value = try container.decode(Int.self, forKey: JSONCodingKey(expectedKey))
                }
            }

            let tape = try JSONTape(bytes: Array(json.utf8))
            let targetEntry = tape.entries.count - 2  // key entry before final value `42`
            #expect(tape.string(at: targetEntry, equals: key))
            if length > 0 {
                #expect(!tape.string(at: targetEntry, equals: String(repeating: "b", count: length)))
            }
            let decoded = try JSONValueDecoder().decode(Probe.self, parsing: json)
            #expect(decoded.expectedKey == key)
            #expect(decoded.value == 42)
        }
    }

    @Test func tapeDecodesAllScalarKindsAndReportsExactCodingPaths() throws {
        // Given a structure exercising direct Bool/Int/Double/String/Optional-String tape decoding and error paths
        struct Payload: Codable, Equatable {
            var flagT: Bool
            var flagF: Bool
            var minInt: Int
            var maxInt: Int
            var wholeFloatAsInt: Int
            var dbl: Double
            var flt: Float
            var u8: UInt8
            var optStrings: [String?]
        }

        let json = """
            {"flagT": true, "flagF": false, "minInt": \(Int.min), "maxInt": \(Int.max), \
            "wholeFloatAsInt": 4.0, "dbl": -12.5, "flt": 1.25, "u8": 255, "optStrings": ["x", null, "é"]}
            """

        // When decoded directly from text and via JSONValue
        let direct = try JSONValueDecoder().decode(Payload.self, parsing: json)
        let viaDOM = try JSONValueDecoder().decode(Payload.self, from: JSONValue(parsing: json))

        // Then both agree bit-for-bit
        #expect(direct == viaDOM)
        #expect(direct.minInt == Int.min)
        #expect(direct.maxInt == Int.max)
        #expect(direct.wholeFloatAsInt == 4)
        #expect(direct.optStrings == ["x", nil, "é"])

        // Deeply nested codingPath reporting through LazyCodingPath for tape decoding
        struct Leaf: Decodable { let count: Int }
        struct Branch: Decodable { let leaves: [Leaf] }
        let badNested = #"{"branches": [{"leaves": [{"count": 1}, {"count": "bad"}]}]}"#
        struct Root: Decodable { let branches: [Branch] }
        let err = try #require(throws: DecodingError.self) {
            try JSONValueDecoder().decode(Root.self, parsing: badNested)
        }
        guard case .typeMismatch(_, let ctx) = err else {
            Issue.record("expected typeMismatch, got \(err)")
            return
        }
        #expect(
            ctx.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue } == [
                "branches", "0", "leaves", "1", "count",
            ])
    }

    // MARK: - Code-point member lookup vs Unicode canonical equivalence

    @Test(arguments: JSONPath.Dialect.allCases)
    func asciiMemberFastPathRejectsCanonicallyEquivalentNonASCIIKeys(dialect: JSONPath.Dialect) throws {
        // Given the 3 non-ASCII Unicode scalars canonically equivalent to ASCII: U+037E (';'), U+1FEF ('`'), U+212A ('K')
        // plus precomposed vs decomposed 'ü'
        let document: JSONValue = [
            "\u{037E}": "greek-question",
            "\u{1FEF}": "greek-varia",
            "\u{212A}": "kelvin",
            "u\u{0308}": "decomposed",
            "n1": ["\u{212A}": "inner-kelvin"],
            "n2": ["K": "inner-ascii-K"],
        ]

        // When queried by ASCII counterparts and by exact Unicode scalars, both direct and via deep scan
        #expect(try JSONPath("$[';']", dialect: dialect).values(in: document) == [])
        #expect(try JSONPath("$['`']", dialect: dialect).values(in: document) == [])
        #expect(try JSONPath("$['K']", dialect: dialect).values(in: document) == [])
        #expect(try JSONPath("$['\u{212A}']", dialect: dialect).values(in: document) == ["kelvin"])
        #expect(try JSONPath("$['ü']", dialect: dialect).values(in: document) == [])
        #expect(try JSONPath("$['u\u{0308}']", dialect: dialect).values(in: document) == ["decomposed"])
        #expect(try JSONPath("$..['K']", dialect: dialect).values(in: document) == ["inner-ascii-K"])
        #expect(try JSONPath("$..['\u{212A}']", dialect: dialect).values(in: document) == ["kelvin", "inner-kelvin"])
    }

    // MARK: - Stride-based slice indices edge cases

    @Test func sliceIndicesHandleBoundariesAndExtremeStepsWithoutOverflow() {
        // RFC 9535 slices
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 0, start: nil, end: nil, step: 1)) == [])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 0, start: nil, end: nil, step: -1)) == [])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 0, end: 5, step: 0)) == [])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 3, end: 3, step: 1)) == [])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 4, end: 1, step: 1)) == [])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 1, end: 4, step: -1)) == [])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: -100, end: 100, step: 2)) == [0, 2, 4])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 100, end: -100, step: -2)) == [4, 2, 0])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 1, end: 5, step: Int.max)) == [1])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: 3, end: 0, step: Int.min)) == [3])
        #expect(Array(RFC9535Evaluator.sliceIndices(count: 5, start: Int.min, end: Int.max, step: Int.max)) == [0])

        // Jayway slices
        #expect(Array(JaywayEvaluator.sliceIndices(count: 0, start: nil, end: nil, step: 1)) == [])
        #expect(Array(JaywayEvaluator.sliceIndices(count: 0, start: nil, end: nil, step: -1)) == [])
        #expect(Array(JaywayEvaluator.sliceIndices(count: 5, start: 0, end: 5, step: 0)) == [0, 1, 2, 3, 4])
        #expect(Array(JaywayEvaluator.sliceIndices(count: 5, start: 1, end: 5, step: Int.max)) == [1])
        #expect(Array(JaywayEvaluator.sliceIndices(count: 5, start: 3, end: 0, step: Int.min)) == [3])
        #expect(Array(JaywayEvaluator.sliceIndices(count: 5, start: 4, end: nil, step: -2)) == [4, 2, 0])
    }

    // MARK: - Evaluator fast paths: singular queries, short-circuit exists, ping-pong buffers, deep scan, regex cache

    @Test func rfc9535SingularExistsFunctionsAndPingPongSegments() throws {
        // Given a multi-level document with varying shapes, empty branches, and repeated regex patterns
        let document: JSONValue = [
            "groups": [
                [
                    "name": "alpha",
                    "items": [
                        ["id": 1, "tags": ["x", "y"], "score": 9.5],
                        ["id": 2, "tags": [], "score": 4.0],
                    ],
                ],
                [
                    "name": "beta",
                    "items": [
                        ["id": 3, "score": 12.0],
                        ["id": 4, "tags": ["z"], "score": 7.5],
                    ],
                ],
                [
                    "name": "empty",
                    "items": [],
                ],
            ]
        ]

        // Singular direct walk vs multi-segment ping-pong (0, 1, 2, 4, 5 segments)
        #expect(try JSONPath("$").values(in: document) == [document])
        #expect(try JSONPath("$.groups[1].items[0].id").values(in: document) == [3])
        #expect(try JSONPath("$.groups[1].items[99].id").values(in: document) == [])
        #expect(try JSONPath("$.groups[*].items[*].tags[*]").values(in: document) == ["x", "y", "z"])
        #expect(
            try JSONPath("$.groups[*].items[*].tags[*]").paths(in: document).map(\.description) == [
                "$['groups'][0]['items'][0]['tags'][0]",
                "$['groups'][0]['items'][0]['tags'][1]",
                "$['groups'][1]['items'][1]['tags'][0]",
            ])
        // Empty intermediate segment followed by further segments
        #expect(try JSONPath("$.missing[*].items[*].id").values(in: document) == [])

        // Short-circuit exists (nested filter, descendant, negated)
        #expect(
            try JSONPath("$.groups[?@.items[?@.tags[?@ == 'z']]].name").values(in: document) == ["beta"])
        #expect(
            try JSONPath("$.groups[?!@.items[?@.tags]].name").values(in: document) == ["empty"])
        #expect(
            try JSONPath("$.groups[?@..tags].name").values(in: document) == ["alpha", "beta"])

        // Zero-allocation count(), length(), value(), match(), search() and invalid regex cache hits
        #expect(
            try JSONPath("$.groups[?count(@.items[?@.score > 5]) == 2].name").values(in: document) == ["beta"])
        #expect(
            try JSONPath("$.groups[?length(@.name) == 4].name").values(in: document) == ["beta"])
        #expect(
            try JSONPath("$.groups[?value(@.items[*].id) == 3].name").values(in: document) == [])
        #expect(
            try JSONPath("$.groups[?value(@.items[?@.score > 9].id) == 1].name").values(in: document) == ["alpha"])
        #expect(
            try JSONPath("$.groups[?match(@.name, '[a-z]{4}')].name").values(in: document) == ["beta"])
        #expect(
            try JSONPath("$.groups[?search(@.name, 'ph')].name").values(in: document) == ["alpha"])
        // Invalid I-Regexp remembered in cache across multiple nodes without crashing
        #expect(
            try JSONPath("$.groups[?match(@.name, '[invalid')].name").values(in: document) == [])
    }

    @Test func jaywayDeepScanMixedSelectorsExistsAndLazyValues() throws {
        // Given a nested document with objects, arrays, and primitives
        let document: JSONValue = [
            "a": 1,
            "b": "2",
            "list": [
                ["a": 10, "b": "fiction", "vals": [1, 2], "nums": [10, 20]],
                ["a": 10.0, "b": "reference", "vals": [], "nums": []],
                ["a": " 10 ", "b": "\u{00A0}10\u{00A0}", "vals": [3], "nums": [30]],
                5,
                "plain",
            ],
        ]

        // Hoisted ScanTarget: single name, multi-name, multi-index, wildcard, slice, filter (including primitive leaves)
        #expect(try JSONPath("$..a", dialect: .jayway).values(in: document) == [1, 10, 10.0, " 10 "])
        #expect(
            try JSONPath("$..['a','b']", dialect: .jayway).values(in: document) == [
                1, "2", 10, "fiction", 10.0, "reference", " 10 ", "\u{00A0}10\u{00A0}",
            ])
        #expect(
            try JSONPath("$..[0,1]", dialect: .jayway).values(in: document).count == 8)
        #expect(
            try JSONPath("$..[?(@ == 5)]", dialect: .jayway).values(in: document) == [5])

        // Lazy JaywayValue comparisons: numeric string with ASCII/Unicode whitespace, strict equality, regex on int vs double
        #expect(
            try JSONPath("$.list[?(@.a == 10)]", dialect: .jayway).values(in: document).count == 3)
        #expect(
            try JSONPath("$.list[?(@.b == 10)]", dialect: .jayway).values(in: document).count == 1)
        #expect(
            try JSONPath("$.list[?(@.a === 10)]", dialect: .jayway).values(in: document).count == 2)
        #expect(
            try JSONPath("$.list[?(@.b == 'fiction')]", dialect: .jayway).values(in: document).count == 1)
        #expect(
            try JSONPath("$.list[?(@.b < 'g')]", dialect: .jayway).values(in: document).count == 1)
        #expect(
            try JSONPath("$.list[?(@.a =~ /^10$/)]", dialect: .jayway).values(in: document).count == 1)
        #expect(
            try JSONPath("$.list[?(@.a =~ /^10\\.0$/)]", dialect: .jayway).values(in: document).count == 1)
        #expect(
            try JSONPath("$.list[?(@.vals size 2)]", dialect: .jayway).values(in: document).count == 1)
        #expect(
            try JSONPath("$.list[?(@.vals.length() > 0)]", dialect: .jayway).values(in: document).count == 2)

        // Short-circuit exists vs function-throwing exists
        #expect(
            try JSONPath("$.list[?(@.vals[*])]", dialect: .jayway).values(in: document).count == 2)
        // Indefinite query with a throwing function on a later element must still evaluate exists as false
        let withEmptyGroup: JSONValue = [
            ["groups": [[1, 2], []]],
            ["groups": [[1, 2], [3, 4]]],
        ]
        #expect(
            try JSONPath("$[?(@.groups[*].avg())]", dialect: .jayway).values(in: withEmptyGroup).count == 1)
    }

    @Test func jaywayDefiniteValuePropagatesFunctionErrorsInFilterAndPathFunctions() throws {
        // Given a document where `.avg()` throws on an empty array
        let document: JSONValue = [
            "empty": [],
            "items": [1, 2],
            "arr": [["empty": []]],
        ]

        // When used inside Jayway filter logical functions (`match`, `search`), errors stay `.error` under `!` and `||`
        #expect(try JSONPath("$.arr[?(!(match(@.empty.avg(), '.*')))]", dialect: .jayway).values(in: document) == [])
        #expect(
            try JSONPath("$.arr[?(match(@.empty.avg(), '.*') || 1 == 1)]", dialect: .jayway).values(in: document) == [])
        #expect(try JSONPath("$.arr[?(!(search(@.empty.avg(), '.*')))]", dialect: .jayway).values(in: document) == [])

        // When used as a path-function argument through `value()` or `length()`, the underlying EvaluationError propagates
        for expr in ["$.items.append(value($.empty.avg()))", "$.items.append(length($.empty.avg()))"] {
            let path = try JSONPath(expr, dialect: .jayway)
            do {
                _ = try path.values(in: document)
                Issue.record("expected EvaluationError for \(expr)")
            } catch {
                #expect(
                    error.message == "Aggregation function attempted to calculate value using empty array", "\(expr)")
            }
        }
    }

    @Test func jaywayRFCFunctionsPropagateErrorsForNonWellTypedArguments() throws {
        // Given a document where `@.empty.avg()` throws and `unknownFunc()` is undefined
        let document: JSONValue = [
            ["a": "abc", "num": 42, "empty": []],
            ["a": "def", "num": 7, "empty": []],
        ]

        // Filter three-valued logic: errors in non-query or extra arguments must stay `.error` under `!` and `||`
        let mustSelectNothing = [
            "$[?(!(count(unknownFunc())))]",
            "$[?(count(unknownFunc()) || 1 == 1)]",
            "$[?(!(value(unknownFunc())))]",
            "$[?(value(unknownFunc()) || 1 == 1)]",
            "$[?(!(match(@.a, \"xyz\", @.empty.avg())))]",
            "$[?(match(@.a, \"xyz\", @.empty.avg()) || 1 == 1)]",
            "$[?(!(search(@.a, \"xyz\", @.empty.avg())))]",
            "$[?(search(@.a, \"xyz\", @.empty.avg()) || 1 == 1)]",
            "$[?(!(match(@.empty.avg())))]",
            "$[?(length(@.a, @.empty.avg()) == 3)]",
            "$[?(!(length(@.missing, @.empty.avg()) == 3))]",
            "$[?(count(@.a, @.empty.avg()) == 1)]",
            "$[?(value(@.a, @.empty.avg()) == \"abc\")]",
        ]
        for expr in mustSelectNothing {
            #expect(try JSONPath(expr, dialect: .jayway).values(in: document) == [], "\(expr)")
        }

        // Non-throwing non-well-typed calls still preserve regular false/value outcomes
        #expect(try JSONPath("$[?(!(count(1)))]", dialect: .jayway).values(in: document).count == 2)
        #expect(try JSONPath("$[?(!(match(@.a)))]", dialect: .jayway).values(in: document).count == 2)
        #expect(try JSONPath("$[?(length(@.a, 99) == 3)]", dialect: .jayway).values(in: document).count == 2)

        // Path-function arguments propagate the exact underlying EvaluationError in left-to-right order
        let pathDoc: JSONValue = ["empty": [], "items": [1, 2]]
        let expectedErrors: [(expr: String, message: String)] = [
            (
                "$.items.append(count($.items, $.empty.avg()))",
                "Aggregation function attempted to calculate value using empty array",
            ),
            (
                "$.items.append(count(unknownFunc()))",
                "Function 'unknownFunc' does not return a value",
            ),
            (
                "$.items.append(value(unknownFunc()))",
                "Function 'unknownFunc' does not return a value",
            ),
            (
                "$.items.append(length($.missing, $.empty.avg()))",
                "Aggregation function attempted to calculate value using empty array",
            ),
            (
                "$.items.append(value($.missing, $.empty.avg()))",
                "Aggregation function attempted to calculate value using empty array",
            ),
            (
                "$.items.append(count(1, $.empty.avg()))",
                "Aggregation function attempted to calculate value using empty array",
            ),
            (
                "$.items.append(count($.empty.avg(), unknownFunc()))",
                "Aggregation function attempted to calculate value using empty array",
            ),
            (
                "$.items.append(unknownFunc($.empty.avg()))",
                "Aggregation function attempted to calculate value using empty array",
            ),
        ]
        for (expr, expectedMessage) in expectedErrors {
            let path = try JSONPath(expr, dialect: .jayway)
            do {
                _ = try path.values(in: pathDoc)
                Issue.record("expected EvaluationError for \(expr)")
            } catch {
                #expect(error.message == expectedMessage, "\(expr)")
            }
        }
    }

    @Test func regexCacheSeparatesDialectsFlagsAndCachesInvalidPatterns() {
        // Given a fresh RegexCache
        let cache = RegexCache()
        var iRegexpCompiles = 0
        var jaywayCaseSensitiveCompiles = 0
        var jaywayCaseInsensitiveCompiles = 0
        var invalidCompiles = 0

        // When compiling valid and invalid patterns multiple times
        for _ in 0..<3 {
            let r1 = cache.iRegexp("a.*b") {
                iRegexpCompiles += 1
                return IRegexp.compile("a.*b")
            }
            let r2 = cache.jayway(pattern: "a.*b", flags: "") {
                jaywayCaseSensitiveCompiles += 1
                return JaywayRegex.compile("a.*b", flags: "")
            }
            let r3 = cache.jayway(pattern: "a.*b", flags: "i") {
                jaywayCaseInsensitiveCompiles += 1
                return JaywayRegex.compile("a.*b", flags: "i")
            }
            let bad = cache.iRegexp("[unterminated") {
                invalidCompiles += 1
                return IRegexp.compile("[unterminated")
            }
            #expect(r1 != nil)
            #expect(r2 != nil)
            #expect(r3 != nil)
            #expect(bad == nil)
        }

        // Then each distinct (dialect, pattern, flags) key compiled exactly once, including invalid patterns
        #expect(iRegexpCompiles == 1)
        #expect(jaywayCaseSensitiveCompiles == 1)
        #expect(jaywayCaseInsensitiveCompiles == 1)
        #expect(invalidCompiles == 1)
    }
}
