import Testing
@testable import EEditorCore

@Suite("Binary primitives")
struct BinaryTests {
    @Test func readsLittleEndian() throws {
        var r = ByteReader([0x01, 0x34, 0x12, 0x78, 0x56, 0x34, 0x12, 0xFF, 0xFE, 0xFF, 0xFF, 0xFF], format: "test")
        #expect(try r.u8() == 0x01)
        #expect(try r.u16() == 0x1234)
        #expect(try r.u32() == 0x1234_5678)
        #expect(try r.i8() == -1)
        #expect(try r.i32() == -2)
        #expect(r.remaining == 0)
    }

    @Test func writerMatchesReader() throws {
        var w = ByteWriter()
        w.u8(0xAB)
        w.u16(0xBEEF)
        w.u32(0xDEAD_BEEF)
        w.i16(-3)
        w.i32(-123_456)
        w.resRef(ResRef("SPWI112"))
        #expect(w.count == 1 + 2 + 4 + 2 + 4 + 8)

        var r = ByteReader(w.bytes, format: "test")
        #expect(try r.u8() == 0xAB)
        #expect(try r.u16() == 0xBEEF)
        #expect(try r.u32() == 0xDEAD_BEEF)
        #expect(try r.i16() == -3)
        #expect(try r.i32() == -123_456)
        #expect(try r.resRef().name == "SPWI112")
    }

    @Test func truncatedReadThrows() throws {
        var r = ByteReader([0x01, 0x02, 0x03], format: "test")
        #expect(throws: FormatError.truncated(format: "test", offset: 0, needed: 4, available: 3)) {
            try r.u32()
        }
        // The cursor doesn't move on failure.
        #expect(r.offset == 0)
        #expect(try r.u16() == 0x0201)
    }

    @Test func seekPastEndThrows() throws {
        var r = ByteReader([0, 0], format: "test")
        try r.seek(to: 2)
        #expect(throws: FormatError.self) { try r.seek(to: 3) }
        #expect(throws: FormatError.self) { try r.seek(to: -1) }
    }

    @Test func regionChecksCatchOverflowAndHugeCounts() throws {
        let r = ByteReader(Array(repeating: 0, count: 100), format: "test")
        #expect(try r.checkRegion(offset: 20, count: 10, size: 8, field: "ok") == 80)
        #expect(throws: FormatError.outOfBounds(format: "test", field: "end", offset: 50, length: 80, fileSize: 100)) {
            try r.checkRegion(offset: 50, count: 10, size: 8, field: "end")
        }
        #expect(throws: FormatError.countTooLarge(format: "test", field: "huge", count: Int(UInt32.max))) {
            try r.checkRegion(offset: 0, count: Int(UInt32.max), size: 0x108, field: "huge")
        }
        #expect(throws: FormatError.self) {
            try r.checkRegion(offset: Int.max, count: 1, size: 1, field: "overflow")
        }
        #expect(throws: FormatError.self) {
            try r.checkRegion(offset: 0, count: Int.max, size: 2, field: "overflow")
        }
    }

    @Test func resRefPreservesBytesAfterNul() throws {
        let raw: [UInt8] = [0x41, 0x42, 0x00, 0x7A, 0x7A, 0x00, 0x13, 0x37]
        var r = ByteReader(raw, format: "test")
        let ref = try r.resRef()
        #expect(ref.name == "AB")
        #expect(ref.raw == raw)
        var w = ByteWriter()
        w.resRef(ref)
        #expect(w.bytes == raw)
    }

    @Test func resRefMatchingIsCaseInsensitive() {
        #expect(ResRef("spwi112").matches(ResRef("SPWI112")))
        #expect(!ResRef("SPWI112").matches(ResRef("SPWI113")))
        #expect(ResRef("").isEmpty)
        #expect(ResRef("TOOLONGNAME").name == "TOOLONGN")
    }
}
