import Testing
@testable import EEditorCore

@Suite("Item usability")
struct ItemUsabilityTests {
    /// Party member `index` of a fixture as the check sees them, named as in game.
    static func user(_ fixture: Fixture, _ index: Int, text: GameText) throws -> (ItemUser, CRE) {
        let cre = try #require(try GAM(bytes: fixture.read("BALDUR.gam")).party[index].creature.cre)
        let name = text.string(cre.header.longName) ?? ""
        return (try #require(text.itemUser(cre, name: name)), cre)
    }

    static func check(_ resref: String, _ user: ItemUser, _ text: GameText) throws -> ItemUsability {
        text.usability(of: try #require(text.itemInfo(resref)), for: user)
    }

    @Test("Class, multiclass and stat checks on the SoD party", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func sodParty() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        let (jaheira, _) = try Self.user(.sodFullParty, 3, text: text)
        #expect(jaheira.className == "Fighter/Druid" && jaheira.level == 6)
        #expect(try Self.check("SW1H01", jaheira, text).blockers == ["Class: Fighter/Druid"])
        #expect(try Self.check("PLAT01", jaheira, text).canUse)
        let (dynaheir, _) = try Self.user(.sodFullParty, 5, text: text)
        #expect(try Self.check("PLAT01", dynaheir, text).blockers == ["Class: Mage", "Strength 11 (needs 12)"])
        #expect(try Self.check("RING40", dynaheir, text).canUse)
        // Boo: only Minsc (opcode 319 by name, and ITEM_USE.2DA), said once.
        let (minsc, _) = try Self.user(.sodFullParty, 2, text: text)
        #expect(try Self.check("MISC84", minsc, text).canUse)
        #expect(try Self.check("MISC84", jaheira, text).blockers == ["Only Minsc"])
    }

    @Test("A dual-class character counts as the new class until it passes the old one",
          .enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func dualClass() throws {
        // Imoen, thief 7 → mage 1: only the mage's restrictions (and level) apply.
        let text = try CharacterDetailsTests.text(for: .bgeeDualClass)
        let (imoen, _) = try Self.user(.bgeeDualClass, 1, text: text)
        #expect(imoen.className == "Mage" && imoen.level == 1)
        #expect(try Self.check("RING40", imoen, text).canUse)
    }

    @Test("Use Any Item lifts class, kit and alignment, not owners or requirements",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func useAnyItem() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        let (hero, _) = try Self.user(.bg2eeSoAHighLevelAbilities, 0, text: text)
        #expect(hero.hasUseAnyItem && hero.className == "Fighter/Thief" && hero.kitName == "Kensai" && hero.level == 24)
        let ring = try Self.check("RING40", hero, text)
        #expect(ring.canUse && ring.lifted == ["Class: Fighter/Thief"])
        #expect(try Self.check("PLAT01", hero, text).lifted == ["Kit: Kensai"])
        // Keldorn's plate: lifted class/alignment, but ITEM_USE and the ability scores still block.
        let plate = try Self.check("NPPLAT", hero, text)
        #expect(plate.blockers == ["Only Keldorn", "Constitution 14 (needs 17)", "Wisdom 10 (needs 16)", "Charisma 10 (needs 18)"])
        #expect(plate.lifted == ["Class: Fighter/Thief", "Alignment: True Neutral"])
        // Imoen in the same save has passed her old class: Mage/Thief.
        let (imoen, _) = try Self.user(.bg2eeSoAHighLevelAbilities, 1, text: text)
        #expect(imoen.className == "Mage/Thief" && !imoen.hasUseAnyItem)
    }

    @Test("Requirements, opcode 319 and ITEM_USE in the restriction list",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func restrictionList() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        #expect(text.itemRestrictions("SW1H01")?.requirements == ["Strength 11"])
        let plate = try #require(text.itemRestrictions("NPPLAT"))
        #expect(plate.special == ["Only Keldorn"])
        #expect(plate.requirements.first == "Strength 15")
        #expect(text.itemRestrictions("BELTBW")?.special == ["Only Aerie"])
        // Opcode 319 "only class 21" joins the class list.
        #expect(text.itemRestrictions("BDAMUL26")?.classes.allowed == ["Shaman"])
    }

    @Test func strengthRequirement() {
        var needs = ItemRequirements()
        needs.strength = 18
        needs.strengthBonus = 50
        #expect(needs.descriptions == ["Strength 18/50"])
        #expect(ItemRequirements.strength(18, 100) == "18/00" && ItemRequirements.strength(18, 5) == "18/05")
    }

    @Test func alignmentBits() {
        // Bit 1 excludes evil; bit 5 neutral on the law–chaos axis.
        #expect(GameText.alignmentExcluded(0x13, flags: 0x2) && !GameText.alignmentExcluded(0x11, flags: 0x2))
        #expect(GameText.alignmentExcluded(0x21, flags: 0x20) && !GameText.alignmentExcluded(0x11, flags: 0x20))
        #expect(GameText.alignmentLabel(0x22) == "True Neutral" && GameText.alignmentLabel(0x31) == "Chaotic Good")
    }
}
