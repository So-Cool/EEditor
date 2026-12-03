import Foundation
import Testing
@testable import EEditorCore

@Suite("TLK V1")
struct TLKTests {
    // MARK: Synthetic files

    /// Builds a TLK with the given strings; `entryOverride` can corrupt an entry's offset/length.
    static func makeTLK(_ strings: [String], entryOverride: (index: Int, offset: UInt32, length: UInt32)? = nil) -> [UInt8] {
        var w = ByteWriter()
        w.bytes(Array("TLK V1  ".utf8))
        w.u16(0)
        w.u32(UInt32(strings.count))
        w.u32(UInt32(TLK.headerSize + strings.count * TLK.entrySize))
        var blob: [UInt8] = []
        for (i, s) in strings.enumerated() {
            var offset = UInt32(blob.count)
            var length = UInt32(s.utf8.count)
            if let o = entryOverride, o.index == i { offset = o.offset; length = o.length }
            w.u16(1)
            w.resRef(ResRef(""))
            w.u32(0)
            w.u32(0)
            w.u32(offset)
            w.u32(length)
            blob += Array(s.utf8)
        }
        w.bytes(blob)
        return w.bytes
    }

    @Test func readsStrings() throws {
        let tlk = try TLK(bytes: Self.makeTLK(["<NO TEXT>", "Imoen", "Minsc und Boo"]))
        #expect(tlk.count == 3)
        #expect(try tlk.string(1) == "Imoen")
        #expect(try tlk.string(2) == "Minsc und Boo")
        #expect(try tlk.string(3) == nil)
        #expect(try tlk.string(TLK.noString) == nil)
        #expect(try tlk.entry(1)?.hasText == true)
    }

    @Test func stopsAtEmbeddedNul() throws {
        let tlk = try TLK(bytes: Self.makeTLK(["Edward\0garbage"]))
        #expect(try tlk.string(0) == "Edward")
    }

    @Test func fallsBackToWindows1252() throws {
        var bytes = Self.makeTLK(["caf?"])
        bytes[bytes.count - 1] = 0xE9 // é in Windows-1252, invalid as lone UTF-8
        #expect(try TLK(bytes: bytes).string(0) == "café")
    }

    @Test func rejectsBadSignatureAndVersion() throws {
        var bytes = Self.makeTLK(["x"])
        bytes[0] = UInt8(ascii: "X")
        #expect(throws: FormatError.badSignature(format: TLK.format, found: "XLK ")) { try TLK(bytes: bytes) }

        bytes = Self.makeTLK(["x"])
        bytes[5] = UInt8(ascii: "3")
        #expect(throws: FormatError.unsupportedVersion(format: TLK.format, found: "V3  ")) { try TLK(bytes: bytes) }
    }

    @Test func rejectsTruncatedHeaderAndEntryTable() throws {
        let bytes = Self.makeTLK(["one", "two"])
        #expect(throws: FormatError.self) { try TLK(bytes: Array(bytes.prefix(10))) }
        #expect(throws: FormatError.self) { try TLK(bytes: Array(bytes.prefix(TLK.headerSize + TLK.entrySize))) }
    }

    @Test func badEntryOnlyFailsItsOwnLookup() throws {
        let bytes = Self.makeTLK(["good", "bad"], entryOverride: (1, 0xFFFF_FF00, 10))
        let tlk = try TLK(bytes: bytes)
        #expect(try tlk.string(0) == "good")
        #expect(throws: FormatError.self) { try tlk.string(1) }
    }

    // MARK: Real game data (skipped when the install env var is unset)

    static func checkRealTLK(_ game: Game) throws {
        let url = try #require(game.installURL).appendingPathComponent("lang/en_US/dialog.tlk")
        let tlk = try TLK(contentsOf: url)
        #expect(tlk.count > 10_000)
        #expect(tlk.stringDataOffset == TLK.headerSize + tlk.count * TLK.entrySize)
        var withText = 0
        for strref in 0 ..< StrRef(tlk.count) {
            if let s = try tlk.string(strref), !s.isEmpty { withText += 1 }
        }
        #expect(withText > tlk.count / 2)
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func realBGEE() throws { try Self.checkRealTLK(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func realBG2EE() throws { try Self.checkRealTLK(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func realIWDEE() throws { try Self.checkRealTLK(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func realPSTEE() throws { try Self.checkRealTLK(.pstee) }
}
