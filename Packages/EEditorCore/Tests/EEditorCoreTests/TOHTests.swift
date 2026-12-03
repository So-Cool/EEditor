import Foundation
import Testing
@testable import EEditorCore

@Suite("TOH (EE)")
struct TOHTests {
    /// A TOH as the game lays it out: header, (strref, offset from the table) rows, texts.
    static func make(_ entries: [(StrRef, String)], unknown: UInt32 = 0) -> [UInt8] {
        var w = ByteWriter()
        w.bytes(Array("TLK ".utf8)); w.u32(2); w.u32(unknown); w.u32(UInt32(entries.count)); w.u32(0x14)
        var offset = entries.count * 8
        for (strref, text) in entries { w.u32(strref); w.u32(UInt32(offset)); offset += text.utf8.count + 1 }
        for (_, text) in entries { w.bytes(Array(text.utf8) + [0]) }
        return w.bytes
    }

    static func fixtureTOH(_ fixture: Fixture) throws -> [UInt8]? {
        let sav = try SAV(bytes: fixture.read("BALDUR.SAV"))
        return try sav.entries.first { $0.name.uppercased().hasSuffix(".TOH") }?.data()
    }

    @Test func readsEntries() throws {
        let toh = try TOH(bytes: Self.make([(0xF0_000D, "A custom biography."), (0xF0_000E, "Second")]))
        #expect(toh.string(0xF0_000D) == "A custom biography.")
        #expect(toh.string(0xF0_000E) == "Second")
        #expect(toh.string(1) == nil)
    }

    @Test func emptyAndMalformed() throws {
        #expect(try TOH(bytes: Self.make([])).entries.isEmpty)
        #expect(throws: FormatError.self) { try TOH(bytes: Array("XLK ".utf8) + Array(repeating: 0, count: 16)) }
        var truncated = Self.make([(1, "unterminated")])
        truncated.removeLast() // drop the NUL
        #expect(throws: FormatError.self) { try TOH(bytes: truncated) }
        var huge = Self.make([])
        huge.setU32(0x7FFF_FFFF, at: 12)
        #expect(throws: FormatError.self) { try TOH(bytes: huge) }
        var badOffset = Self.make([(1, "a"), (2, "b")])
        badOffset.setU32(0xFFFF, at: 0x14 + 12) // the second text's offset
        #expect(throws: FormatError.self) { try TOH(bytes: badOffset) }
        var badTable = Self.make([(1, "a")])
        badTable.setU32(0xFFFF, at: 16)
        #expect(throws: FormatError.self) { try TOH(bytes: badTable) }
    }

    @Test("Every save's overrides load", arguments: Fixture.allCases)
    func fixtureOverrides(_ fixture: Fixture) throws {
        _ = try SaveGame(at: fixture.directory).loadOverrides()
    }

    @Test("Round trip: unedited byte-identical, and the writer's own layout is the game's", arguments: Fixture.allCases)
    func roundTrip(_ fixture: Fixture) throws {
        guard let bytes = try Self.fixtureTOH(fixture) else { return }
        let toh = try TOH(bytes: bytes)
        #expect(toh.serialize() == bytes)
        #expect(toh.rebuilt() == bytes)
    }

    @Test("Map notes: a table of offsets, kept in the game's order")
    func mapNotes() throws {
        let toh = try TOH(bytes: try #require(try Self.fixtureTOH(.bg2eeSoAVoiceNotes)))
        #expect(toh.entries.map(\.strref) == [3_000_001, 3_000_002, 3_000_000])
        #expect(toh.string(3_000_000) == "note one")
        #expect(toh.string(3_000_001) == "note two")
        #expect(toh.string(3_000_002) == "note three")
    }

    @Test func editing() throws {
        let bytes = try #require(try Self.fixtureTOH(.bg2eeSoAVoiceNotes))
        var toh = try TOH(bytes: bytes)
        let saved = toh
        toh.setString("note two, longer now", for: 3_000_001)
        toh.setString("Écrit à la main.\nSecond line.", for: 0xF0_000D)
        let reread = try TOH(bytes: toh.serialize())
        #expect(reread.entries.map(\.strref) == [3_000_001, 3_000_002, 3_000_000, 0xF0_000D])
        #expect(reread.string(3_000_001) == "note two, longer now")
        #expect(reread.string(3_000_000) == "note one")
        #expect(reread.string(0xF0_000D) == "Écrit à la main.\nSecond line.")
        #expect(reread == toh)
        // Undone, it's equal to (and writes as) the file again.
        toh.setString("note two", for: 3_000_001)
        #expect(toh != saved) // the new biography is still there
        var undone = try TOH(bytes: bytes)
        undone.setString("x", for: 3_000_000)
        undone.setString("note one", for: 3_000_000)
        #expect(undone == saved && undone.serialize() == bytes)
    }

    @Test func customStrrefs() throws {
        #expect(TOH().newCustomStrref() == 0xF0_000D)
        let toh = try TOH(bytes: Self.make([(0xF0_000D, "a"), (3_000_000, "note"), (0xF0_0010, "b")]))
        #expect(toh.newCustomStrref() == 0xF0_0011)
        #expect(toh.newCustomStrref(avoiding: [0xF0_03B0, 74]) == 0xF0_03B1)
    }

    @Test func protagonistBiographyComesFromTheSave() throws {
        let save = try SaveGame(at: Fixture.bgeeMulticlass.directory)
        let toh = try save.loadOverrides()
        let cre = try #require(save.gam.party[0].creature.cre)
        let bio = try #require(toh.string(cre.header.strref(74)))
        #expect(bio.hasPrefix("Inspired by your foster father"))
    }

    @Test("Renaming a joinable NPC: an override of its name strings", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func renamingNPC() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAVoiceNotes)
        let gam = try GAM(bytes: Fixture.bg2eeSoAVoiceNotes.read("BALDUR.gam"))
        #expect(gam.nameStrrefs(partyIndex: 0).isEmpty) // the protagonist's name is in the record
        let refs = gam.nameStrrefs(partyIndex: 1)
        #expect(!refs.isEmpty)
        let original = PartyMemberSummary(index: 1, character: gam.party[1], text: text).name
        var strings = TOH()
        for ref in refs { strings.setString("Stranger", for: ref) }
        #expect(PartyMemberSummary(index: 1, character: gam.party[1], text: text, overrides: strings).name == "Stranger")
        #expect(PartyMemberSummary(index: 1, character: gam.party[1], text: text, overrides: TOH()).name == original)
    }
}
