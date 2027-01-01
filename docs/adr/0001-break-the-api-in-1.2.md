# 1. Break the 1.0 API in 1.2

Date: 2027-01-01. Status: accepted.

## Context

Two audits of the 1.x API found silent wrong results that could not be fixed without changing it: 64-bit identifiers
rounded to another one, two member names merged into one, and `nil` written as `null` in `map(_:_:)`. 1.0 promised that
1.x would not break its API. The maintainer was still its only user.

## Decision

Ship the breaking changes in 1.2.0 rather than wait for a 2.0, and keep the promise from 1.2 on.

- Large integers get a case of their own, `JSONValue.unsignedInteger(_:)`. Throwing would have been compatible, but a
  query followed by a decode is the library's main job, so it has to work.
- `OrderedDictionary` stays generic, because swift-arazzo uses it with its own values, and compares `String` keys by code
  point. `JSONValue.Object` is a name for it, not a second type.
- `map(_:_:)` returns a `JSONValue.Change`, so a `nil` no longer compiles rather than changing meaning.

## Consequences

- `from: "1.0.0"` accepts 1.2.0, so a package that switches over every `JSONValue` case or uses `map(_:_:)` stops
  compiling until it is updated.
- A `CodingKey` no longer matches a member whose name is canonically equivalent but spelled with other code points:
  decoding throws `keyNotFound`.
- An integer beyond `UInt64`, or a negative one beyond `Int`, is still a rounded `Double`.
- `.github/api-breakage-allowlist.txt` lists the deliberate breaks for the API check. Its lines can go once 1.2.0 is the
  base it compares with.
