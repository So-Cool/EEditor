import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 8: GLOBAL variables and journal entries.
@Suite("Editing variables and the journal")
struct SaveEditTests {
    @Test("Setting a variable changes only its value bytes", arguments: Fixture.allCases)
    func setVariable(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        guard let variable = gam.globals.first else { return }
        try gam.setGlobal(variable.name.lowercased(), 12345) // names match in any case
        #expect(try gam.globals.count == GAM(bytes: original).globals.count)
        let written = try gam.serialize()
        #expect(written.count == original.count)
        let value = Int(gam.header.globalsOffset) + 0x28
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: Set(value ..< value + 4)))
        #expect(try GAM(bytes: written).globals.first?.intValue == 12345)
    }

    @Test("Adding a variable and removing it again gives back the saved file", arguments: Fixture.allCases)
    func addRemoveVariable(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        try gam.addGlobal("eeditor_test", -7)
        let added = try #require(try GAM(bytes: gam.serialize()).globals.last)
        #expect(added.name == "EEDITOR_TEST" && added.intValue == -7)
        #expect(added.raw.enumerated().allSatisfy { $0.offset < 0x20 || (0x28 ..< 0x2C).contains($0.offset) || $0.element == 0 })
        #expect(throws: SaveEditError.variableExists("EEDITOR_TEST")) { try gam.addGlobal("Eeditor_Test", 1) }
        gam.removeGlobal("EEDITOR_TEST")
        #expect(try gam.serialize() == original)
        #expect(throws: SaveEditError.badVariableName) { try gam.addGlobal("has space", 1) }
        #expect(throws: SaveEditError.badVariableName) { try gam.addGlobal(String(repeating: "A", count: 33), 1) }
    }

    @Test("Journal: change, remove, add; an added entry removed gives back the saved file")
    func journal() throws {
        let original = try Fixture.bg2eeSoAHighLevelAbilities.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        #expect(gam.journal.count == 2)
        // Entry 1 is a quest (section 1): completed, chapter 2, a day later.
        let time = gam.journal[1].time + 24 * 300 * 15
        try gam.updateJournal(at: 1, chapter: 2, kind: .completed, time: time)
        var reparsed = try GAM(bytes: gam.serialize())
        #expect(reparsed.journal[1].section == 2 && reparsed.journal[1].chapter == 2 && reparsed.journal[1].time == time)
        #expect(SaveDetails(gam: reparsed, text: nil).journal[1].kind == .completed)

        gam = try GAM(bytes: original)
        gam.addJournal(strref: 34089, chapter: 1, kind: .info, time: 31545)
        reparsed = try GAM(bytes: gam.serialize())
        #expect(reparsed.journal.last == JournalEntry(text: 34089, time: 31545, chapter: 1, readBy: 0xFF, section: 4, location: 0xFF))
        try gam.removeJournal(at: [2])
        #expect(try gam.serialize() == original)
        try gam.removeJournal(at: [0])
        #expect(try GAM(bytes: gam.serialize()).journal.count == 1)
        #expect(throws: SaveEditError.noSuchJournalEntry(5)) { try gam.removeJournal(at: [5]) }

        // A user note (section 0) stays a note.
        gam.journal[0].section = 0
        try gam.updateJournal(at: 0, chapter: 3, kind: .quest, time: 0)
        #expect(gam.journal[0].section == 0 && gam.journal[0].chapter == 3)
        #expect(SaveDetails.timeText(ticks: 31540) == "Day 0, hour 7")
    }

    @Test("Searching the game's text", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func search() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        let entry = try #require(text.string(34089)) // the fixture's information entry
        let word = try #require(entry.split(separator: " ").max { $0.count < $1.count }).trimmingCharacters(in: .punctuationCharacters)
        let found = text.searchStrings(word, limit: 5000)
        #expect(found.contains { $0.strref == 34089 })
        #expect(found.allSatisfy { $0.text.range(of: word, options: .caseInsensitive) != nil })
        #expect(text.searchStrings("34089").first?.strref == 34089, "a number finds that strref first")
        #expect(text.searchStrings("  ").isEmpty)
    }
}
