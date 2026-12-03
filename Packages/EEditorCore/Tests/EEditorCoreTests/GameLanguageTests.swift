import Foundation
import Testing
@testable import EEditorCore

/// Phase 4 milestone 4: every copy of a game, every save folder, and the language it's played in.
@Suite("Installs, save folders and languages")
struct GameLanguageTests {
    @Test func vendorFromTheInstallsFiles() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let steam = root.appendingPathComponent("steam"), gog = root.appendingPathComponent("gog")
        let gogRoot = root.appendingPathComponent("gog-root"), other = root.appendingPathComponent("other")
        try Synthetic.write(Array("228280".utf8), to: steam.appendingPathComponent("steam_appid.txt"))
        try Synthetic.write(Array("{}".utf8), to: gog.appendingPathComponent("Contents/Resources/goggame-1207666353.info"))
        try Synthetic.write(Array("{}".utf8), to: gogRoot.appendingPathComponent("goggame-1207666353.info"))
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        #expect(GameInstall(game: .bgee, root: steam).vendor == .steam)
        #expect(GameInstall(game: .bgee, root: gog).vendor == .gog)
        #expect(GameInstall(game: .bgee, root: gogRoot).vendor == .gog)
        #expect(GameInstall(game: .bgee, root: other).vendor == nil)
    }

    @Test func languagesAreTheFoldersWithATalkTable() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try Synthetic.write([0], to: root.appendingPathComponent("lang/en_US/dialog.tlk"))
        try Synthetic.write([0], to: root.appendingPathComponent("lang/de_DE/DIALOG.TLK"))
        try Synthetic.write([0], to: root.appendingPathComponent("lang/fr_FR/sounds/x.wav")) // no text
        #expect(GameInstall(game: .bgee, root: root).languages == ["de_DE", "en_US"])
        #expect(GameInstall(game: .bgee, root: root.appendingPathComponent("missing")).languages == [])
    }

    @Test func saveFoldersInDocumentsAndAppStoreContainers() throws {
        let home = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        let documents = home.appendingPathComponent("Documents/Baldur's Gate - Enhanced Edition")
        let store = home.appendingPathComponent("Library/Containers/com.beamdog.baldursgateenhancededition/Data/Documents/Baldur's Gate - Enhanced Edition")
        let unrelated = home.appendingPathComponent("Library/Containers/com.example.notes/Data/Documents/Baldur's Gate - Enhanced Edition")
        #expect(GameID.bgee.documentsFolderCandidates(home: home).isEmpty)
        for folder in [store, unrelated] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        #expect(GameID.bgee.documentsFolderCandidates(home: home).map(\.standardizedFileURL) == [store.standardizedFileURL])
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        // ~/Documents first: the Beamdog, GOG and Steam copies' folder.
        #expect(GameID.bgee.documentsFolderCandidates(home: home).map(\.standardizedFileURL)
            == [documents.standardizedFileURL, store.standardizedFileURL])
        #expect(GameID.bg2ee.documentsFolderCandidates(home: home).isEmpty)
    }

    @Test func languageFromBaldurLua() throws {
        #expect(GameLanguage.played(lua: "SetPrivateProfileString('Language','Text','de_DE')\n") == "de_DE")
        #expect(GameLanguage.played(lua: """
            SetPrivateProfileString('Graphics','Full Screen','0')
              SetPrivateProfileString("Language", "Text", "fr_FR")\r
            SetPrivateProfileString('Language','Text','pl_PL')
            """) == "pl_PL") // the last one counts
        #expect(GameLanguage.played(lua: "") == nil)
        #expect(GameLanguage.played(lua: "SetPrivateProfileString('Language','Voice','de_DE')") == nil)
        #expect(GameLanguage.played(lua: "SetPrivateProfileString('Language','Text','german')") == nil)
        #expect(GameLanguage.played(lua: "SetPrivateProfileString('Language','Text','de_DE") == nil) // unclosed
        #expect(GameLanguage.played(lua: "-- SetPrivateProfileString('Language','Text','de_DE')") == nil)

        let folder = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(GameLanguage.played(documentsFolder: folder) == nil)
        try Synthetic.write(Array("SetPrivateProfileString('Language','Text','de_DE')\n".utf8), to: folder.appendingPathComponent("Baldur.lua"))
        #expect(GameLanguage.played(documentsFolder: folder) == "de_DE")
    }

    @Test func textLanguageChoice() {
        let installed = ["de_DE", "en_US", "fr_FR"]
        #expect(GameLanguage.text(preferred: nil, played: "de_DE", installed: installed) == "de_DE")
        #expect(GameLanguage.text(preferred: "fr_FR", played: "de_DE", installed: installed) == "fr_FR")
        #expect(GameLanguage.text(preferred: "ja_JP", played: "de_DE", installed: installed) == "de_DE")
        #expect(GameLanguage.text(preferred: nil, played: "ja_JP", installed: installed) == "en_US")
        #expect(GameLanguage.text(preferred: nil, played: nil, installed: []) == "en_US")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func germanTextFromBGEE() throws {
        let install = GameInstall(game: .bgee, root: try #require(Game.bgee.installURL))
        #expect(install.languages.contains("de_DE") && install.languages.contains("en_US"))
        #expect(try GameText(install: install, language: "de_DE").string(10174) == "Kämpfer")
        #expect(try GameText(install: install, language: "en_US").string(10174) == "Fighter")
    }
}
