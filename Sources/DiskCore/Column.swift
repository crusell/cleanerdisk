/// A growable column of fixed-size values in chunks of 2^18 entries. A chunk is allocated when it is reached and is
/// never moved, so growing never copies what is already stored.
final class Column<Element: BitwiseCopyable> {
    static var chunkShift: Int { 18 }
    static var chunkSize: Int { 1 << chunkShift }

    private var chunks: [UnsafeMutablePointer<Element>] = []
    private(set) var count = 0

    deinit {
        for chunk in chunks { chunk.deallocate() }
    }

    func append(_ value: Element) {
        if count >> Self.chunkShift == chunks.count {
            chunks.append(.allocate(capacity: Self.chunkSize))
        }
        chunks[count >> Self.chunkShift][count & (Self.chunkSize - 1)] = value
        count += 1
    }

    subscript(index: Int) -> Element {
        get {
            precondition(index < count, "no such node")
            return chunks[index >> Self.chunkShift][index & (Self.chunkSize - 1)]
        }
        set {
            precondition(index < count, "no such node")
            chunks[index >> Self.chunkShift][index & (Self.chunkSize - 1)] = newValue
        }
    }
}
