#if SERIALIZATION
import Benchmark
import JSONPath
import JSONPathSerialization
import NewCodable

/// `Book` for swift-serialization: the same fields, conformances from `@CommonCodable` instead of Codable.
@CommonCodable
struct CommonBook {
    @CommonCodable
    struct Review {
        var stars: Int
        var by: String
        var tags: [String?]?
    }
    var category: String
    var author: String
    var title: String
    var isbn: String
    var price: Double
    var available: Bool
    var reviews: [Review]
}

/// The store, typed, both ways: from JSON text straight to Swift values.
struct Store: Codable {
    struct Shelves: Codable { var book: [Book] }
    var store: Shelves
}

@CommonCodable
struct CommonStore {
    @CommonCodable
    struct Shelves { var book: [CommonBook] }
    var store: Shelves
}

/// The Codable benchmarks again through swift-serialization, and `JSONValue` read and written by swift-serialization's
/// JSON coders against the package's own parser and printer.
func serializationBenchmarks(books: [JSONValue]) {
    // Between typed values and `JSONValue`: the bridges alone.
    Benchmark("Common: decode books, large") { _ in
        blackHole(try CommonJSONValueDecoder().decode(CommonBook.self, from: books))
    }
    let decoded = try! CommonJSONValueDecoder().decode(CommonBook.self, from: books)
    Benchmark("Common: encode books, large") { _ in
        for book in decoded { blackHole(try CommonJSONValueEncoder().encode(book)) }
    }

    // JSON text to and from `JSONValue`.
    Benchmark("NewJSONDecoder: parse JSON from a span, large") { benchmark in
        let bytes = Array(Fixtures.largeText.utf8)
        benchmark.startMeasurement()
        blackHole(try NewJSONDecoder().decode(JSONValue.self, from: bytes.span.bytes))
    }
    Benchmark("NewJSONEncoder: print JSON, large") { _ in
        blackHole(try NewJSONEncoder().encode(Fixtures.large) { $0.byteCount })
    }

    // JSON text to typed values: through `JSONValue`, or straight from the bytes.
    Benchmark("Decode store from text, large") { benchmark in
        let bytes = Array(Fixtures.largeText.utf8)
        benchmark.startMeasurement()
        blackHole(try JSONValueDecoder().decode(Store.self, from: JSONValue(parsing: bytes.span)))
    }
    Benchmark("NewJSONDecoder: decode store from text, large") { benchmark in
        let bytes = Array(Fixtures.largeText.utf8)
        benchmark.startMeasurement()
        blackHole(try NewJSONDecoder().decode(CommonStore.self, from: bytes.span.bytes))
    }
}
#endif
