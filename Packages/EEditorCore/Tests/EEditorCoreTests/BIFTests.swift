import Foundation
import Testing
@testable import EEditorCore

@Suite("BIFF V1")
struct BIFTests {
    static let sample = Synthetic.bif(
        files: [
            .init(index: 0, type: .twoDA, data: Array("2DA V1.0\n0\nA\nR 1\n".utf8)),
            .init(index: 7, type: .itm, data: Array("ITM V1  ".utf8)),
        ],
        tilesets: [.init(index: 1, tileCount: 2, tileSize: 4, data: [1, 2, 3, 4, 5, 6, 7, 8])]
    )

    @Test func readsFilesAndTilesets() throws {
        let bif = try BIF(source: MemorySource(Self.sample, name: "test.bif"))
        #expect(bif.files.count == 2)
        #expect(try bif.data(fileIndex: 7) == Array("ITM V1  ".utf8))
        let twoDA = try #require(try bif.data(fileIndex: 0))
        #expect(try TwoDA(bytes: twoDA).value(row: "R", column: "A") == "1")
        #expect(try bif.data(tilesetIndex: 1) == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(try bif.data(fileIndex: 99) == nil)
        #expect(try bif.data(tilesetIndex: 9) == nil)
    }

    @Test func badEntryOnlyFailsItself() throws {
        var bytes = Self.sample
        // Second file entry's size → huge.
        let sizeField = BIF.headerSize + BIF.fileEntrySize + 8
        bytes.replaceSubrange(sizeField ..< sizeField + 4, with: [0xFF, 0xFF, 0xFF, 0x0F])
        let bif = try BIF(source: MemorySource(bytes, name: "test.bif"))
        #expect(try bif.data(fileIndex: 0) != nil)
        #expect(throws: FormatError.self) { try bif.data(fileIndex: 7) }
    }

    @Test func rejectsCompressedAndBadFiles() throws {
        let bifc = Synthetic.bif(files: [], signature: "BIFCV1.0")
        #expect(throws: FormatError.unsupported(format: "BIFF V1 (c.bif)", reason: "compressed BIF ('BIFC')")) {
            try BIF(source: MemorySource(bifc, name: "c.bif"))
        }
        #expect(throws: FormatError.self) { try BIF(source: MemorySource(Array(Self.sample.prefix(10)), name: "t")) }
        var bytes = Self.sample
        bytes[0] = UInt8(ascii: "X")
        #expect(throws: FormatError.self) { try BIF(source: MemorySource(bytes, name: "t")) }
        // Entry table past EOF.
        bytes = Self.sample
        bytes.replaceSubrange(0x10 ..< 0x14, with: [0xF0, 0xFF, 0x00, 0x00])
        #expect(throws: FormatError.self) { try BIF(source: MemorySource(bytes, name: "t")) }
        // Absurd file count.
        bytes = Self.sample
        bytes.replaceSubrange(0x08 ..< 0x0C, with: [0xFF, 0xFF, 0xFF, 0x7F])
        #expect(throws: FormatError.self) { try BIF(source: MemorySource(bytes, name: "t")) }
    }

    // MARK: Real game data: every KEY resource must resolve to an entry in its BIF.

    static func checkKEYAgainstBIFs(_ game: Game) throws {
        let root = try #require(game.installURL)
        let key = try KEY(contentsOf: root.appendingPathComponent("chitin.key"))
        var bifs: [BIF] = []
        for entry in key.bifs {
            let url = root.appendingPathComponent(entry.fileName.replacingOccurrences(of: "\\", with: "/"))
            bifs.append(try BIF(source: FileSource(url: url)))
        }
        var missing: [String] = []
        for resource in key.resources {
            let bif = bifs[resource.locator.bifIndex]
            let found: Bool
            if resource.locator.isTileset {
                found = bif.tilesets[resource.locator.tilesetIndex] != nil
            } else {
                found = bif.files[resource.locator.fileIndex].map { $0.type == resource.type } ?? false
            }
            if !found { missing.append("\(resource.name).\(resource.type)") }
        }
        #expect(missing.isEmpty, "\(missing.count) unresolved, e.g. \(missing.prefix(5))")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func realBGEE() throws { try Self.checkKEYAgainstBIFs(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func realBG2EE() throws { try Self.checkKEYAgainstBIFs(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func realIWDEE() throws { try Self.checkKEYAgainstBIFs(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func realPSTEE() throws { try Self.checkKEYAgainstBIFs(.pstee) }
}
