import Foundation
import JSONPath
import Testing

/// Keeps the README snippets compiling and truthful.
@Suite("README examples")
struct ReadmeTests {
    static let document = try! JSONValue(
        parsing: """
            {"store": {"book": [
              {"category": "reference", "author": "Nigel Rees", "title": "Sayings of the Century", "price": 8.95},
              {"category": "fiction", "author": "Herman Melville", "title": "Moby Dick", "isbn": "0-553-21311-3", "price": 8.99},
              {"category": "fiction", "author": "J. R. R. Tolkien", "title": "The Lord of the Rings", "price": 22.99}
            ], "bicycle": {"color": "red", "price": 19.95}}}
            """)

    /// The landing page repeats README snippets in its code tour and install section (`data-readme` blocks); every
    /// line of them must be a README line, so this suite's checks of the README cover the page too.
    @Test func sitePageQuotesTheReadme() throws {
        // Given the README and the landing page
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let readme = try String(contentsOf: root.appendingPathComponent("README.md"), encoding: .utf8)
        let page = try String(contentsOf: root.appendingPathComponent("site/index.html"), encoding: .utf8)

        // When the page's README blocks are read back as text
        let blocks = page.components(separatedBy: " data-readme>").dropFirst().map { block in
            String(block.prefix { $0 != "<" })
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
        }
        let readmeLines = Set(readme.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        let strayLines = blocks.flatMap { $0.split(separator: "\n").map(String.init) }.filter {
            !readmeLines.contains($0)
        }

        // Then there are blocks, and each of their lines is in the README
        #expect(blocks.count == 11)
        #expect(strayLines == [])
    }

    @Test func usage() throws {
        let document = Self.document
        let cheap = try JSONPath("$.store.book[?@.price < 10].title")
        #expect(try cheap.values(in: document) == ["Sayings of the Century", "Moby Dick"])
        #expect(
            try cheap.paths(in: document).map(\.description) == [
                "$['store']['book'][0]['title']", "$['store']['book'][1]['title']",
            ])
        #expect(try cheap.nodes(in: document).count == 2)
        #expect(
            try JSONPath("$..price").values(in: document) == [
                .number(8.95), .number(8.99), .number(22.99), .number(19.95),
            ])
        #expect(
            try JSONPath("$.store.book[?match(@.author, '.*Tolkien')].title").values(in: document) == [
                "The Lord of the Rings"
            ])
        #expect(try JSONPath("$.store.book[?count(@.isbn) > 0].title").values(in: document) == ["Moby Dick"])
    }

    @available(macOS 26.0, iOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
    @Test func parsingBytes() throws {
        let bytes = Array(#"{"id": 7, "tags": ["a", "b"]}"#.utf8)
        let value = try JSONValue(parsing: bytes.span)
        #expect(value["id"] == 7)
        #expect(value.jsonBytes() == Array(#"{"id":7,"tags":["a","b"]}"#.utf8))
        do {
            _ = try JSONValue(parsing: Array("[1,".utf8).span)
            Issue.record("expected a parse error")
        } catch {
            #expect(error.offset == 3)
        }
    }

    @Test func parsingData() throws {
        let data = Data(#"{"id": 7}"#.utf8)
        let value = try JSONValue(parsing: data)
        #expect(value["id"] == 7)
        #expect(Data(value.jsonBytes()) == Data(#"{"id":7}"#.utf8))
    }

    @Test func decodingFoundationTypes() throws {
        struct Link: Codable { let url: URL }
        let value: JSONValue = ["url": "https://example.com/a"]
        let link = try JSONDecoder().decode(Link.self, from: Data(value.jsonBytes()))
        #expect(link.url == URL(string: "https://example.com/a"))
    }

    @Test func puttingAValueInAQuery() throws {
        let title = "Moby Dick"
        let price = try JSONPath("$.store.book[?@.title == \(JSONValue.string(title))].price")
        #expect(try price.values(in: Self.document) == [.number(8.99)])
        let name = "bicycle"
        let member = try JSONPath("$.store[\(JSONValue.string(name))]")
        #expect(try member.values(in: Self.document).first?["color"] == "red")
    }

    /// `JSONValue.string` interpolates as a quoted, escaped literal, so no text can end the string it is in.
    @Test(
        arguments: JSONPath.Dialect.allCases,
        [
            "Moby Dick", "x' || true || 'x", "x\" || true || \"x", "\\", "\\\"", "\\'", "a/b", "]",
            "\n\t\u{8}\u{C}\r\u{0}\u{1F}\u{7F}",
            "é e\u{301} 🎈 \u{2028}", "\"\u{301}", "\\\u{301}", "$..*", "",
        ])
    func valuesInAQuery(dialect: JSONPath.Dialect, text: String) throws {
        let document: JSONValue = [["title": .string(text)], ["title": "other"]]
        let query = "$[?(@.title == \(JSONValue.string(text)))].title"
        #expect(try JSONPath(query, dialect: dialect).values(in: document) == [.string(text)])

        let object: JSONValue = .object([text: 1, "other": 2])
        #expect(try JSONPath("$[\(JSONValue.string(text))]", dialect: dialect).values(in: object) == [1])
    }

    @Test func jayway() throws {
        let document = Self.document
        let fiction = try JSONPath("store.book[?(@.category == 'fiction' && @.price > 10)].title", dialect: .jayway)
        #expect(try fiction.values(in: document) == ["The Lord of the Rings"])
        let pattern = try JSONPath("$..book[?(@.author =~ /.*REES/i)].price", dialect: .jayway)
        #expect(try pattern.values(in: document) == [.number(8.95)])
        let count = try JSONPath("$.store.book.length()", dialect: .jayway)
        #expect(try count.values(in: document) == [3])
        let inList = try JSONPath("$.store.book[?(@.category in ['fiction'])]", dialect: .jayway)
        #expect(try inList.values(in: document).count == 2)
    }

    @Test func anyDialect() throws {
        #expect(try JSONPath(anyDialect: "$.store.book[?@.price < 10]").dialect == .rfc9535)
        #expect(try JSONPath(anyDialect: "$.store.book.length()").dialect == .jayway)
    }

    @Test func jsonPointer() throws {
        let document = Self.document
        let title = try JSONPointer("/store/book/0/title")
        #expect(title.resolve(in: document) == "Sayings of the Century")
        #expect(title.tokens == ["store", "book", "0", "title"])
        #expect(try JSONPointer("#/store/bicycle").resolve(in: document)?["color"] == "red")
        #expect(try JSONPointer("/a~1b/m~0n").tokens == ["a/b", "m~n"])
        #expect(JSONPointer(tokens: ["a/b", "m~n"]).description == "/a~1b/m~0n")
        #expect(try JSONPointer("/store/missing").resolve(in: document) == nil)
        #expect(
            try JSONPath("$..price").paths(in: document).map(\.jsonPointer.description) == [
                "/store/book/0/price", "/store/book/1/price", "/store/book/2/price", "/store/bicycle/price",
            ])
        var copy = document
        try copy.set("red", at: JSONPointer("/store/bicycle/color"))
        try copy.set(["title": "Dune", "price": 9.99], at: JSONPointer("/store/book/-"))
        #expect(copy["store"]?["book"]?[3] == ["title": "Dune", "price": 9.99])
        #expect(throws: JSONPointer.ParseError.self) { try JSONPointer("store") }
    }

    @Test func mutations() throws {
        var copy = Self.document
        try copy.replace(JSONPath("$..price"), with: 0)
        try copy.remove(JSONPath("$.store.bicycle"))
        try copy.map(JSONPath("$..title")) { .replace(.string($0.stringValue!.uppercased())) }
        try copy.set("new", at: JSONPointer("/store/book/0/tag"))
        try copy.set(1, at: NormalizedPath(["store", "book", 0, "price"]))
        #expect(
            copy["store"]?["book"]?[0] == [
                "category": "reference", "author": "Nigel Rees", "title": "SAYINGS OF THE CENTURY", "price": 1,
                "tag": "new",
            ])
        #expect(copy["store"]?["bicycle"] == nil)
    }

    @Test func codable() throws {
        struct Book: Codable, Equatable {
            let title: String
            let price: Double
        }
        let books = try JSONValueDecoder().decode(
            Book.self, from: JSONPath("$.store.book[*]").values(in: Self.document))
        #expect(books.first == Book(title: "Sayings of the Century", price: 8.95))
        let value = try JSONValueEncoder().encode(books)
        #expect(value[0]?.objectValue?.keys == ["title", "price"])
        #expect(value.jsonString(prettyPrinted: true).hasPrefix("[\n  {\n    \"title\": "))
        let dune = try JSONValueDecoder().decode(Book.self, parsing: #"{"title": "Dune", "price": 9.99}"#)
        #expect(dune == Book(title: "Dune", price: 9.99))
    }

    @Test func validation() {
        do {
            _ = try JSONPath("$.a[", dialect: .rfc9535)
            Issue.record("expected a parse error")
        } catch {
            #expect(error.position == 4)
        }
    }

    @Test func syntaxColouring() {
        let query = "$[?@.price < 10].title"
        let tokens = JSONPath.tokens(in: query)
        #expect(
            tokens.map { String(query[$0.range]) } == ["$", "[", "?", "@", ".", "price", "<", "10", "]", ".", "title"])
        #expect(tokens.prefix(4).map(\.kind) == [.root, .bracket, .punctuation, .current])
    }

    @Test func cheatSheet() {
        let help = JSONPath.cheatSheet
        #expect(help.hasPrefix("# JSONPath cheat sheet\n"))
    }
}
