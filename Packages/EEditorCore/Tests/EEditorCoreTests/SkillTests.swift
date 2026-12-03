import Foundation
import Testing
@testable import EEditorCore

@Suite("Skills and proficiencies")
struct SkillTests {
    static func cre(_ fixture: Fixture, _ member: Int) throws -> CRE {
        try #require(try GAM(bytes: fixture.read("BALDUR.gam")).party[member].creature.cre)
    }

    @Test("Proficiency stars, incl. a dual-class character's two 3-bit values")
    func proficiencyDecoding() throws {
        // Imoen, thief → mage: short sword 8 = mage 0, thief 1.
        #expect(try Self.cre(.bgeeDualClass, 1).proficiencies[91] == ProficiencyStars(active: 0, original: 1))
        // Kensai → thief: bastard sword 37 = 5 and 4.
        #expect(try Self.cre(.bg2eeSoAHighLevelAbilities, 0).proficiencies[89] == ProficiencyStars(active: 5, original: 4))
        // Jaheira, fighter/druid: plain stars.
        #expect(try Self.cre(.sodFullParty, 3).proficiencies[115] == ProficiencyStars(active: 2))
    }

    @Test("Setting proficiencies changes only their effects, and survives writing")
    func setProficiencies() throws {
        var gam = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam"))
        let before = try #require(gam.party[3].creature.cre)
        try gam.editCreature(partyIndex: 3) { cre in
            cre.setProficiency(115, ProficiencyStars(active: 3))   // changed
            cre.setProficiency(93, ProficiencyStars(active: 1))    // added (two-handed sword)
            cre.setProficiency(95, ProficiencyStars(active: 0))    // removed
        }
        let reread = try GAM(bytes: try gam.serialize())
        let after = try #require(reread.party[3].creature.cre)
        #expect(after.proficiencies[115] == ProficiencyStars(active: 3))
        #expect(after.proficiencies[93] == ProficiencyStars(active: 1))
        #expect(after.proficiencies[95] == nil)
        #expect(after.effects.filter { $0.opcode != 233 } == before.effects.filter { $0.opcode != 233 })
        // The added one is modelled on Jaheira's own: same layout, only type and stars differ.
        let added = try #require(after.effects.first { $0.opcode == 233 && $0.parameter2 == 93 })
        #expect(added.timing == 9 && added.probability1 == 100)
        // Without any proficiency effect to copy, the engine's usual permanent effect.
        var bare = before
        bare.effects.removeAll { $0.opcode == 233 }
        bare.setProficiency(89, ProficiencyStars(active: 2, original: 1))
        let built = try #require(bare.effects.last)
        #expect(built.opcode == 233 && built.parameter1 == 0b001_010 && built.timing == 9 && built.probability1 == 100)
        #expect(built.raw == CRE.permanentEffect(version: .v2).raw.enumerated().map { i, b in
            [0x08: 233, 0x14: 0b001_010, 0x18: 89][i].map(UInt8.init) ?? b
        })
    }

    @Test("Thief skills: stored points plus race and Dexterity", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func thiefSkills() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        #expect(text.thiefSkills.map(\.label) == ["Open locks", "Find traps", "Pick pockets", "Move silently",
                                                   "Hide in shadows", "Detect illusion", "Set traps"])
        // Safana, human thief, Dexterity 17: open locks 75 stored, +10 race, +10 Dexterity.
        let safana = try Self.cre(.sodFullParty, 4).header
        #expect(safana.lockpicking == 75)
        #expect(text.skillBonus("OPEN_LOCKS", race: Int(safana.race), dexterity: Int(safana.dexterity)) == SkillBonus(race: 10, dexterity: 10))
        // Minsc, ranger 6: SKILLRNG's 47, stored as is.
        #expect(try Self.cre(.sodFullParty, 2).header.moveSilently == 47)
    }

    @Test("PST:EE has its own thief skills", .enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func pstThiefSkills() throws {
        let text = try CharacterDetailsTests.text(for: .psteeNewGame)
        #expect(text.thiefSkills.map(\.label) == ["Open locks", "Find traps", "Pick pockets", "Stealth"])
    }

    @Test("Weapon proficiencies and their maximums from WEAPPROF", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func weaponProficiencyTable() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        let list = text.weaponProficiencies
        let bastard = try #require(list.first { $0.id == 89 })
        #expect(bastard.name == "Bastard Sword" && bastard.maxima["FIGHTER"] == 5 && bastard.maxima["RANGER"] == 2)
        #expect(list.contains { $0.id == 111 } && !list.contains { $0.id == 116 }, "styles yes, hidden EXTRA rows no")
        let hero = try Self.cre(.bg2eeSoAHighLevelAbilities, 0).header
        #expect(text.proficiencyColumn(classID: Int(hero.classID), kit: hero.kit) == "KENSAI")
        #expect(text.proficiencyColumn(classID: 16, kit: 0x4000_0000) == "FIGHTER_DRUID")
    }

    @Test func dualClassEffectiveStars() {
        // Before the original class is regained only the new class's stars count; after, the higher.
        #expect(ProficiencyStars(active: 0, original: 1).effective(isOriginalActive: false) == 0)
        #expect(ProficiencyStars(active: 5, original: 4).effective(isOriginalActive: true) == 5)
        #expect(ProficiencyStars(active: 1, original: 5).effective(isOriginalActive: true) == 5)
    }

    @Test func modifierArithmetic() {
        let add = StatModifier(source: "Ring", amount: 10, mode: 0, isApproximate: false)
        let set = StatModifier(source: "Potion", amount: 50, mode: 1, isApproximate: false)
        let half = StatModifier(source: "Curse", amount: 50, mode: 2, isApproximate: false)
        #expect(StatModifier.apply([add], to: 5) == 15)
        #expect(StatModifier.apply([add, set], to: 5) == 60) // the set counts first
        #expect(StatModifier.apply([set, add, half], to: 5) == 30)
        #expect(add.description == "+ 10 Ring" && set.description == "= 50 Potion" && half.description == "× 50% Curse")
    }

    @Test("Effects and worn items that change skills and resistances",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func statModifiersFromEffects() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        var gam = try GAM(bytes: Fixture.bg2eeSoAHighLevelAbilities.read("BALDUR.gam"))
        let before = try #require(gam.party[1].creature.cre).statModifiers(text: text)
        // Any worn ring that adds fire resistance (opcode 30) shows up as a modifier.
        let ringSlot = try #require(text.inventoryLayout.slots.first { $0.value.label == "Left ring" }?.key)
        let ring = try #require(text.resources.names(of: .itm).first { name in
            (try? text.resources.item(name))??.equippingEffects.contains { $0.opcode == 30 && $0.parameter2 == 0 && $0.timing == 2 } == true
                && (try? text.resources.item(name))??.itemType == 0x0A
        })
        try gam.editCreature(partyIndex: 1) { try $0.setItem(CREItem(resource: ResRef(ring)), inSlot: ringSlot) }
        let after = try #require(gam.party[1].creature.cre).statModifiers(text: text)
        #expect((after[.fire]?.count ?? 0) == (before[.fire]?.count ?? 0) + 1)
        #expect(after[.fire]?.last?.amount ?? 0 > 0)
    }

    @Test("Skill and proficiency edits survive Save as Copy; the original stays untouched")
    func throughSaveWriter() throws {
        let copy = try Fixture.sodFullParty.copyToTemp()
        let folder = copy.deletingLastPathComponent().appendingPathComponent("000000052-Skills", isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: folder)
        let originalGAM = Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam")))
        let save = try SaveGame(at: folder)
        var gam = save.gam
        try gam.editCreature(partyIndex: 4) { cre in
            cre.header.lockpicking = 99
            cre.header.resistFire = 25
            cre.header.luckValue = -3
            cre.setProficiency(91, ProficiencyStars(active: 2))
        }
        let written = try SaveWriter.writeCopy(of: save, gam: gam)
        let cre = try #require(try SaveGame(at: written).gam.party[4].creature.cre)
        #expect(cre.header.lockpicking == 99 && cre.header.resistFire == 25 && cre.header.luckValue == -3)
        #expect(cre.proficiencies[91] == ProficiencyStars(active: 2))
        #expect(Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam"))) == originalGAM)
    }
}
