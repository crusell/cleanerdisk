/// Names as the file system returned them: UTF-8 bytes, one length byte in front, in 4 MB chunks that never move.
/// Each distinct name is stored once; `intern` returns the offset of the stored copy.
final class Names {
    private static let chunkShift = 22
    private static let chunkSize = 1 << chunkShift

    private var chunks: [UnsafeMutablePointer<UInt8>] = []
    /// Where the next name goes, as an offset. Offset 0 is never used, so 0 can mean "empty" in the table.
    private var end = 1
    /// Open addressing, linear probing: name offsets keyed by hash.
    private var table = [UInt32](repeating: 0, count: 1 << 12)
    private var stored = 0

    init() {
        chunks.append(.allocate(capacity: Self.chunkSize))
    }

    deinit {
        for chunk in chunks { chunk.deallocate() }
    }

    func bytes(at offset: UInt32) -> UnsafeBufferPointer<UInt8> {
        let p = chunks[Int(offset) >> Self.chunkShift] + (Int(offset) & (Self.chunkSize - 1))
        return UnsafeBufferPointer(start: p + 1, count: Int(p.pointee))
    }

    func string(at offset: UInt32) -> String {
        String(decoding: bytes(at: offset), as: UTF8.self)
    }

    /// The offset of a stored name, without storing it.
    func find(_ name: String) -> UInt32? {
        let bytes = Array(name.utf8)
        return bytes.withUnsafeBufferPointer { name in
            let mask = table.count - 1
            var slot = Int(truncatingIfNeeded: Self.hash(name)) & mask
            while table[slot] != 0 {
                if self.bytes(at: table[slot]).elementsEqual(name) { return table[slot] }
                slot = (slot + 1) & mask
            }
            return nil
        }
    }

    func intern(_ name: UnsafeBufferPointer<UInt8>) -> UInt32 {
        precondition(name.count <= 255, "names are at most 255 bytes")
        let mask = table.count - 1
        var slot = Int(truncatingIfNeeded: Self.hash(name)) & mask
        while table[slot] != 0 {
            if bytes(at: table[slot]).elementsEqual(name) { return table[slot] }
            slot = (slot + 1) & mask
        }
        let offset = store(name)
        table[slot] = offset
        stored += 1
        if stored * 2 > table.count { grow() }
        return offset
    }

    private func store(_ name: UnsafeBufferPointer<UInt8>) -> UInt32 {
        // A name never crosses into the next chunk.
        if (end & (Self.chunkSize - 1)) + name.count + 1 > Self.chunkSize { end = chunks.count << Self.chunkShift }
        if end >> Self.chunkShift == chunks.count { chunks.append(.allocate(capacity: Self.chunkSize)) }
        precondition(end + name.count + 1 <= Int(UInt32.max), "name arena is full")
        let p = chunks[end >> Self.chunkShift] + (end & (Self.chunkSize - 1))
        p.pointee = UInt8(name.count)
        if let base = name.baseAddress { (p + 1).update(from: base, count: name.count) }
        let offset = UInt32(end)
        end += name.count + 1
        return offset
    }

    private func grow() {
        let old = table
        table = [UInt32](repeating: 0, count: old.count * 2)
        let mask = table.count - 1
        for offset in old where offset != 0 {
            var slot = Int(truncatingIfNeeded: Self.hash(bytes(at: offset))) & mask
            while table[slot] != 0 { slot = (slot + 1) & mask }
            table[slot] = offset
        }
    }

    /// FNV-1a.
    private static func hash(_ bytes: UnsafeBufferPointer<UInt8>) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in bytes { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return h
    }
}
