import Foundation
import JSONPath
import Testing

/// Keeps `JSONPath.cheatSheet` identical to `CHEATSHEET.md`, and every example in it truthful.
@Suite("Cheat sheet")
struct CheatSheetTests {
    static let markdown: String = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try! String(contentsOf: root.appendingPathComponent("CHEATSHEET.md"), encoding: .utf8)
    }()

    @Test func shipsTheMarkdownFile() {
        // Given the cheat sheet at the root of the repository
        let file = Self.markdown

        // Then the library's string is the file, byte for byte
        #expect(JSONPath.cheatSheet == file)
    }

    /// An example row holds a query, what it selects and its result, the first and last in backticks. A section whose
    /// heading says "both dialects" runs its rows in both, one that names Jayway in `jayway`, the others in `rfc9535`.
    @Test func examplesSelectWhatTheySay() throws {
        // Given the sample document and the example rows of the cheat sheet
        let markdown = JSONPath.cheatSheet
        let sample = markdown.components(separatedBy: "```json\n")[1].components(separatedBy: "```")[0]
        let document = try JSONValue(parsing: sample)
        var examples: [(query: String, dialect: JSONPath.Dialect, result: String)] = []
        var dialects: [JSONPath.Dialect] = [.rfc9535]
        for line in markdown.split(separator: "\n").map(String.init) {
            if line.hasPrefix("## ") {
                if line.contains("both dialects") {
                    dialects = [.rfc9535, .jayway]
                } else if line.contains("Jayway") {
                    dialects = [.jayway]
                } else {
                    dialects = [.rfc9535]
                }
            }
            guard line.hasPrefix("| `") else { continue }
            let cells = line.split(separator: "|").map {
                $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            }
            for dialect in dialects { examples.append((query: cells[0], dialect: dialect, result: cells[2])) }
        }

        // When each query runs on the sample document
        // Then it selects what its row says
        #expect(examples.count == 45)
        for example in examples {
            let expected = try JSONValue(parsing: example.result)
            let values = try JSONPath(example.query, dialect: example.dialect).values(in: document)
            #expect(values == expected.arrayValue, "\(example.query) (\(example.dialect))")
        }
    }
}
