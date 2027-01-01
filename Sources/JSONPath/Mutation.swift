extension JSONValue {
    /// Errors raised by mutations.
    public struct MutationError: Error, Hashable, Sendable, CustomStringConvertible {
        public let message: String
        public var description: String { message }
    }

    // MARK: - JSONPath driven

    /// Replaces every node selected by `path` with `value`, in the order ``map(_:_:)`` describes.
    ///
    /// - Returns: The number of distinct locations `path` selected.
    /// - Throws: ``JSONPath/EvaluationError`` when `path` fails to evaluate, before anything changes.
    @discardableResult
    public mutating func replace(_ path: JSONPath, with value: JSONValue) throws(JSONPath.EvaluationError) -> Int {
        let locations = try mutationLocations(path)
        for location in locations where self[location] != nil { setExisting(value, at: location) }
        return locations.count
    }

    /// Removes every node selected by `path`, in the order ``map(_:_:)`` describes. Removing the root leaves `null`.
    ///
    /// - Returns: The number of distinct locations `path` selected.
    /// - Throws: ``JSONPath/EvaluationError`` when `path` fails to evaluate, before anything changes.
    @discardableResult
    public mutating func remove(_ path: JSONPath) throws(JSONPath.EvaluationError) -> Int {
        let locations = try mutationLocations(path)
        for location in locations { remove(at: location) }
        return locations.count
    }

    /// What ``map(_:_:)`` does to a node.
    public enum Change: Hashable, Sendable {
        /// Puts this value in the node's place.
        case replace(JSONValue)
        /// Removes the node. Removing the root leaves `null`.
        case remove
    }

    /// Changes every node selected by `path` to what `transform` returns for it.
    ///
    /// `path` is evaluated once, before anything changes. Each distinct location it selects is then changed once,
    /// deepest first and, within an array, highest index first: a removal never shifts a location still to come.
    /// When a node and one of its descendants are both selected, the descendant changes first and the node's change,
    /// applied last, wins. Nodes computed by functions (Jayway `.length()`, …) have no location and are ignored.
    ///
    /// If `transform` throws, the changes made before it stay. `JSONValue` is a value type, so to change all or
    /// nothing, transform a copy and assign it back when `map` returns.
    ///
    /// - Returns: The number of distinct locations `path` selected.
    /// - Throws: ``JSONPath/EvaluationError`` when `path` fails to evaluate, or what `transform` throws.
    @discardableResult
    public mutating func map(_ path: JSONPath, _ transform: (JSONValue) throws -> Change) throws -> Int {
        let locations = try mutationLocations(path)
        for location in locations {
            guard let current = self[location] else { continue }
            switch try transform(current) {
            case .replace(let replacement): setExisting(replacement, at: location)
            case .remove: remove(at: location)
            }
        }
        return locations.count
    }

    /// The distinct locations `path` selects, in the order mutations change them: deepest and last index first.
    func mutationLocations(_ path: JSONPath) throws(JSONPath.EvaluationError) -> [NormalizedPath] {
        var seen = Set<NormalizedPath>()
        let locations = try path.nodes(in: self).compactMap(\.location).filter { seen.insert($0).inserted }
        return locations.sorted(by: { NormalizedPath.removalOrder($1, $0) })
    }

    /// Sets `value` at a location that holds a value, which cannot fail.
    mutating func setExisting(_ value: JSONValue, at location: NormalizedPath) {
        try? Self.update(&self, location.elements[...]) { target in target = value }
    }

    // MARK: - Location driven

    /// Sets the value at an existing location (object member or array element).
    /// Setting a missing object member adds it.
    public mutating func set(_ value: JSONValue, at path: NormalizedPath) throws(MutationError) {
        try Self.update(&self, path.elements[...]) { target in
            target = value
        }
    }

    /// Removes the value at a location. Does nothing if it does not exist.
    public mutating func remove(at path: NormalizedPath) {
        guard let last = path.elements.last, let parent = path.parent else {
            self = .null
            return
        }
        try? Self.update(&self, parent.elements[...]) { container in
            // The container is moved out before it changes, as in `update`, so removing does not copy it.
            switch last {
            case .name(let name):
                guard case .object(var object)? = container else { return }
                container = nil
                object.removeValue(forKey: name)
                container = .object(object)
            case .index(let index):
                guard case .array(var array)? = container, array.indices.contains(index) else { return }
                container = nil
                array.remove(at: index)
                container = .array(array)
            }
        }
    }

    /// Sets a value at a JSON Pointer (RFC 6901). Missing object members are created; for arrays,
    /// an index equal to the count or `-` appends.
    public mutating func set(_ value: JSONValue, at pointer: JSONPointer) throws(MutationError) {
        guard !pointer.tokens.isEmpty else {
            self = value
            return
        }
        var elements: [NormalizedPath.Element] = []
        var current: JSONValue? = self
        for (offset, token) in pointer.tokens.enumerated() {
            let isLast = offset == pointer.tokens.count - 1
            switch current {
            case .array(let array)?:
                if token == "-" {
                    guard isLast else { throw MutationError(message: "'-' can only be the last token of \(pointer)") }
                    elements.append(.index(array.count))
                } else if let index = JSONPointer.arrayIndex(token), index <= array.count {
                    guard isLast || index < array.count else {
                        throw MutationError(message: "Index \(token) is out of bounds in \(pointer)")
                    }
                    elements.append(.index(index))
                    current = index < array.count ? array[index] : nil
                } else {
                    throw MutationError(message: "'\(token)' is not a valid array index in \(pointer)")
                }
            case .object(let object)?:
                elements.append(.name(token))
                current = object[token]
                if current == nil && !isLast {
                    throw MutationError(message: "'\(token)' does not exist in \(pointer)")
                }
            default:
                throw MutationError(message: "Cannot descend into a scalar at '\(token)' in \(pointer)")
            }
        }
        try Self.update(&self, elements[...]) { target in target = value }
    }

    static func update(
        _ value: inout JSONValue, _ elements: ArraySlice<NormalizedPath.Element>, _ body: (inout JSONValue?) -> Void
    ) throws(MutationError) {
        guard let first = elements.first else {
            var optional: JSONValue? = value
            value = .null  // so `body` gets the only reference and changes it in place
            body(&optional)
            value = optional ?? .null
            return
        }
        let rest = elements.dropFirst()
        // Each container is moved out of `value` before it changes, and put back after, even on a throw: while
        // `value` still held it, the container would be shared and every change would copy it whole. The switch is
        // on `first` alone, since a tuple of `(value, first)` would hold a second reference too.
        switch first {
        case .name(let name):
            guard case .object(var object) = value else { throw cannotApply(first, to: value) }
            value = .null
            defer { value = .object(object) }
            if rest.isEmpty {
                var child = object[name]
                // Keeps the member's position and drops the second reference.
                if case .some = child { object[name] = .null }
                body(&child)
                object[name] = child
            } else {
                let found: Void? = try object.modifyValue(forKey: name) { (child) throws(MutationError) in
                    try update(&child, rest, body)
                }
                guard found != nil else { throw MutationError(message: "No member '\(name)'") }
            }
        case .index(let index):
            guard case .array(var array) = value else { throw cannotApply(first, to: value) }
            value = .null
            defer { value = .array(array) }
            if rest.isEmpty {
                // `.none`, not `nil`: in this ternary Swift reads `nil` as `JSONValue.null`.
                var child: JSONValue? = array.indices.contains(index) ? .some(array[index]) : .none
                if case .some = child { array[index] = .null }  // drops the second reference
                body(&child)
                if let child {
                    if array.indices.contains(index) {
                        array[index] = child
                    } else if index == array.count {
                        array.append(child)
                    } else {
                        throw MutationError(message: "Index \(index) is out of bounds")
                    }
                } else if array.indices.contains(index) {
                    array.remove(at: index)
                }
            } else {
                guard array.indices.contains(index) else {
                    throw MutationError(message: "Index \(index) is out of bounds")
                }
                try update(&array[index], rest, body)
            }
        }
    }

    static func cannotApply(_ element: NormalizedPath.Element, to value: JSONValue) -> MutationError {
        MutationError(message: "Cannot apply \(element) to a \(value.typeName)")
    }

    /// The JSON type name: `object`, `array`, `string`, `number`, `boolean` or `null`.
    var typeName: String {
        switch self {
        case .null: "null"
        case .bool: "boolean"
        case .integer, .unsignedInteger, .number: "number"
        case .string: "string"
        case .array: "array"
        case .object: "object"
        }
    }
}
