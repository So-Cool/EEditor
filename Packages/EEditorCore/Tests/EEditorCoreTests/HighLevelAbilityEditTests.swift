import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 7: taking and giving back HLAs, checked against what the game wrote in
/// `bg2ee/soa-high-level-abilities` (Kensai → thief with every thief HLA).
@Suite("Editing high-level abilities", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
struct HighLevelAbilityEditTests {
    private func setUp() throws -> (GameText, CRE, [GameText.HighLevelAbility]) {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        let cre = try #require(try GAM(bytes: Fixture.bg2eeSoAHighLevelAbilities.read("BALDUR.gam")).party[0].creature.cre)
        let table = try #require(text.highLevelAbilityTable(classID: cre.header.classID, kit: cre.header.kit))
        return (text, cre, table)
    }

    @Test("The table's limits: how often, what it needs, what rules it out")
    func tableColumns() throws {
        let (_, _, table) = try setUp()
        let entry = Dictionary(table.map { ($0.resref, $0) }, uniquingKeysWith: { a, _ in a })
        #expect(entry["SPCL915"]?.numAllowed == 1 && entry["SPCL910"]?.numAllowed == 16)
        #expect(entry["SPCL914"]?.prerequisites == ["SPCL913"])
        #expect(entry["SPCL919"]?.prerequisites == ["SPCL915"])
        #expect(entry["SPCL916"]?.excludedBy == ["SPCL916"])
        #expect(entry["SPCL910"]?.prerequisites == [] && entry["SPCL910"]?.excludedBy == [])
    }

    @Test("Use Any Item given back and taken again: the same effects as the game wrote")
    func passive() throws {
        let (text, original, table) = try setUp()
        let uai = try #require(table.first { $0.resref == "SPCL915" })
        let spell = try text.resources.spell("SPCL915")
        let stored = original.effects.filter { $0.parentResource?.name == "SPCL915" || ($0.opcode == 313 && $0.resource.name == "SPCL915") }
        #expect(stored.count == 2)

        var cre = original
        try cre.removeHighLevelAbility(uai, spell: spell)
        #expect(cre.effects.count == original.effects.count - 2)
        #expect(cre.highLevelAbilityPicks["SPCL915"] == nil)
        #expect(!cre.effects.contains { $0.opcode == 302 })

        let applied = try #require(stored.first { $0.opcode == 302 })
        try cre.addHighLevelAbility(uai, spell: spell, casterLevel: 24, gameTime: try #require(applied.timeApplied))
        #expect(Array(cre.effects.suffix(2)) == stored, "byte for byte, as the game wrote them")
        #expect(cre.highLevelAbilityPicks["SPCL915"] == 1)
        // Serializes and parses back.
        #expect(try CRE(bytes: cre.serialize()).effects == cre.effects)

        // A druid kit's AP_SPPR723 summons for a while: refused, nothing changed.
        let summon = GameText.HighLevelAbility(resref: "SPPR723", isPassive: true)
        let before = cre
        #expect(throws: HighLevelAbilityEditError.notPermanent("SPPR723")) {
            try cre.addHighLevelAbility(summon, spell: try text.resources.spell("SPPR723"), casterLevel: 24, gameTime: 0)
        }
        #expect(cre == before)
    }

    @Test("Innate HLAs: one use per pick; the spell goes with the last pick")
    func innate() throws {
        let (_, original, table) = try setUp()
        let spikeTrap = try #require(table.first { $0.resref == "SPCL910" }) // taken twice
        let row = try #require(original.memorizationRow(level: 0, type: 2))
        func uses(_ cre: CRE) -> Int { cre.memorized(row: row).filter { $0.resource.name == "SPCL910" }.count }
        func known(_ cre: CRE) -> Bool { cre.knownSpells.contains { $0.resource.name == "SPCL910" } }
        #expect(uses(original) == 2 && original.highLevelAbilityPicks["SPCL910"] == 2)

        var cre = original
        try cre.removeHighLevelAbility(spikeTrap, spell: nil)
        #expect(cre.highLevelAbilityPicks["SPCL910"] == 1 && uses(cre) == 1 && known(cre))
        try cre.removeHighLevelAbility(spikeTrap, spell: nil)
        #expect(cre.highLevelAbilityPicks["SPCL910"] == nil && uses(cre) == 0 && !known(cre))
        #expect(throws: HighLevelAbilityEditError.notTaken("SPCL910")) { try cre.removeHighLevelAbility(spikeTrap, spell: nil) }

        // Taken back twice: the known spell once, two uses, two records.
        try cre.addHighLevelAbility(spikeTrap, spell: nil, casterLevel: 41, gameTime: 0)
        try cre.addHighLevelAbility(spikeTrap, spell: nil, casterLevel: 41, gameTime: 0)
        #expect(cre.highLevelAbilityPicks["SPCL910"] == 2 && uses(cre) == 2)
        #expect(cre.knownSpells.filter { $0.resource.name == "SPCL910" }.count == 1)
        // The innate slots follow the uses, as the game keeps them.
        let info = cre.memorizationInfo[row]
        #expect(Int(info.memorizable) == Int(info.memorizedCount) && info.memorizedCount == original.memorizationInfo[row].memorizedCount)
        #expect(try CRE(bytes: cre.serialize()) == cre)
        // Given back entirely and taken again as often: the same content, in another order (the
        // spell, its uses and its records at the ends of their lists).
        #expect(cre != original && cre.hasSameContent(as: original))
        try cre.removeHighLevelAbility(spikeTrap, spell: nil)
        #expect(!cre.hasSameContent(as: original))
    }
}
