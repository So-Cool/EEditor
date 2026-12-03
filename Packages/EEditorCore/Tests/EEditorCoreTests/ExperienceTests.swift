import Testing
@testable import EEditorCore

/// How XP counts for multi- and dual-classes, and the games' XP caps.
@Suite("Experience")
struct ExperienceTests {
    private func header(_ fixture: Fixture, _ member: Int) throws -> CREHeader {
        try #require(try GAM(bytes: fixture.read("BALDUR.gam")).party[member].creature.cre).header
    }

    @Test func shares() throws {
        // Without game data the class symbol is passed in.
        #expect(ExperienceShare(header: try header(.sodFullParty, 3), classSymbol: "FIGHTER_DRUID")
                == .multiclass(classes: ["Fighter", "Druid"], each: 32_000))
        #expect(ExperienceShare(header: try header(.bgeeDualClass, 1), classSymbol: "MAGE_THIEF")
                == .dualClass(newClass: "Mage", oldClass: "Thief", oldLevel: 2))
        #expect(ExperienceShare(header: try header(.bg2eeSoAHighLevelAbilities, 0), classSymbol: "FIGHTER_THIEF")
                == .dualClass(newClass: "Thief", oldClass: "Fighter", oldLevel: 7))
        #expect(ExperienceShare(header: try header(.bg2eeSoAFamiliar, 0), classSymbol: "MAGE") == .single)
    }

    @Test("XP caps from XPCAP.2DA", .enabled(if: Game.bg2ee.isInstalled && Game.bgee.isInstalled, "needs BG:EE and BG2:EE"))
    func caps() throws {
        let bg2 = try CharacterDetailsTests.text(for: .bg2eeToBContainers)
        let mage = try header(.bg2eeSoAFamiliar, 0)
        #expect(bg2.experienceCap(classID: mage.classID, campaign: "") == 8_000_000)
        #expect(bg2.experienceShare(try header(.bg2eeSoAHighLevelAbilities, 0))
                == .dualClass(newClass: "Thief", oldClass: "Fighter", oldLevel: 7))
        let bg1 = try CharacterDetailsTests.text(for: .sodFullParty)
        #expect(bg1.experienceCap(classID: try header(.sodFullParty, 3).classID, campaign: "SOD") == 500_000)
        #expect(bg1.experienceCap(classID: 255, campaign: "") == nil)
    }

    @Test("IWD:EE multiclass caps are totals", .enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func iwdCaps() throws {
        let text = try CharacterDetailsTests.text(for: .iwdeePremadeParty)
        #expect(text.experienceCap(classID: try header(.iwdeePremadeParty, 3).classID, campaign: "") == 11_000_000) // fighter/thief
        #expect(text.experienceCap(classID: try header(.iwdeePremadeParty, 4).classID, campaign: "") == 15_000_000) // mage
    }
}
