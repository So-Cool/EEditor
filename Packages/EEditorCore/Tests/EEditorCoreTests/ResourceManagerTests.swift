import Foundation
import Testing
@testable import EEditorCore

@Suite("ResourceManager")
struct ResourceManagerTests {
    /// A tiny install exercising every layer:
    /// - base BIF: A.2DA, B/C/D/E/X.ITM ("base"), AR.TIS tileset; F.ITM lives in a corrupt BIF
    /// - override/: B.ITM, X.ITM ("root"); lang/en_US/override/: C.ITM, X.ITM ("lang")
    /// - dlc/test-dlc.zip: override/E.ITM ("dlc-override"); mod.key → D.ITM in DLC.BIF ("dlc"),
    ///   G.ITM in data/BASE.BIF via fallback to the install root; its own dialog.tlk
    static func makeInstall(withDLC: Bool = true) throws -> URL {
        let root = try Synthetic.tempDirectory()
        let base = Array("base".utf8)
        let twoDA = Array("2DA V1.0\n0\nVALUE\nROW 42\n".utf8)

        try Synthetic.write(Synthetic.key(
            bifs: ["data/BASE.BIF", "data/BROKEN.BIF", "data/MISSING.BIF"],
            resources: [
                .init(name: "A", type: .twoDA, bif: 0, file: 0),
                .init(name: "B", type: .itm, bif: 0, file: 1),
                .init(name: "C", type: .itm, bif: 0, file: 2),
                .init(name: "D", type: .itm, bif: 0, file: 3),
                .init(name: "E", type: .itm, bif: 0, file: 4),
                .init(name: "X", type: .itm, bif: 0, file: 5),
                .init(name: "AR", type: .tis, bif: 0, tileset: 1),
                .init(name: "F", type: .itm, bif: 1, file: 0),
                .init(name: "H", type: .itm, bif: 2, file: 0),
            ]), to: root.appendingPathComponent("chitin.key"))
        // Lower-case file name: the KEY says data/BASE.BIF.
        try Synthetic.write(Synthetic.bif(
            files: [
                .init(index: 0, type: .twoDA, data: twoDA),
                .init(index: 1, type: .itm, data: base), .init(index: 2, type: .itm, data: base),
                .init(index: 3, type: .itm, data: base), .init(index: 4, type: .itm, data: base),
                .init(index: 5, type: .itm, data: base), .init(index: 6, type: .itm, data: Array("g".utf8)),
            ],
            tilesets: [.init(index: 1, tileCount: 1, tileSize: 3, data: [7, 8, 9])]
        ), to: root.appendingPathComponent("data/base.bif"))
        try Synthetic.write(Array("garbage!".utf8), to: root.appendingPathComponent("data/BROKEN.BIF"))

        try Synthetic.write(Array("root".utf8), to: root.appendingPathComponent("override/B.ITM"))
        try Synthetic.write(Array("root".utf8), to: root.appendingPathComponent("override/x.itm"))
        try Synthetic.write(Array("lang".utf8), to: root.appendingPathComponent("lang/en_US/override/C.ITM"))
        try Synthetic.write(Array("lang".utf8), to: root.appendingPathComponent("lang/en_US/override/X.ITM"))
        try Synthetic.write(TLKTests.makeTLK(["base tlk"]), to: root.appendingPathComponent("lang/en_US/dialog.tlk"))

        if withDLC {
            let dlcKey = Synthetic.key(bifs: ["data/DLC.BIF", "data/BASE.BIF"], resources: [
                .init(name: "D", type: .itm, bif: 0, file: 0),
                .init(name: "G", type: .itm, bif: 1, file: 6),
            ])
            let dlcBIF = Synthetic.bif(files: [.init(index: 0, type: .itm, data: Array("dlc".utf8))])
            try Synthetic.write(Synthetic.zip([
                ("mod.key", dlcKey),
                ("data/DLC.BIF", dlcBIF),
                ("override/E.ITM", Array("dlc-override".utf8)),
                ("lang/en_US/dialog.tlk", TLKTests.makeTLK(["dlc tlk"])),
            ]), to: root.appendingPathComponent("dlc/test-dlc.zip"))
        }
        return root
    }

    static func text(_ rm: ResourceManager, _ name: String, _ type: ResourceType = .itm) throws -> String? {
        try rm.data(name, type).map { String(decoding: $0, as: UTF8.self) }
    }

    @Test func layeringOrder() throws {
        let root = try Self.makeInstall()
        defer { try? FileManager.default.removeItem(at: root) }
        let rm = try ResourceManager(installRoot: root)

        #expect(rm.dlcNames == ["test-dlc"])
        #expect(rm.problems.isEmpty)
        #expect(try Self.text(rm, "B") == "root")          // root override beats BIF
        #expect(try Self.text(rm, "c") == "lang")          // lang override beats BIF
        #expect(try Self.text(rm, "X") == "root")          // root override beats lang override
        #expect(try Self.text(rm, "D") == "dlc")           // DLC KEY beats base KEY
        #expect(try Self.text(rm, "E") == "dlc-override")  // DLC override beats base KEY
        #expect(try Self.text(rm, "G") == "g")             // DLC KEY BIF found in the install root
        #expect(try rm.twoDA("a")?.int(row: "ROW", column: "VALUE") == 42)
        #expect(try rm.data("AR", .tis) == [7, 8, 9])
        #expect(try rm.data("NOPE", .itm) == nil)
        #expect(!rm.contains("NOPE", .itm))

        if case let .overrideFile(url) = rm.location("B", .itm) {
            #expect(url.resolvingSymlinksInPath() == root.appendingPathComponent("override/B.ITM").resolvingSymlinksInPath())
        } else {
            Issue.record("B should come from override/")
        }
        #expect(rm.location("E", .itm) == .dlcOverride(dlc: "test-dlc", path: "override/E.ITM"))
        if case let .bif(key, bif, _) = rm.location("D", .itm) {
            #expect(key == "test-dlc/mod.key")
            #expect(bif == "data/DLC.BIF")
        } else {
            Issue.record("D should come from the DLC KEY")
        }
        #expect(try rm.tlk()?.string(0) == "dlc tlk")
        #expect(rm.names(of: .itm) == ["B", "C", "D", "E", "F", "G", "H", "X"])
        #expect(rm.names(of: .tis) == ["AR"])
    }

    @Test func withoutDLC() throws {
        let root = try Self.makeInstall(withDLC: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let rm = try ResourceManager(installRoot: root)
        #expect(rm.dlcNames.isEmpty)
        #expect(try Self.text(rm, "D") == "base")
        #expect(try Self.text(rm, "E") == "base")
        #expect(try rm.tlk()?.string(0) == "base tlk")
        #expect(try rm.tlk(female: true) == nil)
    }

    @Test func brokenOrMissingBIFOnlyFailsItsResources() throws {
        let root = try Self.makeInstall()
        defer { try? FileManager.default.removeItem(at: root) }
        let rm = try ResourceManager(installRoot: root)
        #expect(throws: FormatError.self) { try rm.data("F", .itm) }
        #expect(throws: (any Error).self) { try rm.data("H", .itm) }
        #expect(try Self.text(rm, "D") == "dlc")
    }

    @Test func unreadableDLCIsReportedNotFatal() throws {
        let root = try Self.makeInstall(withDLC: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try Synthetic.write(Array("not a zip".utf8), to: root.appendingPathComponent("dlc/bad.zip"))
        let rm = try ResourceManager(installRoot: root)
        #expect(rm.dlcNames.isEmpty)
        #expect(rm.problems.count == 1)
        #expect(try Self.text(rm, "D") == "base")
    }

    @Test func notAnInstallThrows() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: (any Error).self) { try ResourceManager(installRoot: root) }
    }

    // MARK: Real game data

    static func checkRealInstall(_ game: Game) throws {
        let rm = try ResourceManager(installRoot: try #require(game.installURL))
        #expect(rm.problems.isEmpty, "\(rm.problems)")
        for table in ["BACKSTAB", "DEXMOD"] {
            let t = try #require(try rm.twoDA(table), "\(table).2DA missing")
            #expect(!t.columns.isEmpty && !t.rows.isEmpty, "\(table).2DA has no data")
        }
        let tlk = try #require(try rm.tlk())
        #expect(tlk.count > 10_000)
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func realBGEE() throws { try Self.checkRealInstall(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func realBG2EE() throws { try Self.checkRealInstall(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func realIWDEE() throws { try Self.checkRealInstall(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func realPSTEE() throws { try Self.checkRealInstall(.pstee) }

    @Test(.enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func realSoDLayering() throws {
        let root = try #require(Game.sod.installURL)
        let rm = try ResourceManager(installRoot: root)
        #expect(rm.dlcNames == ["sod-dlc"])

        // Only in the DLC KEY, and in both: each must come from the DLC.
        for table in ["BDDIALOG", "CAMPAIGN"] {
            guard case let .bif(key, _, _) = rm.location(table, .twoDA) else {
                Issue.record("\(table).2DA should resolve from a KEY")
                continue
            }
            #expect(key == "sod-dlc/mod.key", "\(table).2DA came from \(key)")
            #expect(try rm.twoDA(table) != nil)
        }
        // The DLC's TLK supersedes the base one.
        let baseTLK = try TLK(contentsOf: root.appendingPathComponent("lang/en_US/dialog.tlk"))
        let tlk = try #require(try rm.tlk())
        #expect(tlk.count >= baseTLK.count)
    }
}
