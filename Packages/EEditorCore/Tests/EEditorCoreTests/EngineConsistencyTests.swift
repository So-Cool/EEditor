import Foundation
import Testing
@testable import EEditorCore

/// Fields the engine keeps in step, as every fixture shows: an edit to one keeps the other
/// (armour class, reputation), new records look like the engine's (proficiencies, known spells,
/// the innate row), and the selected weapon always makes sense.
@Suite("Keeping fields as the engine does")
struct EngineConsistencyTests {
    @Test("Natural and effective armour class stay equal")
    func armorClass() throws {
        var cre = try SkillTests.cre(.sodFullParty, 0)
        #expect(cre.header.naturalAC == cre.header.effectiveAC)
        cre.header.naturalAC = 3
        #expect(cre.header.naturalAC == 3 && cre.header.effectiveAC == 3)
    }

    @Test("Reputation goes to the protagonist's creature too, and only to it")
    func reputation() throws {
        var gam = try GAM(bytes: Fixture.iwdeePremadeParty.read("BALDUR.gam"))
        let protagonist = try #require(gam.party.indices.min { gam.party[$0].npc.partyOrder < gam.party[$1].npc.partyOrder })
        let others = gam.party.indices.filter { $0 != protagonist }.map { gam.party[$0].creature.cre?.header.reputation }
        gam.setReputation(150)
        #expect(gam.header.partyReputation == 150)
        #expect(gam.party[protagonist].creature.cre?.header.reputation == 150)
        #expect(gam.party.indices.filter { $0 != protagonist }.map { gam.party[$0].creature.cre?.header.reputation } == others)
    }

    @Test("A new proficiency is permanent even when modelled on a timing-1 one")
    func proficiencyTiming() throws {
        var cre = try SkillTests.cre(.bg2eeSoAHighLevelAbilities, 1)
        // The engine writes some 233s with timing 1 (this creature has one); make the model one so.
        let model = try #require(cre.effects.firstIndex { $0.opcode == 233 })
        cre.effects[model].timing = 1
        let unused = try #require((1 ... 120).first { id in !cre.effects.contains { $0.opcode == 233 && Int($0.parameter2 & 0xFFFF) == id } })
        cre.setProficiency(unused, ProficiencyStars(parameter1: 2))
        let added = try #require(cre.effects.last)
        #expect(added.opcode == 233 && added.timing == 9 && added.duration == 0)
    }

    @Test("A new known spell keeps the list in the engine's order (type, then level)")
    func knownSpellOrder() throws {
        var cre = try SkillTests.cre(.sodFullParty, 5) // Dynaheir: wizard spells and innate abilities
        try cre.addKnownSpell(ResRef("SPWI299"), level: 1, type: 1, spontaneous: false)
        let order = cre.knownSpells.map { ($0.type, $0.level) }
        #expect(zip(order, order.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(cre.knownSpells.contains { $0.resource == ResRef("SPWI299") })
    }

    @Test("An innate ability for a creature without an innate row gets the row, and a use")
    func innateRow() throws {
        var gam = try GAM(bytes: Fixture.bgeeDualClass.read("BALDUR.gam"))
        try gam.editCreature(partyIndex: 0) { cre in
            #expect(!cre.memorizationInfo.contains { $0.type == CRE.innateType })
            try cre.addKnownSpell(ResRef("SPCL999"), level: 0, type: CRE.innateType, spontaneous: false)
            let row = try #require(cre.memorizationInfo.last)
            #expect(cre.memorizationInfo.count == 17)
            #expect(row.type == CRE.innateType && row.memorizedCount == 1 && row.memorizable == 1 && row.memorizableAfterEffects == 1)
            #expect(cre.memorized(row: 16).map(\.resource) == [ResRef("SPCL999")])
        }
        let reread = try GAM(bytes: try gam.serialize())
        #expect(reread.party[0].creature.cre?.memorizationInfo.count == 17)
    }

    @Test(.enabled(if: Game.allCases.allSatisfy(\.isInstalled), "needs all four EEDITOR_*_DIR variables"),
          arguments: Fixture.allCases)
    func everySavedSelectionIsKept(_ fixture: Fixture) throws {
        let text = try CharacterDetailsTests.text(for: fixture)
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        for character in gam.party {
            guard var cre = character.creature.cre else { continue }
            let before = cre.itemSlots
            cre.keepSelectionValid(text: text)
            #expect(cre.itemSlots == before, "\(fixture): \(character.npc.name)'s selection was changed")
        }
    }

    @Test(.enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func selectionFollowsItems() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        // Jaheira: bullets in quiver 1 selected, fired by the sling in weapon 2.
        var jaheira = try SkillTests.cre(.sodFullParty, 3)
        #expect(jaheira.selectedWeaponSlot == 13)
        try jaheira.removeItem(fromSlot: 10) // the sling
        jaheira.keepSelectionValid(text: text)
        #expect(jaheira.selectedWeaponSlot == nil && jaheira.itemSlots[38] == 1000 && jaheira.itemSlots[39] == 0)
        // A selected ability the new item doesn't have: the fist.
        var edward = try SkillTests.cre(.sodFullParty, 0)
        let weapon = try #require(edward.selectedWeaponSlot)
        try edward.selectWeapon(slot: weapon, ability: 0, text: text)
        edward.itemSlots[39] = 7
        edward.keepSelectionValid(text: text)
        #expect(edward.itemSlots[38] == 1000)
    }
}
