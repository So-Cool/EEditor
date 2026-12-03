import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 10: a character's voice set (GAM 0x158) and the sound strrefs it gives.
@Suite("Voice sets")
struct VoiceSetTests {
    @Test("The GAM field: read, written NUL-padded, round trip")
    func field() throws {
        let gam = try GAM(bytes: Fixture.bg2eeSoAVoiceNotes.read("BALDUR.gam"))
        #expect(gam.party[0].npc.voiceSet == "MALE1")
        #expect(gam.party[1].npc.voiceSet == "") // a joinable NPC
        var npc = gam.party[0].npc
        npc.voiceSet = "bdtpbe"
        #expect(npc.voiceSet == "BDTPBE")
        #expect(Array(npc.raw[0x158 ..< 0x160]) == Array("BDTPBE".utf8) + [0, 0])
        npc.voiceSet = "MALE1"
        #expect(npc == gam.party[0].npc)
    }

    @Test("Character creation's sound strrefs are CHARSND's column", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func slots() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAVoiceNotes)
        let cre = try SkillTests.cre(.bg2eeSoAVoiceNotes, 0)
        let male1 = try #require(text.voiceSlots("Male1"))
        #expect(male1[6] == 89035 && male1[1] == 0xFFFF_FFFF)
        // The "voice" save: every slot CHARSND has is the MALE1 column's.
        for (slot, strref) in male1 where slot != CRE.biographySlot { #expect(cre.header.strref(slot) == strref, "slot \(slot)") }
        // Applying BDTPBE gives its column (Sorian in the "test note" save: slots 1–3).
        var changed = cre
        changed.applyVoice(try #require(text.voiceSlots("BDTPBE")))
        #expect((1 ... 3).map { changed.header.strref($0) } == [103331, 103327, 103328])
        #expect(changed.header.strref(74) == cre.header.strref(74)) // the biography isn't a sound
        #expect(text.voiceSlots("MYVOICE") == nil)
    }

    @Test("The choices: sound files' stems, named where the game names them", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func choices() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAVoiceNotes)
        let voices = text.voiceSets(folders: text.soundFolders(documents: nil))
        #expect(voices.contains(VoiceSet(stem: "MALE1", name: "Male1")))
        #expect(voices.contains(VoiceSet(stem: "BDTPBE", name: "AoN: Baeloth")))
        #expect(voices.last?.stem.hasPrefix("BDTP") == true && voices.first?.stem.hasPrefix("BDTP") == false)
        // A folder of the player's own adds its stems.
        let own = FileManager.default.temporaryDirectory.appendingPathComponent("EEditorVoices-\(UUID().uuidString)/sounds")
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: own.deletingLastPathComponent()) }
        try Data().write(to: own.appendingPathComponent("MyVoicea.wav"))
        let withOwn = text.voiceSets(folders: text.soundFolders(documents: own.deletingLastPathComponent()))
        #expect(withOwn.contains(VoiceSet(stem: "MYVOICE", name: "MyVoice")))
    }

    @Test("An own strref the save doesn't hold shows the game's default biography", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func defaultBiography() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAVoiceNotes)
        let save = try SaveGame(at: Fixture.bg2eeSoAVoiceNotes.directory)
        let strings = try save.loadOverrides()
        // The protagonist's #74 is 0xF003B0, which the TOH doesn't have: the game shows its
        // default biography (seen in game).
        #expect(strings.string(0xF0_03B0) == nil)
        #expect(text.biography(0xF0_03B0, overrides: strings)?.hasPrefix("Your history is nearly as unknown as your future") == true)
        #expect(text.biography(3_000_000, overrides: strings) == "note one")
    }

    @Test("PST:EE has no voice sets", .enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func planescape() throws {
        let text = try CharacterDetailsTests.text(for: .psteeNewGame)
        #expect(text.voiceSets(folders: text.soundFolders(documents: nil)).isEmpty)
    }

    @Test("A copy written with a new voice and a biography of its own reads back; the rest of the SAV is untouched",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func writtenCopy() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAVoiceNotes)
        let temp = try Fixture.bg2eeSoAVoiceNotes.copyToTemp()
        let folder = temp.deletingLastPathComponent().appendingPathComponent("000000552-voice", isDirectory: true)
        try FileManager.default.moveItem(at: temp, to: folder)
        let save = try SaveGame(at: folder)
        var gam = save.gam
        var strings = try save.loadOverrides()
        let strref = strings.newCustomStrref(avoiding: [0xF0_03B0])
        #expect(strref == 0xF0_03B1) // above the protagonist's own (not in this TOH)
        strings.setString("Raised by wolves.\nThen by monks.", for: strref)
        let slots = try #require(text.voiceSlots("BDTPBE"))
        try gam.updateCreature(partyIndex: 0) { header in
            header.setStrref(CRE.biographySlot, strref)
            for (slot, value) in slots where slot != CRE.biographySlot { header.setStrref(slot, value) }
        }
        gam.party[0].npc.voiceSet = "BDTPBE"
        var sav = try #require(try save.loadSAV())
        let before = sav
        try sav.setMember(name: "DEFAULT.toh", data: strings.serialize())

        let copy = try SaveWriter.writeCopy(of: save, gam: gam, sav: sav)
        let reopened = try SaveGame(at: copy)
        let cre = try #require(reopened.gam.party[0].creature.cre)
        #expect(reopened.gam.party[0].npc.voiceSet == "BDTPBE")
        #expect(cre.header.strref(1) == 103331)
        #expect(try reopened.loadOverrides().string(cre.header.strref(CRE.biographySlot)) == "Raised by wolves.\nThen by monks.")
        #expect(try reopened.loadOverrides().string(3_000_000) == "note one") // the map notes stay
        let written = try #require(try reopened.loadSAV())
        #expect(written.entries.count == before.entries.count)
        for (a, b) in zip(written.entries, before.entries) where !a.name.uppercased().hasSuffix(".TOH") {
            #expect(a == b, "\(a.name)")
        }
    }
}
