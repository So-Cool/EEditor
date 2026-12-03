import Testing
@testable import EEditorCore

@Suite("SAV V1.0")
struct SAVTests {
    static let area = Array(("AREAV1.0" + String(repeating: "x", count: 500)).utf8)
    static let worldmap = Array(("WMAPV1.0" + String(repeating: "y", count: 300)).utf8)

    static func sample() throws -> SAV {
        SAV(entries: [try SAVEntry(name: "AR0602.ARE", data: area), try SAVEntry(name: "WORLDMAP.WMP", data: worldmap)])
    }

    @Test func roundTrips() throws {
        let bytes = try Self.sample().serialize()
        let sav = try SAV(bytes: bytes)
        #expect(sav.entries.map(\.name) == ["AR0602.ARE", "WORLDMAP.WMP"])
        #expect(try sav.entries[0].data() == Self.area)
        #expect(sav.serialize() == bytes)
    }

    @Test func editingOneEntryLeavesTheOthersUntouched() throws {
        var sav = try SAV(bytes: try Self.sample().serialize())
        let worldmapBefore = sav.entries[1]
        let index = try #require(sav.entryIndex(named: "ar0602.are"))
        try sav.entries[index].setData(Array("AREAV1.0 changed".utf8))
        let reread = try SAV(bytes: sav.serialize())
        #expect(try reread.entry(named: "AR0602.ARE")?.data() == Array("AREAV1.0 changed".utf8))
        #expect(reread.entries[1] == worldmapBefore)
    }

    @Test func addAndRemoveEntries() throws {
        var sav = try Self.sample()
        sav.entries.append(try SAVEntry(name: "STORE01.STO", data: Array("STORV1.0".utf8)))
        sav.entries.remove(at: 0)
        let reread = try SAV(bytes: sav.serialize())
        #expect(reread.entries.map(\.name) == ["WORLDMAP.WMP", "STORE01.STO"])
    }

    @Test func keepsTrailingBytesAndRawNames() throws {
        // A name with junk after its NUL survives untouched.
        var w = ByteWriter()
        w.bytes(Array("SAV V1.0".utf8))
        let name: [UInt8] = Array("A.ARE".utf8) + [0, 0x41]
        let compressed = try Zlib.deflate([1, 2, 3])
        w.u32(UInt32(name.count)); w.bytes(name); w.u32(3); w.u32(UInt32(compressed.count)); w.bytes(compressed)
        w.bytes([0xEE, 0xEE])
        let sav = try SAV(bytes: w.bytes)
        #expect(sav.entries[0].name == "A.ARE")
        #expect(sav.serialize() == w.bytes)
    }

    @Test func corruptStreamFailsOnlyOnRead() throws {
        var sav = try Self.sample()
        var bytes = sav.serialize()
        // Flip a byte inside the first entry's compressed data.
        bytes[8 + 4 + 11 + 8 + 4] ^= 0xFF
        sav = try SAV(bytes: bytes)
        #expect(throws: FormatError.self) { try sav.entries[0].data() }
        #expect(try sav.entries[1].data() == Self.worldmap)
        #expect(sav.serialize() == bytes)
    }

    @Test func rejectsMalformedArchives() throws {
        let good = try Self.sample().serialize()
        #expect(throws: FormatError.self) { try SAV(bytes: Array("SAV V2.0".utf8)) }
        #expect(throws: FormatError.self) { try SAV(bytes: Array("XAV V1.0".utf8)) }

        var bad = good // compressed length past EOF
        bad.setU32(0xFFFF, at: 8 + 4 + 11 + 4)
        #expect(throws: FormatError.self) { try SAV(bytes: bad) }

        bad = good // name length absurd
        bad.setU32(100_000, at: 8)
        #expect(throws: FormatError.self) { try SAV(bytes: bad) }

        bad = good // declared size above the cap
        bad.setU32(UInt32(SAVEntry.maxUncompressedSize + 1), at: 8 + 4 + 11)
        #expect(throws: FormatError.self) { try SAV(bytes: bad) }

        bad = good // declared size wrong: opens, fails on read
        bad.setU32(UInt32(Self.area.count + 5), at: 8 + 4 + 11)
        #expect(throws: FormatError.self) { try SAV(bytes: bad).entries[0].data() }

        #expect(throws: FormatError.self) { try SAVEntry(name: "", data: []) }
    }
}
