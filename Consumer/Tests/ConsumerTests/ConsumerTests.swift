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
}
