# Changelog

## 1.2.1 (2027-01-02)

Faster filters, descendant queries, text parsing and decoding, with the same results. The ideas, the first
implementation and most of the new tests are [@hach1mi-258desu](https://github.com/hach1mi-258desu)'s, in
[#46](https://github.com/mackoj/swift-jsonpath/pull/46).

## 1.2.0 (2027-01-01)

This release breaks the 1.0 API, before anyone else depended on it: the README's "Migrating from 1.1" sums up what
changes for callers, and `docs/adr/0001-break-the-api-in-1.2.md` why.

### Breaking changes

- Integers above `Int.max` that fit in `UInt64` are exact: a new case, `JSONValue.unsignedInteger(_:)`, holds them
  through parsing, filters, printing and `Codable`. They were rounded to a `Double`, so decoding the result of a query
  could give a different identifier, and encoding wrote `1.2345678901234567e+19`. A `switch` with a `default` still
  compiles but no longer sees them as `.number`.
- `JSONValue.map(_:_:)` takes a closure returning a `JSONValue.Change`, `.replace(_:)` or `.remove`, instead of an
  optional, whose `nil` Swift could read as `null`.
- Member names compare by Unicode code point, in objects, normalized paths, pointers, paths and `Codable` keys. Two
  canonically equivalent names were one member, and the first value was lost.
- `JSONPath.ParseError.description` ends with the position.

### Fixes

- An index or slice bound of `-9223372036854775808` in the `rfc9535` Dialect, and the `jayway` `size` operator with a
  number too large for an `Int`, no longer crash the process.
- Filters compare integers exactly in the `jayway` Dialect too; it went through `Double`.
- Filters in the `rfc9535` Dialect compare strings by code point (RFC 9535, section 2.3.5.2.2).
- Decoding a number too large for a `Float` throws instead of giving infinity.

### Additions

- `JSONValue.Object` names the type of an object's members. Next to swift-collections, `OrderedDictionary` is ambiguous.
- The README shows how to decode types that hold a Foundation `URL` or `Decimal`.

## 1.1.0 (2027-01-01)

No API change, but text that used to parse can now be rejected.

- Behaviour change: JSON text with a number too large for a `Double`, such as `1e400`, throws a `JSONValue.ParseError`
  ("number too large for a Double") at the number's offset. It used to become infinity, which prints as `null`.
- The README shows how to put a user's text in a query safely, with `JSONValue.string(_:)`, and how to read and write
  `Data`.

## 1.0.3 (2027-01-01)

No API change.

- `JSONValueDecoder.decode(_:parsing:)` decodes a `UInt64` or `UInt` above `Int.max` exactly. It went through a
  `Double`, so `12345678901234567890` decoded as `12345678901234567168`.
- `JSONPointer` percent-decodes the URI fragment form, as RFC 6901 section 6 asks: `#/a%20b` names the member `a b`.
  Behaviour change: a `%` without two hex digits after it, as in `#/100%`, used to be literal and now throws a
  `JSONPointer.ParseError`; write it `%25`. Pointers without the leading `#` are unchanged.
- `JSONPointer` splits and escapes by code point, so a `/` or `~` followed by a combining mark is recognised.
- Decoding the results of a query reports which one failed: the coding path of the error starts with its index.

## 1.0.2 (2027-01-01)

No API change.

- A JSONPath expression nested too deeply throws a `JSONPath.ParseError` ("Nesting too deep") instead of overflowing
  the stack: brackets, parentheses and function calls nest at most 32 deep, in both Dialects.
- Nested function calls in a filter parse in linear time. Each level used to double the work, so a query of about
  200 bytes could keep a thread busy for minutes.
- The `jayway` Dialect evaluates a path of any number of segments without overflowing the stack.

## 1.0.1 (2026-12-08)

No API change.

- The manifest no longer links libm on Linux and Android: the Swift standard library already links it, so
  `Package.swift` declares no linker settings. Checked with `swift test` in `swift:6.4` containers on Linux arm64
  and x86_64; the Swift Package Index builds Android.
- `Benchmarks/Comparison/` benchmarks swift-jsonpath against Sextant, SwiftPath, RBBJSON and Foundation's parsers;
  the README and the site show its numbers in place of the 0.x comparison.
- The site has a cheat sheet section, quoting `CHEATSHEET.md` and `JSONPath.cheatSheet`.
- Contributions are open: `CONTRIBUTING.md`, a Code of Conduct, `SECURITY.md` (private vulnerability reporting) and
  issue and pull request templates. CI skips the Swift jobs on changes that don't touch Swift.

## 1.0.0 (2026-12-08)

The first stable release: 1.x keeps this API. It is 1.0.0-rc.2 with the README and site installing 1.0.0; the rc
sections below list everything that changed since 0.1.0.

## 1.0.0-rc.2 (2026-12-08)

- `OrderedDictionary.mapValues(_:)` and `filter(_:)` are back: rc.1 removed them as duplicates of `Collection`'s, but
  those return arrays, and swift-arazzo needs an `OrderedDictionary` back (#32). Both keep the members' order.

## 1.0.0-rc.1 (2026-12-08)

The release candidate for 1.0: the public API is the one 1.0 keeps. The README's "Migrating from 0.x" sums up
what changes for callers.

### Swift 6.4 is the minimum

- The package needs Swift 6.4 (`swift-tools-version: 6.4`, Xcode 27), up from 6.0: 1.0 targets the current toolchain.
  The library builds with the `strictMemorySafety()` (SE-0458) and `treatAllWarnings(as:)` (SE-0480) build settings,
  alongside the `ExistentialAny`, `InternalImportsByDefault` and `MemberImportVisibility` upcoming features, so any
  warning fails the build. Platform minimums are unchanged: macOS 13, iOS 16, tvOS 16, watchOS 9, visionOS 1.
- CI builds Linux on Swift 6.4, and macOS on Xcode 27 for every declared Apple platform.
- `Consumer/`, a separate package that depends on this one the way an app does, checks that the public API is enough
  for everyday use: parsing, an RFC 9535 query, a Jayway query, a JSON Pointer and a mutation.

### Performance

Numbers are p50 on the 1.4 MB store of `Benchmarks/`, before → after.

- `OrderedDictionary` and the `JSONValueDecoder.decode` entry points are `@inlinable`, so code in another module, where
  `JSONValue` objects are read and built, is specialized instead of running generic code that boxes keys and values.
  Reading three members of each book from another module: 4.2 ms / 90k allocations → 0.13 ms / 0. Building the book
  objects: 23.2 ms / 320k → 3.2 ms / 40k. Decoding the books: 39.7 ms → 36.1 ms.
- `JSONValueDecoder` and `JSONValueEncoder` build a coding path only when something reads it, usually an error: a
  container builds its own once and its members share it. Decoding the books: 36.1 ms / 235k allocations → 30.0 ms /
  155k.
- `JSONValueEncoder` builds its tree in one arena: containers refer to their value by index, a member or element that
  encodes as a single value is stored in place, and objects and arrays start with room for 8 members. It used to
  allocate a node object, and a storage object for each container, per value. Encoding the books: 45.4 ms / 405k
  allocations → 31.6 ms / 205k.
- JSON printing writes UTF-8 bytes into one buffer, copies the bytes of a string that need no escaping a run at a
  time and writes integers digit by digit, instead of appending to a `String` piece by piece. `jsonString`: 14.8 ms →
  3.7 ms; pretty and sorted: 23.9 ms → 7.2 ms.

### Added

- `JSONValueEncoder.nilEncoding`: `.omit` (the default, unchanged) leaves a `nil` optional property out, `.null` writes
  the member as `null`, as swift-serialization's `@CommonCodable` does.
- `JSONValueDecoder.decode(_:parsing:)` decodes a `Decodable` type from JSON text (`String`, `Span<UInt8>` or bytes)
  without building a `JSONValue`: one pass checks the text, as `JSONValue(parsing:)` would and with the same errors,
  into a flat list of its values, and strings and numbers are read from the bytes only when decoded. The check keeps
  its own stack of open containers instead of recursing. Decoding the 1.4 MB store: 54.4 ms / 365k allocations on
  main through a `JSONValue`, 43.4 ms / 285k after this release's other changes, 33.4 ms / 150k with `parsing:`.
- `JSONValue.jsonBytes(prettyPrinted:sortedKeys:)` prints the UTF-8 bytes of the text `jsonString` holds, for a file
  or a socket, without making a `String`.
- `CHEATSHEET.md`, a one-page summary of JSONPath syntax in both Dialects and of JSON Pointer, each example with what
  it selects from a sample document. The library ships it as `JSONPath.cheatSheet`, a Markdown string an app can show
  next to a field where people type paths; tests keep the two identical and run every example.
- `JSONValue(parsing: Span<UInt8>)` parses borrowed UTF-8 bytes in place, every read bounds-checked (SE-0447). It is
  the primary entry point for bytes; `JSONValue(parsing: some Collection<UInt8>)` stays and now reads contiguous
  collections in place instead of copying them into an `Array` first.

### Removed

1.0 keeps the smallest public API that covers every use (#32): adding API later is not a breaking change, removing
it is. Each removed declaration has a one-line replacement.

| Removed | Write instead |
|---|---|
| `JSONPath.validate(_:dialect:)` | `try JSONPath(_:dialect:)`, and read the typed `JSONPath.ParseError`'s `message` and `position` |
| `JSONPath.firstValue(in:)` | `try path.values(in: root).first` |
| `JSONPath.matches(_:)` | `try !path.values(in: root).isEmpty` |
| `JSONValue.query(_:dialect:)`, `JSONValue.query(_:)` | `try JSONPath(_:dialect:).values(in: value)` |
| `JSONValue.forEach(_:_:)` | `for value in try path.values(in: root)` |
| `JSONValue(encoding:)` | `try JSONValueEncoder().encode(value)` |
| `JSONValue.decode(as:)` | `try JSONValueDecoder().decode(T.self, from: value)` |
| `JSONPointer.appending(_:)` | `JSONPointer(tokens: pointer.tokens + [token])` |
| `OrderedDictionary.contains(key:)` | `dictionary[key] != nil` |
| `OrderedDictionary.dictionary` | `Dictionary(uniqueKeysWithValues: dictionary.map { ($0.key, $0.value) })` |
| `OrderedDictionary.compactMapValues(_:)` | `OrderedDictionary(dictionary.compactMap { key, value in transform(value).map { (key, $0) } })` |

These are internal now: `JSONValue.member(_:)`, `isStructured`, `typeName` and `isDeepEqual(to:)`;
`NormalizedPath.appending(_:)`, `parent` and its `Comparable` conformance, which ordered paths for removal rather
than meaningfully; and the initializers of values only the library creates: `JSONPath.ParseError`,
`JSONPath.EvaluationError`, `JSONPath.Node` and `JSONPath.Token`.

### Changed

- Parsing throws typed errors (SE-0413): `JSONValue(parsing:)` throws `JSONValue.ParseError`, `JSONPath(_:dialect:)`
  and `JSONPath(anyDialect:)` throw `JSONPath.ParseError`, `JSONPointer(_:)` throws `JSONPointer.ParseError`. Existing
  code compiles unchanged; a `catch let error as JSONPath.ParseError` now warns that the cast always succeeds, so
  write `catch { error.position }` instead.
- Evaluation and mutation throw typed errors too: `nodes(in:)`, `values(in:)`, `paths(in:)`, `replace(_:with:)` and
  `remove(_:)` throw `JSONPath.EvaluationError`, and `set(_:at:)` throws `JSONValue.MutationError`. A `catch` reads
  `error.message` without a cast. `map(_:_:)` and the `Codable` bridge still throw `any Error`, since they pass on
  the errors of your closures and types. A `do` block that both compiles a path and evaluates it catches `any Error`;
  compile it first to keep the types apart.
- `replace(_:with:)` and `remove(_:)` no longer go through `map`; they change the same locations in the same order.
- README, "Behaviour", documents and tests pin result order, missing versus `null`, duplicate keys, number precision,
  the order of mutations and what a throwing `map` leaves behind. The Jayway section lists where the `jayway`
  dialect differs from Java Jayway.
- The JSON parser reads its input through `Span` instead of an `UnsafeBufferPointer`; the only unsafe code left is
  the hand-off from `String.withUTF8` / `withContiguousStorageIfAvailable` and the copy into `String(decoding:)`,
  each with its safety invariant commented.

The API breakage check reports `JSONValue.init(parsing:)` as changing its parameter from `some Collection<UInt8>` to
`Span<UInt8>`: the Span initializer is a new overload, and the Collection one is still there.
