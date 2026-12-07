# Changelog

## Unreleased

### Swift 6.2 is the minimum

- The package needs Swift 6.2 (`swift-tools-version: 6.2`, Xcode 26), up from 6.0. Swift 6.2 is the first toolchain
  with the `strictMemorySafety()` (SE-0458) and `treatAllWarnings(as:)` (SE-0480) build settings, which the library
  now builds with, alongside the `ExistentialAny`, `InternalImportsByDefault` and `MemberImportVisibility` upcoming
  features. Platform minimums are unchanged: macOS 13, iOS 16, tvOS 16, watchOS 9, visionOS 1.
- CI builds Linux on Swift 6.2 and 6.4, and macOS on Xcode 26 or later.

### Added

- `CHEATSHEET.md`, a one-page summary of JSONPath syntax in both Dialects and of JSON Pointer, each example with what
  it selects from a sample document. The library ships it as `JSONPath.cheatSheet`, a Markdown string an app can show
  next to a field where people type paths; tests keep the two identical and run every example.
- `JSONValue(parsing: Span<UInt8>)` parses borrowed UTF-8 bytes in place, every read bounds-checked (SE-0447). It is
  the primary entry point for bytes; `JSONValue(parsing: some Collection<UInt8>)` stays and now reads contiguous
  collections in place instead of copying them into an `Array` first.

### Changed

- Parsing throws typed errors (SE-0413): `JSONValue(parsing:)` throws `JSONValue.ParseError`, `JSONPath(_:dialect:)`
  and `JSONPath(anyDialect:)` throw `JSONPath.ParseError`, `JSONPointer(_:)` throws `JSONPointer.ParseError`. Existing
  code compiles unchanged; a `catch let error as JSONPath.ParseError` now warns that the cast always succeeds, so
  write `catch { error.position }` instead.
- The JSON parser reads its input through `Span` instead of an `UnsafeBufferPointer`; the only unsafe code left is
  the hand-off from `String.withUTF8` / `withContiguousStorageIfAvailable` and the copy into `String(decoding:)`,
  each with its safety invariant commented.

The API breakage check reports `JSONValue.init(parsing:)` as changing its parameter from `some Collection<UInt8>` to
`Span<UInt8>`: the Span initializer is a new overload, and the Collection one is still there.
