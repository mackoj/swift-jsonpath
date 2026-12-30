#if SERIALIZATION
import Benchmark
import JSONPath
import JSONPathSerialization
import Serialization
import SerializationJSON

@CommonSerializable
@CommonDeserializable
struct CommonBook {
    @CommonSerializable
    @CommonDeserializable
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

@CommonSerializable
@CommonDeserializable
struct CommonBicycle {
    var color: String
    var price: Double
}

@CommonSerializable
@CommonDeserializable
struct CommonStore {
    @CommonSerializable
    @CommonDeserializable
    struct Contents {
        var book: [CommonBook]
        var bicycle: CommonBicycle
    }

    var store: Contents
    var expensive: Int
}

func serializationBenchmarks(books: [JSONValue]) {
    let valueDecoder = CommonJSONValueDecoder()
    Benchmark("Decode books from JSONValue (swift-serialization)") { _ in
        blackHole(try valueDecoder.decode(CommonBook.self, from: books))
    }

    let decoded = try! valueDecoder.decode(CommonBook.self, from: books)
    let valueEncoder = CommonJSONValueEncoder()
    Benchmark("Encode books to JSONValue (swift-serialization)") { _ in
        blackHole(try valueEncoder.encode(decoded))
    }

    let bytes = Array(Fixtures.largeText.utf8)
    Benchmark("Decode store from text (swift-serialization)") { benchmark in
        benchmark.startMeasurement()
        blackHole(try JSONDeserializer().deserialize(CommonStore.self, from: bytes.span.bytes))
    }
    Benchmark("Parse JSON, large (swift-serialization)") { benchmark in
        benchmark.startMeasurement()
        blackHole(try JSONDeserializer().deserialize(JSONValue.self, from: bytes.span.bytes))
    }
    Benchmark("Print JSON as bytes, large (swift-serialization)") { _ in
        try JSONSerializer().serialize(Fixtures.large) { output in blackHole(output.byteCount) }
    }
}
#endif
