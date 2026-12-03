/// Little-endian field access inside fixed-size raw records (CRE header, effects).
/// Callers own the bounds: every record type validates its size on construction and only uses
/// constant offsets inside it.
extension Array where Element == UInt8 {
    func u8(at o: Int) -> UInt8 { self[o] }

    func u16(at o: Int) -> UInt16 { UInt16(self[o]) | UInt16(self[o + 1]) << 8 }

    func u32(at o: Int) -> UInt32 {
        UInt32(self[o]) | UInt32(self[o + 1]) << 8 | UInt32(self[o + 2]) << 16 | UInt32(self[o + 3]) << 24
    }

    func resRef(at o: Int) -> ResRef { ResRef(raw: Array(self[o ..< o + ResRef.size])) }

    mutating func setU8(_ v: UInt8, at o: Int) { self[o] = v }

    mutating func setU16(_ v: UInt16, at o: Int) {
        self[o] = UInt8(truncatingIfNeeded: v)
        self[o + 1] = UInt8(truncatingIfNeeded: v >> 8)
    }

    mutating func setU32(_ v: UInt32, at o: Int) {
        for i in 0 ..< 4 { self[o + i] = UInt8(truncatingIfNeeded: v >> (8 * i)) }
    }

    mutating func setResRef(_ r: ResRef, at o: Int) { replaceSubrange(o ..< o + ResRef.size, with: r.raw) }
}
