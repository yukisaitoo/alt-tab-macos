import Foundation

/// A JSON array decoded one element at a time: an element that fails to decode is counted in `skipped` instead of
/// failing the whole array. Anything other than an array still fails.
struct LossyDecodableArray<Element: Decodable>: Decodable {
    let elements: [Element]
    let skipped: Int

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var elements = [Element]()
        var skipped = 0
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                elements.append(element)
            } else {
                // a failed decode leaves the container on the same element; decoding this consumes it
                _ = try container.decode(Skipped.self)
                skipped += 1
            }
        }
        self.elements = elements
        self.skipped = skipped
    }

    private struct Skipped: Decodable {
        init(from decoder: Decoder) throws {}
    }
}
