# swift-jsonpath

[![CI](https://github.com/mackoj/swift-jsonpath/actions/workflows/ci.yml/badge.svg)](https://github.com/mackoj/swift-jsonpath/actions/workflows/ci.yml)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fmackoj%2Fswift-jsonpath%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/mackoj/swift-jsonpath)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fmackoj%2Fswift-jsonpath%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/mackoj/swift-jsonpath)

**[Website](https://mackoj.github.io/swift-jsonpath/)** ·
**[API reference](https://swiftpackageindex.com/mackoj/swift-jsonpath/documentation/jsonpath)** ·
**[Cheat sheet](CHEATSHEET.md)**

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
  escapes (`~0`, `~1`) and resolves pointers, accepts the URI fragment form, percent-decoded
  (`#/a%20b`), converts from a query's normalized paths, and sets values, appending to an array with `-`.
- Token ranges for **syntax colouring**, in both dialects.
- Normalized paths, and **mutations** driven by paths: replace, remove, map, set by JSON Pointer.
- `JSONValue`: an order-preserving JSON model with a strict RFC 8259 **parser**, a pretty printer
  and an order-preserving **Codable** bridge (`JSONValueDecoder` / `JSONValueEncoder`).
- Swift 6.4+, strict concurrency and strict memory safety, typed errors, everything `Sendable`.
  Linux, macOS 13+, iOS 16+, tvOS 16+, watchOS 9+, visionOS 1+. On Linux it links nothing but the
  Swift standard library.

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/mackoj/swift-jsonpath.git", from: "1.2.0"),
],
targets: [
    .target(name: "MyTool", dependencies: [.product(name: "JSONPath", package: "swift-jsonpath")]),
]
```

1.2 changed some of the 1.0 API, before anyone else depended on it (see [Migrating from 1.1](#migrating-from-11)). From
1.2 on, a later 1.x release adds to the API without breaking it.

### Migrating from 1.1

- **`map(_:_:)` returns a `JSONValue.Change`**: `.replace(value)` where the closure returned `value`, and `.remove` where it
  returned `nil`. `condition ? value : nil` used to write `null`.
- **`JSONValue` has a new case**, `.unsignedInteger(UInt64)`, for integers above `Int.max`, which were a rounded
  `.number`. A `switch` over every case needs it, and one with a `default` still compiles but no longer sees these as
  `.number`: read `doubleValue` where any number will do.
- **Names compare by code point**, as RFC 9535 and RFC 8259 ask: `"é"` written as one code point or as two is two
  members, in objects, paths, pointers and `Codable` keys. They used to merge, and the last value won.
- **`JSONPath.ParseError`'s `description`** ends with the position. `message` is unchanged.

### Migrating from 0.x

- **Swift 6.4** (Xcode 27) is now the minimum; platform minimums are unchanged.
- **Errors are typed.** Parsing, evaluating and `set(_:at:)` each throw one error type (table in
  [Validation and errors](#validation-and-errors)), so `catch let error as JSONPath.ParseError` warns
  that the cast always succeeds: write `catch { error.message }`. A `do` block that both compiles and
  evaluates a path catches `any Error`; compile first to keep the types apart.
- **A smaller API.** Conveniences that repeated the core API are gone, each with a one-line
  replacement (the full table is in [CHANGELOG.md](CHANGELOG.md#removed)):

| 0.x | 1.0 |
|---|---|
| `JSONPath.validate(text)` | `try JSONPath(text)`, then the `ParseError`'s `message` and `position` |
| `path.firstValue(in: doc)`, `path.matches(doc)` | `try path.values(in: doc).first`, `!(try path.values(in: doc)).isEmpty` |
| `doc.query("$.a")` | `try JSONPath("$.a").values(in: doc)` |
| `doc.forEach(path) { … }` | `for value in try path.values(in: doc) { … }` |
| `JSONValue(encoding: x)`, `doc.decode(as: T.self)` | `JSONValueEncoder().encode(x)`, `JSONValueDecoder().decode(T.self, from: doc)` |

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
try JSONPath("$..price").values(in: document)   // [8.95, 8.99, 22.99, 19.95]

try JSONPath("$.store.book[?match(@.author, '.*Tolkien')].title").values(in: document)
try JSONPath("$.store.book[?count(@.isbn) > 0].title").values(in: document)
```

### Parsing and printing bytes

`JSONValue(parsing:)` reads a `String`, a `Span<UInt8>` or any collection of UTF-8 bytes. Reach for
the `Span` form with bytes you already hold: it parses them in place, every read bounds-checked,
without copying them. Parse errors are typed: a `catch` gets a `JSONValue.ParseError` with the byte
offset, and `JSONPath(_:)` and `JSONPointer(_:)` likewise throw their own `ParseError`. The other way,
`jsonBytes(prettyPrinted:sortedKeys:)` prints the UTF-8 bytes of the text `jsonString` would hold, for a file or a
socket.

```swift
let bytes = Array(#"{"id": 7, "tags": ["a", "b"]}"#.utf8)
do {
    let value = try JSONValue(parsing: bytes.span)   // `Array.span`: macOS 26, iOS 26 and later
    value["id"]                                       // 7
    value.jsonBytes()                                 // Array(#"{"id":7,"tags":["a","b"]}"#.utf8)
} catch {
    print(error.offset, error.message)                // `error` is a JSONValue.ParseError
}
```

With Foundation, `Data` is a collection of bytes: pass it as it is, and make one from the printed bytes.

```swift
let value = try JSONValue(parsing: data)              // a file or a response body
let output = Data(value.jsonBytes())
```

### Putting a value in a query

Text from a user or a file can end the string it is put in and change what the query selects. Interpolate
`JSONValue.string(_:)`, which prints as a quoted and escaped literal, and add no quotes of your own. It works in both
dialects, for a compared value and for a member name.

```swift
let title = "Moby Dick"                               // typed by a user
try JSONPath("$.store.book[?@.title == \(JSONValue.string(title))].price")   // not '\(title)'
try JSONPath("$.store[\(JSONValue.string(name))]")    // a member whose name you were given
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

The `jayway` dialect follows Jayway JsonPath as Sextant's tests capture it. Where it differs from
Java Jayway:

- Results are always a list: `values(in:)` returns `[JSONValue]` even for a definite path, as Java
  Jayway does with `Option.ALWAYS_RETURN_LIST`. There are no `Configuration` options.
- A missing member selects nothing instead of throwing `PathNotFoundException`.
- Regular expressions are Swift `Regex`es: the `i`, `m`, `s` and `x` flags apply and `d`, `u` and `U`
  are accepted and ignored.
- Text after a complete path, such as the `]` in `$.a]`, is an error rather than ignored.
- `[?]` placeholders for `Filter` objects are not supported: write the filter in the path.
- Mutations are `replace`, `remove`, `map` and `set`; there is no `put`, `add` or `renameKey`.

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
try copy.map(JSONPath("$..title")) { .replace(.string($0.stringValue!.uppercased())) }   // or .remove
try copy.set("new", at: JSONPointer("/store/book/0/tag"))
try copy.set(1, at: NormalizedPath(["store", "book", 0, "price"]))
```

### Codable

```swift
struct Book: Codable { let title: String; let price: Double }
let books = try JSONValueDecoder().decode(Book.self, from: JSONPath("$.store.book[*]").values(in: document))
let value = try JSONValueEncoder().encode(books)  // keeps key order
print(value.jsonString(prettyPrinted: true))
let dune = try JSONValueDecoder().decode(Book.self, parsing: #"{"title": "Dune", "price": 9.99}"#)
```

To decode a whole document, `decode(_:parsing:)` reads JSON text, a `Span<UInt8>` or bytes without building a
`JSONValue` first: strings and numbers are read from the bytes only when a property asks for them. It decodes what
`JSONValue(parsing:)` and `decode(_:from:)` would, and a parse error comes as the `underlyingError` of a
`DecodingError.dataCorrupted`. On the 1.4 MB store of `Benchmarks/` it takes 33 ms where the two steps take 43 ms.

Foundation's `URL` and `Decimal` rely on `JSONDecoder` and `JSONEncoder` treating them specially, which a library
without Foundation cannot do. Decode a type that holds one from the value's bytes:

```swift
let link = try JSONDecoder().decode(Link.self, from: Data(value.jsonBytes()))
```

If your app or another package also has a `JSONValue`, write `JSONPath::JSONValue` for this one. `JSONPath.JSONValue`
does not compile, because the module has a type with its own name.

`JSONValueEncoder` leaves a `nil` optional property out, as synthesized `Encodable` conformances ask; set its
`nilEncoding` to `.null` to write the member as `null` instead, as swift-serialization's macros do.

### Validation and errors

```swift
do {
    _ = try JSONPath("$.a[", dialect: .rfc9535)
} catch {                                       // `error` is a JSONPath.ParseError: typed throws
    print(error.message, error.position)
}
```

Every step throws one error type of the library's own, so a `catch` reads `message` without a cast:

| Step | Throws |
|---|---|
| `JSONValue(parsing:)` | `JSONValue.ParseError` (`message`, byte `offset`) |
| `JSONPath(_:dialect:)`, `JSONPath(anyDialect:)` | `JSONPath.ParseError` (`message`, `position`) |
| `JSONPointer(_:)` | `JSONPointer.ParseError` |
| `nodes(in:)`, `values(in:)`, `paths(in:)`, `replace(_:with:)`, `remove(_:)` | `JSONPath.EvaluationError`, for a valid path that fails, such as a Jayway `avg()` over an empty array |
| `set(_:at:)` | `JSONValue.MutationError` |

An invalid query throws, a valid query that selects nothing returns `[]`, and a valid query that
fails at evaluation throws `EvaluationError`. Brackets, parentheses and function calls nest at most 32 deep in a
query; deeper is a `ParseError`. `map(_:_:)` and the `Codable` bridge throw `any Error`:
they also pass on the errors your closures and `Codable` types throw.

### Behaviour

- **Order.** Results come in document order: object members in the order the document has them,
  array elements by index. A descendant segment (`..`) lists a node's children, then descends into
  each child in turn (RFC 9535 §2.5.2.2), and a union (`[1,0]`) lists its selectors' results in the
  order they are written.
- **Missing is not `null`.** `$.a` on `{"a": null}` selects one `null`; on `{}` it selects nothing.
  `value["a"]` and `JSONPointer.resolve(in:)` return `.null` for the one and `nil` for the other.
- **Duplicate keys.** `JSONValue(parsing:)` keeps the last value of a repeated key, at the position of
  its first occurrence: `{"k": 1, "z": 0, "k": 2}` is `{"k": 2, "z": 0}`. Keys are the same when their Unicode
  code points are.
- **Numbers.** An integer that fits in `Int` is an exact `.integer`, and a larger one that fits in `UInt64` an exact
  `.unsignedInteger`; any other number, with a fraction, an exponent or more digits, is a `.number`
  (`Double`, 53 bits of precision). One too
  large for a `Double`, such as `1e400`, is a `ParseError`. A whole
  `.number` prints without a fraction, so `1.0` reads back as `1`. `==` on `JSONValue` compares cases,
  so `.integer(1) != .number(1)`; filters and `intValue` compare numbers by value.
- **Mutations.** `replace`, `remove` and `map` evaluate the path once, before changing anything, then
  change each distinct location once, deepest first and, in an array, highest index first, so a
  removal never shifts a location still to come. When a node and its descendant both match, the
  descendant changes first and the node's change wins. If `map`'s closure throws, the changes made
  before it stay: transform a copy to change all or nothing. They return how many distinct locations
  the path selected.
- **Concurrency.** `JSONPath`, `JSONValue`, `JSONPointer` and the coders are `Sendable` values: compile
  a path once and evaluate it from any number of tasks.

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

### Cheat sheet

[CHEATSHEET.md](CHEATSHEET.md) sums up the syntax of both dialects and JSON Pointer, each example with what it selects
from a sample document. The library ships the same Markdown as `JSONPath.cheatSheet`, so an app can show it next to a
field where people type paths. It has headings and tables: render it with a view that supports GitHub-flavoured
Markdown, as SwiftUI's `Text` renders inline Markdown only.

```swift
let help = JSONPath.cheatSheet                  // the text of CHEATSHEET.md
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
- `Tests/JSONPathTests/FuzzTests.swift` runs thousands of expressions made of random pieces, in both Dialects, and checks
  that none crashes the process.
- `swift test --package-path Consumer` builds a separate package that uses the library the way an app
  does, through its public API only. Set `SWIFT_JSONPATH_VERSION` to a tag to test that release
  from GitHub instead of the checkout.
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

`Benchmarks/Comparison/`, another package, runs the same document through other Swift libraries: parsing, three
queries and decoding a `Codable` model, each library checked to select the same values before it is measured. On
Apple silicon (p50, 1.4 MB):

| Workload | swift-jsonpath 1.0.0 | [Sextant](https://github.com/KittyMac/Sextant) 0.4.41 | [SwiftPath](https://github.com/g-mark/SwiftPath) 1.0.0 | [RBBJSON](https://github.com/robb/RBBJSON) |
|---|---:|---:|---:|---:|
| Parse | 7.1 ms | 14.0 ms | 6.9 ms ¹ | 200 ms ² |
| Allocations to parse | 120 k | 190 k | 50 k ¹ | 2,710 k ² |
| Peak memory while parsing ³ | 64 MB | 60 MB | 62 MB ¹ | 70 MB ² |
| `$.store.book[*].author` | 0.18 ms | 2.3 ms | 3.6 ms | 1.1 ms |
| `$..author` | 0.82 ms | 6.0 ms | unsupported | 4.5 ms |
| `$.store.book[?(@.price < 10 && @.category == 'fiction')].title` | 0.77 ms | 6.8 ms | 6.1 ms | 0.55 ms ⁴ |

¹ Foundation's `JSONSerialization`, which SwiftPath queries. ² Foundation's `JSONDecoder`, which RBBJSON parses with.
³ Resident memory of the whole process, which holds the same 58 MB of fixtures in every run. ⁴ A compiled Swift
closure, not a parsed expression. Decoding the store into a `Codable` model takes 17.0 ms with `JSONValueDecoder` and
19.3 ms with `JSONDecoder`.

```sh
swift package --package-path Benchmarks/Comparison benchmark
```

## Contributing

Contributions are welcome from everyone, through the same process and review. Bug fixes and documentation
can go straight to a pull request; new features and API changes start with an issue. [CONTRIBUTING.md](CONTRIBUTING.md)
explains how, [SECURITY.md](SECURITY.md) how to report a vulnerability privately, and everyone taking part follows the
[Code of Conduct](CODE_OF_CONDUCT.md).

## License

MIT. See [LICENSE](LICENSE). Test fixtures keep their own licenses, as noted above.
