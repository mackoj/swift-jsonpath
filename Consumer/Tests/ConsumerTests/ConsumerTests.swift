import JSONPath
import Testing

/// Everyday use of the library from another package, through its public API only.
struct ConsumerTests {
    let document: JSONValue

    init() throws {
        document = try JSONValue(
            parsing: #"""
                {"store": {"book": [
                    {"title": "Sayings of the Century", "price": 8.95},
                    {"title": "The Lord of the Rings", "price": 22.99}
                ]}}
                """#)
    }

    @Test func parsesJSON() throws {
        #expect(document["store"]?["book"]?[0]?["price"] == 8.95)
        #expect(throws: JSONValue.ParseError.self) { try JSONValue(parsing: "{") }
    }

    @Test func queriesWithRFC9535() throws {
        let cheap = try JSONPath("$.store.book[?@.price < 10].title")
        #expect(try cheap.values(in: document) == ["Sayings of the Century"])
        #expect(try cheap.paths(in: document).map(\.description) == ["$['store']['book'][0]['title']"])
    }

    @Test func queriesWithJayway() throws {
        let titles = try JSONPath("$.store.book[?(@.price > 10)].title", dialect: .jayway)
        #expect(try titles.values(in: document) == ["The Lord of the Rings"])
        #expect(try JSONPath("$.store.book.length()", dialect: .jayway).values(in: document) == [2])
    }

    @Test func resolvesAJSONPointer() throws {
        #expect(try JSONPointer("/store/book/1/title").resolve(in: document) == "The Lord of the Rings")
        #expect(try JSONPointer("/store/missing").resolve(in: document) == nil)
    }

    @Test func mutates() throws {
        var copy = document
        let replaced = try copy.replace(JSONPath("$.store.book[*].price"), with: 0)
        #expect(replaced == 2)
        try copy.set("red", at: JSONPointer("/store/color"))
        #expect(copy["store"]?["color"] == "red")
        #expect(document["store"]?["book"]?[0]?["price"] == 8.95)
    }

    @Test func handlesTypedErrorsWithoutCasting() throws {
        do {
            _ = try JSONPath("$.store.book[")
            Issue.record("expected a parse error")
        } catch {
            #expect(error.position == 13)
        }
        let average = try JSONPath("$.store.book[0].title.avg()", dialect: .jayway)
        do {
            _ = try average.values(in: document)
            Issue.record("expected an evaluation error")
        } catch {
            #expect(!error.message.isEmpty)
        }
        let pastTheEnd = try JSONPointer("/store/book/9")
        var copy = document
        do {
            try copy.set(0, at: pastTheEnd)
            Issue.record("expected a mutation error")
        } catch {
            #expect(error.message.contains("/store/book/9"))
        }
    }

    @Test func sharesACompiledQueryAndADocumentAcrossTasks() async throws {
        let titles = try JSONPath("$.store.book[*].title")
        let document = document
        let results = try await withThrowingTaskGroup(of: [JSONValue].self) { group in
            for _ in 0..<16 {
                group.addTask { try titles.values(in: document) }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(results.count == 16)
        #expect(results.allSatisfy { $0 == ["Sayings of the Century", "The Lord of the Rings"] })
    }
}
