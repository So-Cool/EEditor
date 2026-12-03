import Testing
@testable import EEditorCore

@Suite("Overview stats in game")
struct OverviewStatsTests {
    static func stats(_ fixture: Fixture, _ member: Int) throws -> [CharacterStat: StatBreakdown] {
        let text = try CharacterDetailsTests.text(for: fixture)
        let cre = try SkillTests.cre(fixture, member)
        return cre.overviewStats(text: text, modifiers: cre.statModifiers(text: text)) { cre.proficiencies[$0]?.active ?? 0 }
    }

    @Test("Opcode modes: max HP's max-only variants, AC's set base and per-type bonuses")
    func modes() {
        func modes(_ opcode: UInt32, _ types: [UInt32]) -> [UInt32?] {
            types.map { type in
                var effect = Effect(version: .v2)
                effect.opcode = opcode
                effect.parameter2 = type
                return CharacterStat.mode(of: effect)
            }
        }
        #expect(modes(18, [0, 1, 2, 3, 4, 5, 6]) == [0, 1, 2, 0, 1, 2, nil])
        #expect(modes(0, [0, 16, 2, 9]) == [0, 1, nil, nil])
        #expect(CharacterStat.acQualifier(2) == "missile")
        #expect(CharacterStat.acQualifier(9) == "crushing, slashing")
        #expect(CharacterStat.acQualifier(0) == nil && CharacterStat.acQualifier(16) == nil)
        // Per-type AC is listed, not counted; a bonus to a lower-is-better stat subtracts.
        let modifiers = [StatModifier(source: "Shield", amount: -5, mode: 0, qualifier: "missile"),
                         StatModifier(source: "Ring", amount: -1, mode: 0)]
        #expect(StatModifier.apply(modifiers, to: 10) == 9)
        #expect(modifiers[0].description == "− 5 Shield (vs missile)")
        // Sets count first, whatever the order: Viconia's Holy Symbol of Shar adds 1 to her
        // girdle's 22. Percentages count last; of several sets, the best.
        let strength = [StatModifier(source: "Holy Symbol of Shar", amount: 1, mode: 0),
                        StatModifier(source: "Girdle of Fire Giant Strength", amount: 22, mode: 1)]
        #expect(StatModifier.apply(strength, to: 10) == 23)
        #expect(StatModifier.ordered(strength).map(\.source) == ["Girdle of Fire Giant Strength", "Holy Symbol of Shar"])
        #expect(StatModifier.apply([StatModifier(source: "Potion", amount: 110, mode: 2),
                                    StatModifier(source: "Helm", amount: 5, mode: 0)], to: 100) == 115)
        #expect(StatModifier.apply([StatModifier(source: "Plate", amount: 1, mode: 1),
                                    StatModifier(source: "Leather", amount: 8, mode: 1)], to: 10, lowerIsBetter: true) == 1)
    }

    @Test("SoD protagonist: Constitution, armour, Dexterity, Strength, proficiency and items", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func sodProtagonist() throws {
        let stats = try Self.stats(.sodFullParty, 0)
        // Fighter 7, CON 18: 70 + 4 × 7 + 5 (Helm of Balduran).
        #expect(stats[.maxHP]?.value == 103)
        #expect(stats[.maxHP]?.lines == ["70 saved", "+ 28 Constitution (7 levels × 4)", "+ 5 Helm of Balduran"])
        // Current HP is saved without the Constitution bonus too: 75 (the helm's 5 in it) + 28.
        #expect(stats[.currentHP]?.value == 103)
        // Plate sets base 1; DEX 18 −4; helm −1; shield −2; cloak −1. Per-type AC isn't counted.
        #expect(stats[.armorClass]?.value == -7)
        #expect(stats[.armorClass]?.lines.prefix(2) == ["10 saved", "= 1 The Magma Bulwark +2"])
        let ac = try #require(stats[.armorClass]?.lines)
        #expect(ac.drop { !$0.contains("(vs ") }.allSatisfy { $0.contains("(vs ") }) // listed last
        // 14 − 2 (18/78) − 3 (four stars) − 1 (Kondar +1) − 1 helm − 1 bracers.
        #expect(stats[.thac0]?.value == 6)
        #expect(stats[.thac0]?.isApproximate == false)
        #expect(stats[.saveSpell]?.value == 9) // 13 − 1 helm − 2 amulet − 1 cloak
        #expect(stats[.strength]?.hasChanges == false)
    }

    @Test("Effects that set Strength, multiclass Constitution, ammunition", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func sodParty() throws {
        // Khalid, STR 15, wearing the Hands of Takkok (STR 18, exceptional 100).
        let khalid = try Self.stats(.sodFullParty, 1)
        #expect(khalid[.strength]?.shown == "18/00")
        #expect(khalid[.thac0]?.lines.contains("− 3 Strength 18/00") == true)
        // Jaheira, fighter 6 / druid 6, CON 17: the warrior bonus for both classes,
        // (3 × 6 + 3 × 6) / 2; 48 in game.
        let jaheira = try Self.stats(.sodFullParty, 3)
        #expect(jaheira[.maxHP]?.value == 48 && jaheira[.maxHP]?.isApproximate == false)
        // Sling bullets selected: Dexterity's missile bonus, not Strength's, and the sling's own
        // bonus; 11 in game.
        #expect(jaheira[.thac0]?.lines == ["15 saved", "− 2 Dexterity", "− 1 Sling +1", "− 1 Bullet +1"])
        #expect(jaheira[.thac0]?.value == 11 && jaheira[.thac0]?.isApproximate == false)
    }

    @Test("A launcher for the selected ammunition", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func launcher() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        // Jaheira: bullets in quiver slot 13, a sling in weapon slot 10 (a club in 9).
        #expect(try SkillTests.cre(.sodFullParty, 3).launcherSlot(text: text) == 10)
        // The protagonist has a sword selected.
        #expect(try SkillTests.cre(.sodFullParty, 0).launcherSlot(text: text) == nil)
    }

    @Test("Two weapons: a THAC0 for each hand; the two-weapon penalties listed, not counted", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func twoWeapons() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        var cre = try SkillTests.cre(.sodFullParty, 0)
        #expect(cre.offHandSlot(text: text) == nil) // a shield
        // The protagonist's Kondar +1 in the shield slot too.
        try cre.setItem(try #require(cre.item(inSlot: 9)), inSlot: 2)
        #expect(cre.offHandSlot(text: text) == 2)
        let stats = cre.overviewStats(text: text, modifiers: cre.statModifiers(text: text)) { cre.proficiencies[$0]?.active ?? 0 }
        // 6 as with the shield (see above), for both hands: the record screen leaves out the
        // two-weapon penalty (Sorian, BG2:EE: −12 main hand, −14 off-hand, Crom Faeyr's +5
        // against Celestial Fury's +3).
        #expect(stats[.thac0]?.value == 6)
        #expect(stats[.thac0OffHand]?.value == 6)
        #expect(stats[.thac0OffHand]?.lines.last?.hasPrefix("Not on the record screen: + ") == true)
    }

    @Test("A two-handed weapon: the shield slot's weapon is inactive", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func twoHanded() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        // The protagonist with Jaheira's quarterstaff (two-handed) as the selected weapon and
        // Kondar in the shield slot: Kondar is inactive, its effects don't count.
        var cre = try SkillTests.cre(.sodFullParty, 0)
        let kondar = try #require(cre.item(inSlot: 9))
        let staff = try #require(try SkillTests.cre(.sodFullParty, 3).item(inSlot: 21))
        try cre.setItem(staff, inSlot: 9)
        try cre.setItem(kondar, inSlot: 2)
        #expect(cre.offHandSlot(text: text) == nil)
        #expect(!cre.wornSlots(text: text).contains(2))
        #expect(cre.overviewStats(text: text, modifiers: cre.statModifiers(text: text)) { _ in 1 }[.thac0OffHand] == nil)
    }

    @Test("Dual-class Constitution HP: the original class's levels, then the new class's past them", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func dualClassHP() throws {
        // Kensai 7 → thief 41, given CON 18 (warrior 4, other 2): Kensai dice levels 1–7, thief
        // 8–10 (thief dice stop at 10): 7 × 4 + 3 × 2.
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        var cre = try SkillTests.cre(.bg2eeSoAHighLevelAbilities, 0)
        cre.header.constitution = 18
        let hp = try #require(cre.overviewStats(text: text, modifiers: cre.statModifiers(text: text)) { _ in 0 }[.maxHP])
        #expect(hp.lines.contains("+ 34 Constitution (7 Fighter levels × 4, 3 Thief levels × 2)"))
        #expect(!hp.isApproximate)
    }
}
