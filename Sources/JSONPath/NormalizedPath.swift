/// The location of a node within a JSON value, e.g. `$['store']['book'][0]`.
///
/// Rendered in the RFC 9535 "Normalized Path" form (§2.7), which Jayway JsonPath also uses.
public struct NormalizedPath: Hashable, Sendable, CustomStringConvertible, ExpressibleByArrayLiteral {
    public enum Element: Hashable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral,
        ExpressibleByIntegerLiteral
    {
        case name(String)
        case index(Int)

        public init(stringLiteral value: String) { self = .name(value) }
        public init(integerLiteral value: Int) { self = .index(value) }

        public var description: String {
            switch self {
            case .name(let name): "['" + NormalizedPath.escape(name) + "']"
            case .index(let index): "[\(index)]"
            }
        }

        /// Names are equal when their code points are, as in an object.
        public static func == (lhs: Element, rhs: Element) -> Bool {
            switch (lhs, rhs) {
            case (.name(let left), .name(let right)): ExactKey(left) == ExactKey(right)
            case (.index(let left), .index(let right)): left == right
            default: false
            }
        }
    }

    public var elements: [Element]

    public init(_ elements: [Element] = []) {
        self.elements = elements
    }

    public init(arrayLiteral elements: Element...) {
        self.elements = elements
    }

    /// The root path, `$`.
    public static let root = NormalizedPath()

    public var description: String {
        "$" + elements.map(\.description).joined()
    }

    /// The equivalent JSON Pointer (RFC 6901).
    public var jsonPointer: JSONPointer {
        JSONPointer(
            tokens: elements.map {
                switch $0 {
                case .name(let name): name
                case .index(let index): String(index)
                }
            })
    }

    func appending(_ element: Element) -> NormalizedPath {
        var elements: [Element] = []
        elements.reserveCapacity(self.elements.count + 1)  // one allocation, not one for `[element]` and one for `+`
        elements.append(contentsOf: self.elements)
        elements.append(element)
        return NormalizedPath(elements)
    }

    /// The parent location, or `nil` for the root.
    var parent: NormalizedPath? {
        elements.isEmpty ? nil : NormalizedPath(Array(elements.dropLast()))
    }

    /// Whether `lhs` comes before `rhs` when paths are ordered by array index and member name, the shorter first.
    /// Mutations apply their changes in the reverse of this order, so a removal never invalidates a later path.
    static func removalOrder(_ lhs: NormalizedPath, _ rhs: NormalizedPath) -> Bool {
        for (l, r) in zip(lhs.elements, rhs.elements) {
            switch (l, r) {
            case (.index(let a), .index(let b)) where a != b: return a < b
            case (.name(let a), .name(let b)) where a != b: return a < b
            case (.index, .name): return true
            case (.name, .index): return false
            default: continue
            }
        }
        return lhs.elements.count < rhs.elements.count
    }

    /// RFC 9535 §2.7 escaping for member names.
    static func escape(_ name: String) -> String {
        var result = ""
        for scalar in name.unicodeScalars {
            switch scalar {
            case "\u{08}": result += "\\b"
            case "\u{0C}": result += "\\f"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "'": result += "\\'"
            case "\\": result += "\\\\"
            case let s where s.value < 0x20:
                let hex = String(s.value, radix: 16)
                result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

extension JSONValue {
    /// The value at a normalized path, or `nil` if there is none.
    public subscript(path: NormalizedPath) -> JSONValue? {
        var current = self
        for element in path.elements {
            switch element {
            case .name(let name):
                guard let next = current[name] else { return nil }
                current = next
            case .index(let index):
                guard let next = current[index] else { return nil }
                current = next
            }
        }
        return current
    }
}
