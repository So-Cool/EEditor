import Foundation
import Testing
@testable import EEditorCore

@Suite("Save listing")
struct SaveListingTests {
    /// A BG:EE-style documents folder built from fixture copies.
    static func makeDocuments() throws -> URL {
        let root = try Synthetic.tempDirectory()
        let fm = FileManager.default
        func copy(_ fixture: Fixture, to path: String, modified: Date) throws {
            let destination = root.appendingPathComponent(path, isDirectory: true)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: fixture.directory, to: destination)
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: destination.appendingPathComponent("BALDUR.gam").path)
        }
        let day = TimeInterval(86_400)
        try copy(.bgeeMulticlass, to: "save/000000027-bg ee w-m-t", modified: Date(timeIntervalSince1970: 1_000 * day))
        try copy(.bgeeDualClass, to: "save/000000029-bg ee imoen dual", modified: Date(timeIntervalSince1970: 1_001 * day))
        try copy(.sodFullParty, to: "sodsave/000000028-new sod game", modified: Date(timeIntervalSince1970: 1_002 * day))
        try copy(.bgeeMulticlass, to: "mpsodsave/default", modified: Date(timeIntervalSince1970: 999 * day))
        // Not saves: a folder without a GAM, a stray file, a hidden folder.
        try fm.createDirectory(at: root.appendingPathComponent("save/not a save"), withIntermediateDirectories: true)
        try Synthetic.write([1, 2, 3], to: root.appendingPathComponent("save/readme.txt"))
        try copy(.bgeeMulticlass, to: "save/.hidden", modified: Date())
        // A truncated GAM: listed, but without header details.
        try Synthetic.write(Array("GAMEV2.0".utf8), to: root.appendingPathComponent("save/000000040-broken/BALDUR.gam"))
        return root
    }

    @Test func groupsSortingAndDetection() throws {
        let root = try Self.makeDocuments()
        defer { try? FileManager.default.removeItem(at: root) }
        let groups = SaveListing.scan(documentsFolder: root, game: .bgee)
        #expect(groups.map(\.kind) == [.singlePlayer, .sod, .sodMultiplayer]) // no mpsave folder

        let single = groups[0].entries
        // Newest first: "broken" was written just now, then imoen (day 1001), then w-m-t (day 1000).
        #expect(single.map(\.name) == ["broken", "bg ee imoen dual", "bg ee w-m-t"])
        let imoen = try #require(single.first { $0.name == "bg ee imoen dual" })
        #expect(imoen.slot == 29)
        #expect(imoen.version == "V2.0")
        #expect(imoen.screenshotURL != nil)
        #expect(imoen.portraitURL?.lastPathComponent == "PORTRT0.bmp")
        let broken = try #require(single.first { $0.name == "broken" })
        #expect(broken.version == nil)

        #expect(groups[1].entries.first?.campaign == "SOD")
        let unnumbered = try #require(groups[2].entries.first)
        #expect(unnumbered.slot == nil)
        #expect(unnumbered.name == "default")
    }

    @Test func otherGamesUseSaveAndMpsaveOnly() throws {
        let root = try Self.makeDocuments()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(SaveListing.scan(documentsFolder: root, game: .bg2ee).map(\.kind) == [.singlePlayer])
    }

    @Test func throneOfBhaalComesFromTheHeader() throws {
        let root = try Synthetic.tempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("save"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Fixture.bg2eeToBSorcerer.directory,
                                         to: root.appendingPathComponent("save/000000050-no suffix here"))
        let entry = try #require(SaveListing.scan(documentsFolder: root, game: .bg2ee).first?.entries.first)
        #expect(entry.isThroneOfBhaal)
    }

    @Test func missingFolderGivesNothing() {
        #expect(SaveListing.scan(documentsFolder: URL(fileURLWithPath: "/nonexistent"), game: .iwdee).isEmpty)
    }
}
