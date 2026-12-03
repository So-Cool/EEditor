import Foundation
import Testing
@testable import EEditorCore

@Suite("Discovery")
struct DiscoveryTests {
    static func fakeInstall(at url: URL, engineLua: String) throws {
        try Synthetic.write(Array("KEY V1  ".utf8), to: url.appendingPathComponent("chitin.key"))
        try Synthetic.write(Array(engineLua.utf8), to: url.appendingPathComponent("engine.lua"))
    }

    @Test func identifiesInstallsFromEngineLua() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let cases: [(String, GameID?)] = [
            ("engine_mode = 0 -- 0 = BGEE, 1 = BG2EE, 2 = IWDEE\n", .bgee),
            ("foo = 1\nengine_mode = 1 -- comment\n", .bg2ee),
            ("engine_mode = 2\n", .iwdee),
            ("engine_mode=3\n", .pstee),
            ("engine_mode = 9\n", nil),
            ("nothing here\n", nil),
        ]
        for (i, (lua, expected)) in cases.enumerated() {
            let dir = root.appendingPathComponent("game\(i)")
            try Self.fakeInstall(at: dir, engineLua: lua)
            #expect(GameInstall.identify(root: dir) == expected, "\(lua)")
        }
        // No chitin.key → not an install.
        let bare = root.appendingPathComponent("bare")
        try Synthetic.write(Array("engine_mode = 0\n".utf8), to: bare.appendingPathComponent("engine.lua"))
        #expect(GameInstall.identify(root: bare) == nil)
    }

    @Test func findsInstallsTwoLevelsDown() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.fakeInstall(at: root.appendingPathComponent("BG"), engineLua: "engine_mode = 0\n")
        try Self.fakeInstall(at: root.appendingPathComponent("G/Torment"), engineLua: "engine_mode = 3\n")
        try Self.fakeInstall(at: root.appendingPathComponent("a/b/c/TooDeep"), engineLua: "engine_mode = 1\n")
        let found = GameInstall.candidates(in: [root])
        #expect(found.map(\.game) == [.bgee, .pstee])
    }

    @Test(.enabled(if: Game.allCases.allSatisfy(\.isInstalled), "needs all four EEDITOR_*_DIR variables"))
    func findsTheRealInstalls() throws {
        let found = GameInstall.candidates()
        for (game, id) in [(Game.bgee, GameID.bgee), (.bg2ee, .bg2ee), (.iwdee, .iwdee), (.pstee, .pstee)] {
            let root = try #require(game.installURL).standardizedFileURL
            let install = try #require(found.first { $0.game == id && $0.root.standardizedFileURL == root },
                                       "\(id) at \(root.path)")
            #expect(install.appBundleURL != nil, "\(id) has no .app bundle")
        }
    }

    @Test func appBundleInsideTheInstall() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let install = GameInstall(game: .iwdee, root: root)
        #expect(install.appBundleURL == nil)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("IcewindDale.app/Contents"),
                                                withIntermediateDirectories: true)
        #expect(install.appBundleURL?.lastPathComponent == "IcewindDale.app")
    }

    // MARK: SaveGame

    @Test("Opens every fixture save", arguments: Fixture.allCases)
    func opensFixtures(_ fixture: Fixture) throws {
        let save = try SaveGame(at: fixture.directory)
        #expect(save.gam.party.count >= 1)
        #expect(save.savURL != nil)
        #expect(save.screenshotURL != nil)
        #expect(save.portraitURLs.count >= 1)
        #expect(try save.loadSAV()?.entries.isEmpty == false)
        // Opening the GAM file directly gives the same save.
        let viaFile = try SaveGame(at: fixture.directory.appendingPathComponent("BALDUR.gam"))
        #expect(viaFile.folder.standardizedFileURL == save.folder.standardizedFileURL)
    }

    @Test func slotAndNameFromTheFolderName() throws {
        let copy = try Fixture.bgeeMulticlass.copyToTemp()
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        let renamed = copy.deletingLastPathComponent().appendingPathComponent("000000027-bg ee w-m-t")
        try FileManager.default.moveItem(at: copy, to: renamed)
        let save = try SaveGame(at: renamed)
        #expect(save.slot == 27)
        #expect(save.name == "bg ee w-m-t")
    }

    @Test func guessesTheGame() throws {
        #expect(try SaveGame(at: Fixture.psteeNewGame.directory).guessGame() == .pstee)
        #expect(try SaveGame(at: Fixture.sodFullParty.directory).guessGame() == .bgee)
        #expect(try SaveGame(at: Fixture.bg2eeToBSorcerer.directory).guessGame() == .bg2ee)
        #expect(try SaveGame(at: Fixture.iwdeePremadeParty.directory).guessGame() == nil) // no hint in the GAM

        // Inside a ~/Documents-style game folder, the path decides.
        let copy = try Fixture.iwdeePremadeParty.copyToTemp()
        let parent = copy.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let saves = parent.appendingPathComponent("Icewind Dale - Enhanced Edition/save", isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        let moved = saves.appendingPathComponent("000000032-default")
        try FileManager.default.moveItem(at: copy, to: moved)
        #expect(try SaveGame(at: moved).guessGame() == .iwdee)
    }

    @Test func folderWithoutAGAMIsAnError() throws {
        let dir = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: (any Error).self) { try SaveGame(at: dir) }
    }
}
