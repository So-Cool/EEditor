import Testing
@testable import EEditorCore

@Suite("KEY V1")
struct KEYTests {
    static let sample = Synthetic.key(
        bifs: ["data/Default.bif", "data/AREA.BIF"],
        resources: [
            .init(name: "KITLIST", type: .twoDA, bif: 0, file: 3),
            .init(name: "sw1h01", type: .itm, bif: 0, file: 4),
            .init(name: "AR0602", type: .tis, bif: 1, tileset: 2),
        ]
    )

    @Test func parsesEntries() throws {
        let key = try KEY(bytes: Self.sample)
        #expect(key.bifs.map(\.fileName) == ["data/Default.bif", "data/AREA.BIF"])
        #expect(key.bifs[0].location == 1)
        #expect(key.resources.count == 3)

        let kitlist = try #require(key.resource(ResourceKey("kitlist", .twoDA)))
        #expect(kitlist.locator.bifIndex == 0)
        #expect(kitlist.locator.fileIndex == 3)
        #expect(!kitlist.locator.isTileset)

        let tis = try #require(key.resource(ResourceKey("AR0602", .tis)))
        #expect(tis.locator.bifIndex == 1)
        #expect(tis.locator.tilesetIndex == 2)
        #expect(tis.locator.isTileset)

        #expect(key.contains(ResourceKey("SW1H01", .itm)))
        #expect(!key.contains(ResourceKey("SW1H01", .spl)))
    }

    @Test func locatorBitSplitting() {
        let l = KEY.Locator(rawValue: 0xABC0_0000 | 0x3F << 14 | 0x3FFF)
        #expect(l.bifIndex == 0xABC)
        #expect(l.tilesetIndex == 0x3F)
        #expect(l.fileIndex == 0x3FFF)
    }

    @Test func rejectsMalformedFiles() throws {
        var bad = Self.sample
        bad[0] = UInt8(ascii: "Q")
        #expect(throws: FormatError.badSignature(format: KEY.format, found: "QEY ")) { try KEY(bytes: bad) }

        #expect(throws: FormatError.self) { try KEY(bytes: Array(Self.sample.prefix(20))) }
        // Resource table cut short.
        #expect(throws: FormatError.self) { try KEY(bytes: Array(Self.sample.dropLast(5))) }

        // Huge resource count.
        bad = Self.sample
        bad.replaceSubrange(0x0C ..< 0x10, with: [0xFF, 0xFF, 0xFF, 0x7F])
        #expect(throws: FormatError.self) { try KEY(bytes: bad) }

        // BIF name offset past EOF.
        bad = Self.sample
        bad.replaceSubrange(KEY.headerSize + 4 ..< KEY.headerSize + 8, with: [0xFF, 0xFF, 0x00, 0x00])
        #expect(throws: FormatError.self) { try KEY(bytes: bad) }
    }

    // MARK: Real game data

    static func checkRealKEY(_ game: Game) throws {
        let root = try #require(game.installURL)
        let key = try KEY(contentsOf: root.appendingPathComponent("chitin.key"))
        #expect(key.bifs.count > 50)
        #expect(key.resources.count > 10_000)
        for resource in key.resources {
            #expect(resource.locator.bifIndex < key.bifs.count, "\(resource.name) points at BIF \(resource.locator.bifIndex)")
        }
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func realBGEE() throws { try Self.checkRealKEY(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func realBG2EE() throws { try Self.checkRealKEY(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func realIWDEE() throws { try Self.checkRealKEY(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func realPSTEE() throws { try Self.checkRealKEY(.pstee) }
}
