import Testing
@testable import EEditorCore

@Suite("Party summaries")
struct PartySummaryTests {
    @Test func readableSymbols() {
        #expect(GameText.readable("FIGHTER_MAGE_THIEF", separator: "/") == "Fighter/Mage/Thief")
        #expect(GameText.readable("LAWFUL_GOOD") == "Lawful Good")
        #expect(GameText.readable("HUMAN") == "Human")
    }

    @Test("Summaries work without game data", arguments: Fixture.allCases)
    func withoutGameData(_ fixture: Fixture) throws {
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        let party = PartyMemberSummary.party(of: gam, text: nil)
        #expect(party.count == gam.party.count)
        for member in party {
            #expect(!member.name.isEmpty)
            #expect(member.creatureProblem == nil)
            #expect(member.baseMaxHP > 0)
            #expect(member.abilities.count == 6)
            #expect(member.savingThrows.count == 5)
        }
    }

    @Test func protagonistAndMulticlassWithoutGameData() throws {
        let gam = try GAM(bytes: Fixture.bgeeMulticlass.read("BALDUR.gam"))
        let pc = try #require(PartyMemberSummary.party(of: gam, text: nil).first)
        #expect(pc.name == "Unedited Edward")
        #expect(pc.className == "Class 10")
        #expect(pc.levels == "1/1/1")
    }

    @Test func singleClassLevelIgnoresUnusedBytes() {
        // Edwin (ToB save): a single-class mage whose CRE has 1 in the unused level bytes.
        #expect(PartyMemberSummary.levels([31, 1, 1], classSymbol: "MAGE", game: .bg2ee) == "31")
        #expect(PartyMemberSummary.levels([6, 6, 0], classSymbol: "FIGHTER_DRUID", game: .bgee) == "6/6")
        #expect(PartyMemberSummary.levels([3, 2, 1], classSymbol: "FIGHTER", game: .pstee) == "3/2/1")
        #expect(PartyMemberSummary.levels([31, 1, 1], classSymbol: nil, game: nil) == "31/1/1")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func namesFromBGEE() throws {
        let text = try GameText(install: GameInstall(game: .bgee, root: try #require(Game.bgee.installURL)))
        let gam = try GAM(bytes: Fixture.bgeeDualClass.read("BALDUR.gam"))
        let party = PartyMemberSummary.party(of: gam, text: text)
        #expect(party[0].className == "Fighter")
        #expect(party[0].raceName != "Race \(gam.party[0].creature.cre!.header.race)")
        #expect(party[1].name == "Imoen")
        #expect(party[1].className == "Mage/Thief")
        #expect(party.allSatisfy { !$0.alignmentName.hasPrefix("Alignment") })

        let multi = try GAM(bytes: Fixture.bgeeMulticlass.read("BALDUR.gam"))
        #expect(PartyMemberSummary.party(of: multi, text: text)[0].className == "Fighter/Mage/Thief")
    }

    @Test(.enabled(if: Game.allCases.allSatisfy(\.isInstalled), "needs all four EEDITOR_*_DIR variables"),
          arguments: Fixture.allCases)
    func everyMemberIsNamed(_ fixture: Fixture) throws {
        let id: GameID = switch fixture.game {
        case .bgee, .sod: .bgee
        case .bg2ee: .bg2ee
        case .iwdee: .iwdee
        case .pstee: .pstee
        }
        let text = try GameText(install: GameInstall(game: id, root: try #require(fixture.game.installURL)))
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        for member in PartyMemberSummary.party(of: gam, text: text) {
            #expect(!member.className.hasPrefix("Class "), "\(fixture): \(member.name)")
            #expect(!member.raceName.hasPrefix("Race "), "\(fixture): \(member.name)")
            print("\(fixture): \(member.name) — \(member.raceName) \(member.className) \(member.levels), \(member.alignmentName)")
        }
    }

    @Test("The party is shown by party order, not storage order", arguments: Fixture.allCases)
    func partyDisplayOrder(_ fixture: Fixture) throws {
        var gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        #expect(gam.partyDisplayOrder == Array(gam.party.indices), "fixtures store the party in order")
        guard gam.party.count >= 3 else { return }
        // As in a ToB save: the second stored member is third in the party, and vice versa.
        gam.party[1].npc.partyOrder = 2
        gam.party[2].npc.partyOrder = 1
        #expect(gam.partyDisplayOrder.prefix(3) == [0, 2, 1])
    }
}
