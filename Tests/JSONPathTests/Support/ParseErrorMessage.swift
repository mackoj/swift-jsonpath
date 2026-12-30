import JSONPath

/// The message of the error compiling `expression` throws, or `nil` when it compiles. Tests assert on parse error
/// messages through it, as Sextant's validation tests do.
func parseErrorMessage(_ expression: String, dialect: JSONPath.Dialect = .rfc9535) -> String? {
    do {
        _ = try JSONPath(expression, dialect: dialect)
        return nil
    } catch {
        return error.message
    }
}
