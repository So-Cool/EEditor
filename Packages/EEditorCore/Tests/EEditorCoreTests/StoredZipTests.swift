import Foundation
import Testing
@testable import EEditorCore

@Suite("Stored zip")
struct StoredZipTests {
    static let sample = Synthetic.zip([
        ("mod.key", Array("KEY V1  ".utf8)),
        ("override/SPWI112.SPL", Array("SPL V1  ".utf8)),
        ("override/nested/x.itm", [1]),
        ("lang/en_US/dialog.tlk", Array("TLK V1  ".utf8)),
    ])

    @Test func readsMembersCaseInsensitively() throws {
        let zip = try StoredZip(source: MemorySource(Self.sample, name: "t.zip"))
        #expect(zip.paths.count == 4)
        #expect(try zip.data("mod.key") == Array("KEY V1  ".utf8))
        #expect(try zip.data("OVERRIDE\\spwi112.spl") == Array("SPL V1  ".utf8))
        #expect(try zip.data("missing.bif") == nil)
        #expect(zip.paths(in: "override") == ["override/SPWI112.SPL"])
    }

    @Test func memberSourceIsRandomAccess() throws {
        let zip = try StoredZip(source: MemorySource(Self.sample, name: "t.zip"))
        let tlk = try #require(try zip.source(for: "lang/en_us/DIALOG.TLK"))
        #expect(tlk.size == 8)
        #expect(try tlk.read(offset: 4, count: 4) == Array("V1  ".utf8))
        #expect(throws: FormatError.self) { try tlk.read(offset: 6, count: 4) }
    }

    @Test func toleratesCommentAndPrefixData() throws {
        // A trailing comment, and a stub before the archive (offsets must be shifted).
        var bytes = Array(repeating: UInt8(0xAA), count: 37) + Self.sample
        bytes[bytes.count - 2] = 5
        bytes += Array("hello".utf8)
        let zip = try StoredZip(source: MemorySource(bytes, name: "t.zip"))
        #expect(try zip.data("mod.key") == Array("KEY V1  ".utf8))
    }

    @Test func rejectsUnsupportedOrBrokenArchives() throws {
        #expect(throws: FormatError.self) { try StoredZip(source: MemorySource(Array(repeating: 0, count: 100), name: "t")) }

        let deflated = Synthetic.zip([("a.bif", [1, 2, 3])], method: 8)
        let zip = try StoredZip(source: MemorySource(deflated, name: "d.zip"))
        #expect(throws: FormatError.unsupported(format: "ZIP (d.zip: a.bif)", reason: "compressed member (method 8)")) {
            try zip.data("a.bif")
        }

        // Corrupt local header signature.
        var bytes = Self.sample
        bytes[0] = 0
        let broken = try StoredZip(source: MemorySource(bytes, name: "b.zip"))
        #expect(throws: FormatError.self) { try broken.data("mod.key") }

        // Central directory offset past EOF.
        bytes = Self.sample
        let cdOffsetField = bytes.count - 6
        bytes.replaceSubrange(cdOffsetField ..< cdOffsetField + 4, with: [0xFF, 0xFF, 0xFF, 0x00])
        #expect(throws: FormatError.self) { try StoredZip(source: MemorySource(bytes, name: "b.zip")) }
    }

    @Test(.enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func realSoDZip() throws {
        let root = try #require(Game.sod.installURL)
        let zip = try StoredZip(source: FileSource(url: root.appendingPathComponent("dlc/sod-dlc.zip")))
        #expect(zip.paths.count > 1000)
        let key = try KEY(bytes: try #require(try zip.data("mod.key")))
        #expect(key.bifs.count == 40)
        // Every BIF the DLC KEY names opens, from the zip or else the base install
        // (mod.key lists data/PATCH27.bif, which only exists in the base data folder).
        for entry in key.bifs {
            let source: any ByteSource = try zip.source(for: entry.fileName)
                ?? FileSource(url: root.appendingPathComponent(entry.fileName))
            _ = try BIF(source: source)
        }
        #expect(!zip.paths(in: "override").isEmpty)
    }
}
