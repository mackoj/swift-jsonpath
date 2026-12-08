import Benchmark
import Foundation
import Hitch
import JSONPath
import RBBJSON
import Sextant
import SwiftPath

/// The README's bookstore with 5,000 books, each with nested reviews: about 1.4 MB of JSON. The same document as
/// `Benchmarks/`, so the numbers line up with the library's own benchmarks.
let storeText: String = {
    let categories = ["reference", "fiction", "poetry", "history"]
    let items = (0..<5_000).map { index in
        """
        {"category": "\(categories[index % categories.count])", "author": "Author \(index % 97)", \
        "title": "Title \(index) \\u00e9\\n", "isbn": "0-\(index)-21311-3", "price": \(Double(index % 40) + 0.99), \
        "available": \(index % 3 != 0), "reviews": [{"stars": \(index % 5 + 1), "by": "r\(index)"}, \
        {"stars": \((index + 2) % 5 + 1), "by": "s\(index)", "tags": ["a", "b", null]}]}
        """
    }
    return """
        {"store": {"book": [\(items.joined(separator: ","))], \
        "bicycle": {"color": "red", "price": 399.99}}, "expensive": 10}
        """
}()
let storeData = Data(storeText.utf8)

/// The three queries every library runs, each written in that library's syntax. SwiftPath has no descendant segment.
enum Query: String, CaseIterable {
    case children = "$.store.book[*].author"
    case descendants = "$..author"
    case filter = "$.store.book[?(@.price < 10 && @.category == 'fiction')].title"

    var title: String {
        switch self {
        case .children: "children"
        case .descendants: "descendants"
        case .filter: "filter"
        }
    }

    /// How many values the query selects in the store: each library is checked against it before it is measured.
    var expectedCount: Int {
        switch self {
        case .children, .descendants: 5_000
        case .filter: 375
        }
    }
}

/// A Codable model of the store, for decoding with `JSONValueDecoder` and with Foundation's `JSONDecoder`.
struct Store: Codable {
    struct Book: Codable {
        struct Review: Codable {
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
    struct Bicycle: Codable {
        var color: String
        var price: Double
    }
    struct Contents: Codable {
        var book: [Book]
        var bicycle: Bicycle
    }
    var store: Contents
    var expensive: Int
}

func check(_ count: Int, _ query: Query, _ library: String) {
    precondition(count == query.expectedCount, "\(library) selects \(count) values for \(query.rawValue)")
}

let benchmarks: @Sendable () -> Void = {
    // Safety: package-benchmark's `nonisolated(unsafe)` global, set once before any benchmark runs.
    Benchmark.defaultConfiguration = .init(
        metrics: [.wallClock, .mallocCountTotal, .peakMemoryResident],
        timeUnits: .microseconds,
        units: [.mallocCountTotal: .count],
        maxDuration: .seconds(2),
        maxIterations: 1_000
    )

    // MARK: Parse the text into each library's document

    Benchmark("Parse, swift-jsonpath") { _ in
        blackHole(try JSONValue(parsing: storeText))
    }
    Benchmark("Parse, Sextant") { _ in
        storeText.parsed { blackHole($0) }
    }
    // Foundation autoreleases what it allocates, and the benchmark runner never drains the pool between iterations:
    // without a pool of its own, each iteration's objects would add to the peak memory of the next.
    // SwiftPath queries what `JSONSerialization` returns.
    Benchmark("Parse, JSONSerialization (SwiftPath)") { _ in
        try autoreleasepool { blackHole(try JSONSerialization.jsonObject(with: storeData)) }
    }
    Benchmark("Parse, RBBJSON") { _ in
        try autoreleasepool { blackHole(try JSONDecoder().decode(RBBJSON.self, from: storeData)) }
    }

    // MARK: Decode a Codable model

    Benchmark("Decode, swift-jsonpath") { _ in
        blackHole(try JSONValueDecoder().decode(Store.self, parsing: storeText))
    }
    Benchmark("Decode, JSONDecoder") { _ in
        try autoreleasepool { blackHole(try JSONDecoder().decode(Store.self, from: storeData)) }
    }

    // MARK: Query a parsed document

    let document = try! JSONValue(parsing: storeText)
    let rbbDocument = try! JSONDecoder().decode(RBBJSON.self, from: storeData)
    for query in Query.allCases {
        let path = try! JSONPath(query.rawValue)
        check(try! path.values(in: document).count, query, "swift-jsonpath")
        Benchmark("Query \(query.title), swift-jsonpath") { _ in
            blackHole(try path.values(in: document))
        }

        let hitch = Hitch(string: query.rawValue)
        storeText.parsed { root in check(root?.query(elements: hitch)?.count ?? -1, query, "Sextant") }
        // Sextant's document lives only inside `parsed`, so the measurement leaves the parse out.
        Benchmark("Query \(query.title), Sextant") { benchmark in
            storeText.parsed { root in
                benchmark.startMeasurement()
                blackHole(root?.query(elements: hitch))
                benchmark.stopMeasurement()
            }
        }

        if query != .descendants {
            let swiftPath = JsonPath(query.rawValue)!
            // `JSONSerialization` output is not `Sendable`: it is parsed in each benchmark, outside the measurement.
            check((try! swiftPath.evaluate(with: storeData) as? [Any])?.count ?? -1, query, "SwiftPath")
            Benchmark("Query \(query.title), SwiftPath") { benchmark in
                try autoreleasepool {
                    let object = try JSONSerialization.jsonObject(with: storeData)
                    benchmark.startMeasurement()
                    blackHole(try swiftPath.evaluate(with: object))
                    benchmark.stopMeasurement()
                }
            }
        }

        // RBBJSON queries are Swift expressions, not strings.
        let rbbQuery: @Sendable (RBBJSON) -> [RBBJSON] =
            switch query {
            case .children: { Array($0.store.book[any: .child].author) }
            case .descendants: { Array($0[any: .descendantOrSelf].author) }
            case .filter:
                {
                    Array($0.store.book[matches: { $0.price < .number(10) && $0.category == .string("fiction") }].title)
                }
            }
        check(rbbQuery(rbbDocument).count, query, "RBBJSON")
        Benchmark("Query \(query.title), RBBJSON") { _ in
            blackHole(rbbQuery(rbbDocument))
        }
    }
}
