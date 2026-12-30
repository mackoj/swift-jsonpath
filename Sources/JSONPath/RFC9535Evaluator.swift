/// Evaluates queries with RFC 9535 semantics.
struct RFC9535Evaluator {
    let root: JSONValue
    var regexes = RegexCache()

    typealias Node = JSONPath.Node

    /// The selected nodes. Without `tracksLocations` every location is `nil`: building them costs an allocation per
    /// visited node, and filters, functions and ``JSONPath/values(in:)`` read values only.
    func evaluate(
        _ query: JSONPath.Query, current: JSONValue, tracksLocations: Bool = false
    ) throws(JSONPath.EvaluationError) -> [Node] {
        if !tracksLocations, query.isSingular {
            guard let value = singularValue(query, current: current) else { return [] }
            return [Node(location: nil, value: value)]
        }
        var nodes = [Node(location: tracksLocations ? .root : nil, value: query.root == .root ? root : current)]
        var next: [Node] = []
        for segment in query.segments {
            next.removeAll(keepingCapacity: true)
            switch segment {
            case .child(let selectors):
                for node in nodes { apply(selectors, to: node, into: &next) }
            case .descendant(let selectors):
                if selectors.count == 1, case .name(let name, _, let isASCII) = selectors[0] {
                    for node in nodes { descendName(name, isASCII: isASCII, from: node, into: &next) }
                } else {
                    for node in nodes { descend(selectors, from: node, into: &next) }
                }
            case .function:
                throw JSONPath.EvaluationError("Path functions are not part of RFC 9535")
            }
            swap(&nodes, &next)
        }
        return nodes
    }

    /// Walks a singular query (child segments with a single `.name` or `.index` selector) without allocating `[Node]`.
    func singularValue(_ query: JSONPath.Query, current: JSONValue) -> JSONValue? {
        var value = query.root == .root ? root : current
        for segment in query.segments {
            guard case .child(let selectors) = segment, selectors.count == 1 else { return nil }
            switch selectors[0] {
            case .name(let name, _, let isASCII):
                guard let next = value.member(name, isASCII: isASCII) else { return nil }
                value = next
            case .index(let index):
                guard case .array(let array) = value else { return nil }
                let resolved = index < 0 ? array.count + index : index
                guard array.indices.contains(resolved) else { return nil }
                value = array[resolved]
            default:
                return nil
            }
        }
        return value
    }

    func descend(_ selectors: [JSONPath.Selector], from node: Node, into results: inout [Node]) {
        apply(selectors, to: node, into: &results)
        switch node.value {
        case .object(let object):
            for (key, child) in object where child.isStructured {
                descend(
                    selectors, from: Node(location: node.location?.appending(.name(key)), value: child), into: &results)
            }
        case .array(let array):
            for (index, child) in array.enumerated() where child.isStructured {
                descend(
                    selectors, from: Node(location: node.location?.appending(.index(index)), value: child),
                    into: &results)
            }
        default:
            break
        }
    }

    func descendName(_ name: String, isASCII: Bool, from node: Node, into results: inout [Node]) {
        switch node.value {
        case .object(let object):
            if let entry = object.entry(forKey: name),
                isASCII
                    ? entry.key.utf8.count == name.utf8.count
                    : entry.key.unicodeScalars.elementsEqual(name.unicodeScalars)
            {
                results.append(Node(location: node.location?.appending(.name(name)), value: entry.value))
            }
            for (key, child) in object where child.isStructured {
                descendName(
                    name, isASCII: isASCII, from: Node(location: node.location?.appending(.name(key)), value: child),
                    into: &results)
            }
        case .array(let array):
            for (index, child) in array.enumerated() where child.isStructured {
                descendName(
                    name, isASCII: isASCII, from: Node(location: node.location?.appending(.index(index)), value: child),
                    into: &results)
            }
        default:
            break
        }
    }

    func apply(_ selectors: [JSONPath.Selector], to node: Node, into results: inout [Node]) {
        for selector in selectors {
            apply(selector, to: node, into: &results)
        }
    }

    func apply(_ selector: JSONPath.Selector, to node: Node, into results: inout [Node]) {
        func child(_ element: NormalizedPath.Element, _ value: JSONValue) -> Node {
            Node(location: node.location?.appending(element), value: value)
        }
        switch selector {
        case .name(let name, _, let isASCII):
            if let value = node.value.member(name, isASCII: isASCII) {
                results.append(child(.name(name), value))
            }
        case .wildcard:
            switch node.value {
            case .object(let object):
                for (key, value) in object { results.append(child(.name(key), value)) }
            case .array(let array):
                for (index, value) in array.enumerated() { results.append(child(.index(index), value)) }
            default: break
            }
        case .index(let index):
            if case .array(let array) = node.value {
                let resolved = index < 0 ? array.count + index : index
                if array.indices.contains(resolved) { results.append(child(.index(resolved), array[resolved])) }
            }
        case .slice(let start, let end, let step):
            if case .array(let array) = node.value {
                for index in Self.sliceIndices(count: array.count, start: start, end: end, step: step) {
                    results.append(child(.index(index), array[index]))
                }
            }
        case .filter(let expression):
            switch node.value {
            case .object(let object):
                for (key, value) in object where test(expression, current: value) {
                    results.append(child(.name(key), value))
                }
            case .array(let array):
                for (index, value) in array.enumerated() where test(expression, current: value) {
                    results.append(child(.index(index), value))
                }
            default: break
            }
        }
    }

    /// RFC 9535 §2.3.4.2.2 slice semantics.
    static func sliceIndices(count: Int, start: Int?, end: Int?, step: Int?) -> StrideTo<Int> {
        let step = step ?? 1
        guard step != 0 else { return stride(from: 0, to: 0, by: 1) }
        func normalize(_ i: Int) -> Int { i >= 0 ? i : count + i }
        if step > 0 {
            let lower = min(max(normalize(start ?? 0), 0), count)
            let upper = min(max(normalize(end ?? count), 0), count)
            guard lower < upper else { return stride(from: 0, to: 0, by: 1) }
            return stride(from: lower, to: upper, by: min(step, upper - lower))
        } else {
            let upper = min(max(start.map(normalize) ?? count - 1, -1), count - 1)
            let lower = min(max(end.map(normalize) ?? -1, -1), count - 1)
            guard lower < upper else { return stride(from: 0, to: 0, by: 1) }
            return stride(from: upper, to: lower, by: max(step, lower - upper))
        }
    }

    // MARK: - Zero-allocation query visitors

    func exists(_ query: JSONPath.Query, current: JSONValue) -> Bool {
        if query.isSingular {
            if case .some = singularValue(query, current: current) { return true }
            return false
        }
        var found = false
        let start = query.root == .root ? root : current
        _ = try? visitNodes(query.segments[...], value: start) { _ in
            found = true
            return false
        }
        return found
    }

    func countNodes(_ query: JSONPath.Query, current: JSONValue) throws(JSONPath.EvaluationError) -> Int {
        if query.isSingular {
            if case .some = singularValue(query, current: current) { return 1 }
            return 0
        }
        var count = 0
        let start = query.root == .root ? root : current
        _ = try visitNodes(query.segments[...], value: start) { _ in
            count += 1
            return true
        }
        return count
    }

    /// The unique value selected by `query`, or `nil` when it selects zero or more than one node.
    func singleNodeValue(_ query: JSONPath.Query, current: JSONValue) throws(JSONPath.EvaluationError) -> JSONValue? {
        if query.isSingular { return singularValue(query, current: current) }
        var found: JSONValue?
        var multiple = false
        let start = query.root == .root ? root : current
        _ = try visitNodes(query.segments[...], value: start) { value in
            if found != nil {
                multiple = true
                return false
            }
            found = value
            return true
        }
        return multiple ? nil : found
    }

    /// Visits matching values in document order without allocating `[Node]`. Stops early when `body` returns `false`.
    private func visitNodes(
        _ segments: ArraySlice<JSONPath.Segment>, value: JSONValue, body: (JSONValue) -> Bool
    ) throws(JSONPath.EvaluationError) -> Bool {
        guard let segment = segments.first else { return body(value) }
        let rest = segments.dropFirst()
        switch segment {
        case .child(let selectors):
            return try visitChild(selectors, value: value, rest: rest, body: body)
        case .descendant(let selectors):
            return try visitDescend(selectors, value: value, rest: rest, body: body)
        case .function:
            throw JSONPath.EvaluationError("Path functions are not part of RFC 9535")
        }
    }

    private func visitChild(
        _ selectors: [JSONPath.Selector], value: JSONValue, rest: ArraySlice<JSONPath.Segment>,
        body: (JSONValue) -> Bool
    ) throws(JSONPath.EvaluationError) -> Bool {
        for selector in selectors {
            switch selector {
            case .name(let name, _, let isASCII):
                if let child = value.member(name, isASCII: isASCII), !(try visitNodes(rest, value: child, body: body)) {
                    return false
                }
            case .wildcard:
                switch value {
                case .object(let object):
                    for (_, child) in object {
                        if !(try visitNodes(rest, value: child, body: body)) { return false }
                    }
                case .array(let array):
                    for child in array {
                        if !(try visitNodes(rest, value: child, body: body)) { return false }
                    }
                default: break
                }
            case .index(let index):
                if case .array(let array) = value {
                    let resolved = index < 0 ? array.count + index : index
                    if array.indices.contains(resolved), !(try visitNodes(rest, value: array[resolved], body: body)) {
                        return false
                    }
                }
            case .slice(let start, let end, let step):
                if case .array(let array) = value {
                    for index in Self.sliceIndices(count: array.count, start: start, end: end, step: step) {
                        if !(try visitNodes(rest, value: array[index], body: body)) { return false }
                    }
                }
            case .filter(let expression):
                switch value {
                case .object(let object):
                    for (_, child) in object where test(expression, current: child) {
                        if !(try visitNodes(rest, value: child, body: body)) { return false }
                    }
                case .array(let array):
                    for child in array where test(expression, current: child) {
                        if !(try visitNodes(rest, value: child, body: body)) { return false }
                    }
                default: break
                }
            }
        }
        return true
    }

    private func visitDescend(
        _ selectors: [JSONPath.Selector], value: JSONValue, rest: ArraySlice<JSONPath.Segment>,
        body: (JSONValue) -> Bool
    ) throws(JSONPath.EvaluationError) -> Bool {
        if !(try visitChild(selectors, value: value, rest: rest, body: body)) { return false }
        switch value {
        case .object(let object):
            for (_, child) in object where child.isStructured {
                if !(try visitDescend(selectors, value: child, rest: rest, body: body)) { return false }
            }
        case .array(let array):
            for child in array where child.isStructured {
                if !(try visitDescend(selectors, value: child, rest: rest, body: body)) { return false }
            }
        default:
            break
        }
        return true
    }

    // MARK: - Filters

    func test(_ expression: JSONPath.FilterExpression, current: JSONValue) -> Bool {
        switch expression {
        case .or(let terms): return terms.contains { test($0, current: current) }
        case .and(let terms): return terms.allSatisfy { test($0, current: current) }
        case .not(let inner): return !test(inner, current: current)
        case .exists(let query, let negated):
            return exists(query, current: current) != negated
        case .function(let call):
            return
                (try? RFC9535Functions.evaluateLogical(
                    call, current: current, root: root, jayway: nil, regexes: regexes)) ?? false
        case .comparison(let lhs, let op, let rhs):
            return Self.compare(value(lhs, current: current), op, value(rhs, current: current))
        }
    }

    /// The value of a comparable; `nil` means "Nothing".
    func value(_ operand: JSONPath.Operand, current: JSONValue) -> JSONValue? {
        switch operand {
        case .literal(let value, _): return value
        case .query(let query):
            if query.isSingular { return singularValue(query, current: current) }
            guard let result = try? singleNodeValue(query, current: current) else { return .none }
            return result
        case .function(let call):
            return
                (try? RFC9535Functions.evaluateValue(call, current: current, root: root, jayway: nil, regexes: regexes))
                ?? nil
        case .regex: return nil
        }
    }

    /// RFC 9535 §2.3.5.2.2 comparison semantics.
    static func compare(_ lhs: JSONValue?, _ op: JSONPath.ComparisonOperator, _ rhs: JSONValue?) -> Bool {
        switch op {
        case .equal: return equal(lhs, rhs)
        case .notEqual: return !equal(lhs, rhs)
        case .less: return less(lhs, rhs)
        case .lessOrEqual: return less(lhs, rhs) || equal(lhs, rhs)
        case .greater: return less(rhs, lhs)
        case .greaterOrEqual: return less(rhs, lhs) || equal(lhs, rhs)
        default: return false
        }
    }

    static func equal(_ lhs: JSONValue?, _ rhs: JSONValue?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil): return true
        case (let l?, let r?): return l.isDeepEqual(to: r)
        default: return false
        }
    }

    static func less(_ lhs: JSONValue?, _ rhs: JSONValue?) -> Bool {
        guard let lhs, let rhs else { return false }
        if let l = lhs.doubleValue, let r = rhs.doubleValue {
            if case .integer(let a) = lhs, case .integer(let b) = rhs { return a < b }
            return l < r
        }
        if case .string(let l) = lhs, case .string(let r) = rhs {
            return l.unicodeScalars.lexicographicallyPrecedes(r.unicodeScalars)
        }
        return false
    }
}

extension JSONValue {
    /// JSON value equality: numbers compare by value (`1 == 1.0`), objects ignore member order.
    func isDeepEqual(to other: JSONValue) -> Bool {
        switch (self, other) {
        case (.integer(let a), .integer(let b)): return a == b
        case (.integer, .number), (.number, .integer), (.number, .number):
            return doubleValue == other.doubleValue
        case (.array(let a), .array(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.isDeepEqual(to: $1) }
        case (.object(let a), .object(let b)):
            return a.count == b.count
                && a.allSatisfy { key, value in b[key].map { value.isDeepEqual(to: $0) } ?? false }
        default:
            return self == other
        }
    }
}

// MARK: - Functions

/// The RFC 9535 function extensions: `length`, `count`, `match`, `search`, `value`.
enum RFC9535Functions {
    enum ResultType {
        case value, logical, nodes
    }

    enum ParameterType {
        case value, logical, nodes
    }

    static let signatures: [String: (parameters: [ParameterType], result: ResultType)] = [
        "length": ([.value], .value),
        "count": ([.nodes], .value),
        "match": ([.value, .value], .logical),
        "search": ([.value, .value], .logical),
        "value": ([.nodes], .value),
    ]

    static func resultType(of call: JSONPath.FunctionCall) -> ResultType? {
        signatures[call.name]?.result
    }

    /// RFC 9535 §2.4.3 well-typedness.
    static func typeCheck(_ call: JSONPath.FunctionCall, at position: Int) throws(JSONPath.ParseError) {
        guard let signature = signatures[call.name] else {
            throw JSONPath.ParseError(message: "Unknown function '\(call.name)'", position: position)
        }
        guard signature.parameters.count == call.arguments.count else {
            throw JSONPath.ParseError(
                message:
                    "\(call.name)() expects \(signature.parameters.count) argument(s), got \(call.arguments.count)",
                position: position)
        }
        for (parameter, argument) in zip(signature.parameters, call.arguments) {
            let ok: Bool
            switch (parameter, argument) {
            case (.value, .literal): ok = true
            case (.value, .query(let query)): ok = query.isSingular
            case (.value, .function(let inner)): ok = resultType(of: inner) == .value
            case (.value, .logical): ok = false
            case (.logical, .logical), (.logical, .query): ok = true
            case (.logical, .function(let inner)): ok = resultType(of: inner) != .value
            case (.logical, .literal): ok = false
            case (.nodes, .query): ok = true
            case (.nodes, .function(let inner)): ok = resultType(of: inner) == .nodes
            case (.nodes, _): ok = false
            }
            guard ok else {
                throw JSONPath.ParseError(
                    message: "Invalid argument \(argument.rfcDescription) for \(call.name)()", position: position)
            }
        }
    }

    private static func evaluateValueArgument(
        _ argument: JSONPath.FunctionArgument, current: JSONValue, root: JSONValue, jayway: JaywayEvaluator?,
        regexes: RegexCache
    ) throws(JSONPath.EvaluationError) -> JSONValue? {
        switch argument {
        case .literal(let value, _):
            return value
        case .query(let query):
            if let jayway {
                if query.isDefinite { return try jayway.definiteValue(query, current: current) }
                let nodes = try jayway.evaluate(query, current: current)
                return nodes.count == 1 ? nodes[0].value : nil
            }
            return try RFC9535Evaluator(root: root, regexes: regexes).singleNodeValue(query, current: current)
        case .function(let inner):
            if resultType(of: inner) == .logical {
                _ = try evaluateLogical(inner, current: current, root: root, jayway: jayway, regexes: regexes)
                return nil
            }
            return try evaluateValue(inner, current: current, root: root, jayway: jayway, regexes: regexes)
        case .logical:
            return nil
        }
    }

    /// Evaluates unused or non-well-typed arguments (possible in Jayway filters and path functions) so any
    /// `EvaluationError` still propagates in left-to-right order without allocating on well-typed calls.
    private static func drainArguments(
        _ arguments: ArraySlice<JSONPath.FunctionArgument>, current: JSONValue, root: JSONValue,
        jayway: JaywayEvaluator?, regexes: RegexCache
    ) throws(JSONPath.EvaluationError) {
        for argument in arguments {
            switch argument {
            case .literal:
                break
            case .query(let query):
                if let jayway {
                    _ = try jayway.countNodes(query, current: current)
                } else {
                    _ = try RFC9535Evaluator(root: root, regexes: regexes).countNodes(query, current: current)
                }
            case .function(let inner):
                if resultType(of: inner) == .logical {
                    _ = try evaluateLogical(inner, current: current, root: root, jayway: jayway, regexes: regexes)
                } else {
                    _ = try evaluateValue(inner, current: current, root: root, jayway: jayway, regexes: regexes)
                }
            case .logical:
                // Both `JaywayEvaluator.accept` and `RFC9535Evaluator.test` are pure and non-throwing.
                break
            }
        }
    }

    /// Evaluates a ValueType function (`length`, `count`, `value`). `nil` is "Nothing".
    static func evaluateValue(
        _ call: JSONPath.FunctionCall, current: JSONValue, root: JSONValue, jayway: JaywayEvaluator?,
        regexes: RegexCache
    ) throws(JSONPath.EvaluationError) -> JSONValue? {
        switch call.name {
        case "length":
            guard let first = call.arguments.first else { return nil }
            let value = try evaluateValueArgument(
                first, current: current, root: root, jayway: jayway, regexes: regexes)
            if call.arguments.count > 1 {
                try drainArguments(
                    call.arguments.dropFirst(), current: current, root: root, jayway: jayway, regexes: regexes)
            }
            guard let value else { return nil }
            switch value {
            case .string(let s): return .integer(s.unicodeScalars.count)
            case .array(let a): return .integer(a.count)
            case .object(let o): return .integer(o.count)
            default: return nil
            }
        case "count":
            guard case .query(let query)? = call.arguments.first else {
                if !call.arguments.isEmpty {
                    try drainArguments(
                        call.arguments[...], current: current, root: root, jayway: jayway, regexes: regexes)
                }
                return nil
            }
            let count: Int
            if let jayway {
                count = try jayway.countNodes(query, current: current)
            } else {
                count = try RFC9535Evaluator(root: root, regexes: regexes).countNodes(query, current: current)
            }
            if call.arguments.count > 1 {
                try drainArguments(
                    call.arguments.dropFirst(), current: current, root: root, jayway: jayway, regexes: regexes)
            }
            return .integer(count)
        case "value":
            guard case .query(let query)? = call.arguments.first else {
                if !call.arguments.isEmpty {
                    try drainArguments(
                        call.arguments[...], current: current, root: root, jayway: jayway, regexes: regexes)
                }
                return nil
            }
            let result: JSONValue?
            if let jayway {
                if query.isDefinite {
                    result = try jayway.definiteValue(query, current: current)
                } else {
                    let nodes = try jayway.evaluate(query, current: current)
                    result = nodes.count == 1 ? nodes[0].value : nil
                }
            } else {
                result = try RFC9535Evaluator(root: root, regexes: regexes).singleNodeValue(query, current: current)
            }
            if call.arguments.count > 1 {
                try drainArguments(
                    call.arguments.dropFirst(), current: current, root: root, jayway: jayway, regexes: regexes)
            }
            return result
        default:
            if !call.arguments.isEmpty {
                try drainArguments(
                    call.arguments[...], current: current, root: root, jayway: jayway, regexes: regexes)
            }
            throw JSONPath.EvaluationError("Function '\(call.name)' does not return a value")
        }
    }

    /// Evaluates a LogicalType function (`match`, `search`).
    static func evaluateLogical(
        _ call: JSONPath.FunctionCall, current: JSONValue, root: JSONValue, jayway: JaywayEvaluator?,
        regexes: RegexCache
    ) throws(JSONPath.EvaluationError) -> Bool {
        switch call.name {
        case "match", "search":
            guard call.arguments.count == 2 else {
                if !call.arguments.isEmpty {
                    try drainArguments(
                        call.arguments[...], current: current, root: root, jayway: jayway, regexes: regexes)
                }
                return false
            }
            let subjectValue = try evaluateValueArgument(
                call.arguments[0], current: current, root: root, jayway: jayway, regexes: regexes)
            let patternValue = try evaluateValueArgument(
                call.arguments[1], current: current, root: root, jayway: jayway, regexes: regexes)
            guard case .string(let subject)? = subjectValue, case .string(let pattern)? = patternValue,
                let regex = regexes.iRegexp(pattern, compile: { IRegexp.compile(pattern) })
            else { return false }
            if call.name == "match" {
                return (try? regex.wholeMatch(in: subject)) != nil
            }
            return (try? regex.firstMatch(in: subject)) != nil
        default:
            // NodesType results convert to LogicalType: non-empty means true.
            if let value = try evaluateValue(call, current: current, root: root, jayway: jayway, regexes: regexes) {
                return value.boolValue ?? true
            }
            return false
        }
    }
}

/// I-Regexp (RFC 9485) on top of Swift `Regex`.
enum IRegexp {
    /// Validates the I-Regexp subset and translates it to Swift regex syntax:
    /// `.` matches any character except `\n` and `\r`, and matching is done on Unicode scalars.
    static func compile(_ pattern: String) -> Regex<AnyRegexOutput>? {
        guard let translated = translate(pattern) else { return nil }
        return (try? Regex(translated))?.matchingSemantics(.unicodeScalar)
    }

    static func translate(_ pattern: String) -> String? {
        let scalars = Array(pattern.unicodeScalars)
        var output = ""
        var index = 0
        var inClass = false
        var depth = 0
        while index < scalars.count {
            let c = scalars[index]
            switch c {
            case "\\":
                guard index + 1 < scalars.count else { return nil }
                let e = scalars[index + 1]
                switch e {
                case "p", "P":
                    guard index + 2 < scalars.count, scalars[index + 2] == "{",
                        let close = scalars[(index + 2)...].firstIndex(of: "}")
                    else { return nil }
                    output.unicodeScalars.append(contentsOf: scalars[index...close])
                    index = close + 1
                    continue
                case "n", "r", "t", "\\", "|", ".", "-", "^", "?", "*", "+", "{", "}", "(", ")", "[", "]":
                    output.unicodeScalars.append(c)
                    output.unicodeScalars.append(e)
                    index += 2
                    continue
                default:
                    return nil  // not an I-Regexp escape
                }
            case "[":
                if inClass {
                    output += "\\["
                } else {
                    inClass = true
                    output += "["
                    if index + 1 < scalars.count, scalars[index + 1] == "^" {
                        output += "^"
                        index += 1
                    }
                }
            case "]":
                if inClass {
                    inClass = false
                    output += "]"
                } else {
                    output += "\\]"
                }
            case ".":
                output += inClass ? "." : "[^\\n\\r]"
            case "(":
                if inClass {
                    output += "\\("
                } else {
                    if index + 1 < scalars.count, scalars[index + 1] == "?" { return nil }  // no groups extensions
                    depth += 1
                    output += "(?:"
                }
            case ")":
                if inClass {
                    output += "\\)"
                } else {
                    depth -= 1
                    if depth < 0 { return nil }
                    output += ")"
                }
            case "^", "$":
                // Anchors outside character classes (as the compliance suite expects); literal inside.
                output += inClass ? "\\" + String(c) : String(c)
            default:
                output.unicodeScalars.append(c)
            }
            index += 1
        }
        guard !inClass, depth == 0 else { return nil }
        return output
    }
}
