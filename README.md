# swift-jsonpath

[![CI](https://github.com/mackoj/swift-jsonpath/actions/workflows/ci.yml/badge.svg)](https://github.com/mackoj/swift-jsonpath/actions/workflows/ci.yml)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fmackoj%2Fswift-jsonpath%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/mackoj/swift-jsonpath)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fmackoj%2Fswift-jsonpath%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/mackoj/swift-jsonpath)

**[Website](https://mackoj.github.io/swift-jsonpath/)** ·
**[API reference](https://swiftpackageindex.com/mackoj/swift-jsonpath/documentation/jsonpath)**

A complete JSONPath implementation in pure Swift — no Foundation, no dependencies — supporting both
the IETF standard and the widely deployed Jayway dialect, with JSON Pointer (RFC 6901) alongside it.

- **RFC 9535** ([JSONPath: Query Expressions for JSON](https://www.rfc-editor.org/rfc/rfc9535)):
  strict grammar, well-typedness checks, the `length` `count` `match` `search` `value` functions with
  I-Regexp. Passes **all 715 cases** of the official
  [JSONPath Compliance Test Suite](https://github.com/jsonpath-standard/jsonpath-compliance-test-suite).
- **Jayway** (the dialect of [Jayway JsonPath](https://github.com/json-path/JsonPath), SMJJSONPath and
  [Sextant](https://github.com/KittyMac/Sextant)): `[?(...)]` filters, loose comparisons, the Jayway
  operators (`=~`, `in`, `nin`, `contains`, `size`, `empty`, `anyof`, …) and path functions
  (`.length()`, `.avg()`, `.concat()`, …). Passes Sextant's **complete test suite**, ported to
  swift-testing, and agrees with Sextant on every input of a differential run except where Sextant
  is buggy.
- **RFC 6901** ([JSON Pointer](https://www.rfc-editor.org/rfc/rfc6901)): `JSONPointer` parses,
  escapes (`~0`, `~1`) and resolves pointers, accepts the URI fragment form (`#/a/b`), converts from
  a query's normalized paths, and sets values, appending to an array with `-`.
- Token ranges for **syntax colouring**, in both dialects.
- Normalized paths, and **mutations** driven by paths: replace, remove, map, set by JSON Pointer.
- `JSONValue`: an order-preserving JSON model with a strict RFC 8259 **parser**, a pretty printer
  and an order-preserving **Codable** bridge (`JSONValueDecoder` / `JSONValueEncoder`).
- Swift 6.2+, strict concurrency and strict memory safety, typed parse errors, everything `Sendable`.
  Linux, macOS 13+, iOS 16+, tvOS 16+, watchOS 9+, visionOS 1+. On Linux it links nothing but the
  standard library and libm.

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/mackoj/swift-jsonpath.git", from: "0.1.0"),
],
targets: [
    .target(name: "MyTool", dependencies: [.product(name: "JSONPath", package: "swift-jsonpath")]),
]
```

## Usage

```swift
import JSONPath

let document = try JSONValue(parsing: """
    {"store": {"book": [
      {"category": "reference", "author": "Nigel Rees", "title": "Sayings of the Century", "price": 8.95},
      {"category": "fiction", "author": "Herman Melville", "title": "Moby Dick", "isbn": "0-553-21311-3", "price": 8.99},
      {"category": "fiction", "author": "J. R. R. Tolkien", "title": "The Lord of the Rings", "price": 22.99}
    ], "bicycle": {"color": "red", "price": 19.95}}}
    """)

let cheap = try JSONPath("$.store.book[?@.price < 10].title")
try cheap.values(in: document)         // ["Sayings of the Century", "Moby Dick"]
try cheap.paths(in: document)          // [$['store']['book'][0]['title'], $['store']['book'][1]['title']]
try cheap.nodes(in: document)          // locations + values
try document.query("$..price")         // [8.95, 8.99, 22.99, 19.95]

try JSONPath("$.store.book[?match(@.author, '.*Tolkien')].title").values(in: document)
try JSONPath("$.store.book[?count(@.isbn) > 0].title").values(in: document)
```

### Parsing bytes

`JSONValue(parsing:)` reads a `String`, a `Span<UInt8>` or any collection of UTF-8 bytes. Reach for
the `Span` form with bytes you already hold: it parses them in place, every read bounds-checked,
without copying them. Parse errors are typed: a `catch` gets a `JSONValue.ParseError` with the byte
offset, and `JSONPath(_:)` and `JSONPointer(_:)` likewise throw their own `ParseError`.

```swift
let bytes = Array(#"{"id": 7, "tags": ["a", "b"]}"#.utf8)
do {
    let value = try JSONValue(parsing: bytes.span)   // `Array.span`: macOS 26, iOS 26 and later
    value["id"]                                       // 7
} catch {
    print(error.offset, error.message)                // `error` is a JSONValue.ParseError
}
```

### Jayway dialect

```swift
let fiction = try JSONPath("store.book[?(@.category == 'fiction' && @.price > 10)].title", dialect: .jayway)
let pattern = try JSONPath("$..book[?(@.author =~ /.*REES/i)].price", dialect: .jayway)
let count   = try JSONPath("$.store.book.length()", dialect: .jayway)          // [3]
let inList  = try JSONPath("$.store.book[?(@.category in ['fiction'])]", dialect: .jayway)
```

| Feature | `.rfc9535` | `.jayway` |
|---|---|---|
| Names, wildcards, indices, slices, unions, descendants | ✓ | ✓ |
| Filters | `[?expr]`; on objects, tests the members | `[?(expr)]` / `[?expr]`; on objects, tests the object itself |
| Comparisons | strict and typed | loose (`'1' == 1`), plus `===` / `!==` |
| Functions in filters | `length` `count` `match` `search` `value` | same |
| Jayway operators | – | `=~ /re/flags`, `in`, `nin`, `contains`, `all`, `size`, `empty`, `subsetof`, `anyof`, `noneof`, `type`, `exists` |
| Path functions | – | `length()` `size()` `avg()` `sum()` `min()` `max()` `stddev()` `concat()` `append()` `keys()` `first()` `last()` `index(n)` |
| Implicit root (`store.book`) | – | ✓ |
| Slice step `0` | selects nothing | treated as `1` |
| Relation on a missing path | false | error (the filter fails) |

When the text could be in either dialect (a search field, say), `JSONPath(anyDialect:)` picks one.
RFC 9535 wins whenever it parses the text, even where Jayway would too and select differently;
Jayway is tried only when RFC 9535 rejects it. `dialect` tells which one won, and text neither
parses throws the RFC 9535 `ParseError`.

```swift
try JSONPath(anyDialect: "$.store.book[?@.price < 10]").dialect    // .rfc9535
try JSONPath(anyDialect: "$.store.book.length()").dialect          // .jayway
```

### JSON Pointer

`JSONPointer` implements [RFC 6901](https://www.rfc-editor.org/rfc/rfc6901): it addresses one value
by its location, where a JSONPath query selects any number of values.

```swift
let title = try JSONPointer("/store/book/0/title")
title.resolve(in: document)                     // "Sayings of the Century"
title.tokens                                    // ["store", "book", "0", "title"]
try JSONPointer("#/store/bicycle")              // the URI fragment form is accepted
try JSONPointer("/a~1b/m~0n").tokens            // ["a/b", "m~n"]: `~1` is "/", `~0` is "~"
JSONPointer(tokens: ["a/b", "m~n"]).description // "/a~1b/m~0n"
try JSONPointer("/store/missing").resolve(in: document)  // nil

// From a query's results to pointers
try JSONPath("$..price").paths(in: document).map(\.jsonPointer.description)
// ["/store/book/0/price", "/store/book/1/price", "/store/book/2/price", "/store/bicycle/price"]

// Setting a value: missing object members are created, and `-` appends to an array
var copy = document
try copy.set("red", at: JSONPointer("/store/bicycle/color"))
try copy.set(["title": "Dune", "price": 9.99], at: JSONPointer("/store/book/-"))
```

`JSONPointer("store")` throws a `JSONPointer.ParseError`: a non-empty pointer starts with `/`.
`JSONPointer` is `Codable` as its string form.

### Mutations

```swift
var copy = document
try copy.replace(JSONPath("$..price"), with: 0)
try copy.remove(JSONPath("$.store.bicycle"))
try copy.map(JSONPath("$..title")) { .string($0.stringValue!.uppercased()) }   // return nil to remove
try copy.set("new", at: JSONPointer("/store/book/0/tag"))
try copy.set(1, at: NormalizedPath(["store", "book", 0, "price"]))
```

### Codable

```swift
struct Book: Codable { let title: String; let price: Double }
let books = try JSONValueDecoder().decode(Book.self, from: JSONPath("$.store.book[*]").values(in: document))
let value = try JSONValue(encoding: books)        // keeps key order
print(value.jsonString(prettyPrinted: true))
```

### swift-serialization (experimental)

[swift-serialization](https://github.com/swiftlang/swift-serialization) is the successor to Codable: conformances
come from macros, errors are typed, and coders are generic rather than existential. The `JSONPathSerialization` module
bridges it and `JSONValue`. It is an experiment behind the `Serialization` trait, off by default: without the trait,
swift-jsonpath still has no dependencies.

swift-serialization needs Swift 6.4 and OS 27 on Apple platforms, and a manifest cannot see which traits are on, so
`SWIFT_SERIALIZATION=1` declares the dependency, raises the floor to OS 27 and turns the trait on:
`SWIFT_SERIALIZATION=1 swift test`. From another package, build with `SWIFT_SERIALIZATION=1` too, enable the trait and
add both libraries:

```swift
.package(url: "https://github.com/mackoj/swift-jsonpath.git", from: "0.1.0", traits: ["Serialization"]),
.package(url: "https://github.com/swiftlang/swift-serialization.git", .upToNextMinor(from: "0.0.1")),
// in the target:
.product(name: "JSONPathSerialization", package: "swift-jsonpath"),
.product(name: "NewCodable", package: "swift-serialization"),
```

```swift
import JSONPathSerialization
import NewCodable

@CommonCodable
struct Price { let title: String; let price: Double }
let prices = try CommonJSONValueDecoder().decode(Price.self, from: JSONPath("$.store.book[*]").values(in: document))
let value = try CommonJSONValueEncoder().encode(prices[0])     // keeps member order

// JSONValue is CommonCodable: swift-serialization's JSON coders read and write it.
let parsed = try NewJSONDecoder().decode(JSONValue.self, from: Array(#"{"a": [1, 2.5]}"#.utf8).span.bytes)
```

`CommonJSONValueDecoder` and `CommonJSONValueEncoder` read and write what `JSONValueDecoder` and `JSONValueEncoder`
do, with `CodingError`s that carry the coding path; one difference comes from the macros, which write a `nil`
property as `null` where synthesized Codable leaves the key out. On the 1.4 MB store of `Benchmarks/`,
`CommonJSONValueDecoder` decodes the books 39% faster than `JSONValueDecoder`, and `NewJSONDecoder` decodes the whole
store from text to typed values 5× faster than parsing a `JSONValue` and decoding it; `SWIFT_SERIALIZATION=1 swift
package --package-path Benchmarks benchmark` runs the comparison.

### Validation and errors

```swift
JSONPath.validate("$.store[?@.price <]")       // a description of the error, or nil when valid

do {
    _ = try JSONPath("$.a[", dialect: .rfc9535)
} catch {                                       // `error` is a JSONPath.ParseError: typed throws
    print(error.message, error.position)
}
```

`JSONPath.EvaluationError` is thrown for valid paths that fail at evaluation time, such as a Jayway
`avg()` over an empty array.

### Syntax colouring

`JSONPath.tokens(in:dialect:)` splits an expression into runs (root, names, strings, numbers,
operators, function names, brackets, …) with their ranges in the text, for an editor to colour.
It follows the dialect's lexical rules but never rejects text: what it doesn't recognise is a
`.plain` run, so it works on an expression that is still being typed. Validity still comes from
`JSONPath(_:dialect:)`.

```swift
let query = "$[?@.price < 10].title"
for token in JSONPath.tokens(in: query) {
    print(token.kind, query[token.range])    // root $, bracket [, punctuation ?, current @, …
}
```

## Tests

```sh
swift test
```

- `Tests/JSONPathTests/ComplianceTestSuite.swift` runs the JSONPath Compliance Test Suite
  (`Fixtures/cts.json`, BSD-2-Clause).
- `Tests/JSONPathTests/Sextant/` is the test suite of [Sextant](https://github.com/KittyMac/Sextant)
  (MIT, © 2021 Rocco Bowling; derived from Jayway JsonPath via SMJJSONPath), ported to swift-testing.
  Most files are a mechanical translation of the original assertions. Tests that exercise
  Sextant-only APIs (tuples, `Decodable` coercion, in-place `JsonElement` mutation, internal compiler
  types) are adapted to the equivalent `JSONValue` / `JSONPath` APIs, and every adaptation is
  commented where it happens.
- `swift test --package-path Architecture` (macOS) checks the [architecture rules](docs/architecture-rules.md):
  the mechanical part of `CODING_STANDARDS.md` and `CONSTRAINTS.md`, written with
  [swift-llm-check](https://github.com/mackoj/swift-llm-check). CI runs them on macOS.
- Set `SEXTANT_ORACLE_LOG=/path/to/file.jsonl` to record every (document, path) pair the Sextant
  tests evaluate, for differential testing against Sextant itself.

## Benchmarks

Benchmarks live in `Benchmarks/`, a separate package on
[package-benchmark](https://github.com/ordo-one/package-benchmark) (see
[Swift.org's introduction](https://www.swift.org/blog/benchmarks/)), so the library never depends on it. They parse and
print JSON, parse paths in both Dialects, run queries on a generated 1.4 MB document and on the compliance suite,
resolve JSON Pointers, mutate, and decode and encode with Codable, measuring wall clock, CPU, allocations, retains and
peak memory. They need macOS 15 and jemalloc (`brew install jemalloc`).

```sh
swift package --package-path Benchmarks benchmark
# Compare a change against main:
git switch main && swift package --package-path Benchmarks --allow-writing-to-package-directory benchmark baseline update main
git switch - && swift package --package-path Benchmarks benchmark baseline compare main
# Profile one benchmark with Instruments' Time Profiler and print its hottest functions:
Benchmarks/scripts/profile.sh 'Query RFC 9535, descendants, large'
```

## License

MIT. See [LICENSE](LICENSE). Test fixtures keep their own licenses, as noted above.
