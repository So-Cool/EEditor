import Testing
@testable import EEditorCore

@Suite("Character and save details")
struct CharacterDetailsTests {
    static func text(for fixture: Fixture) throws -> GameText {
        let id: GameID = switch fixture.game {
        case .bgee, .sod: .bgee
        case .bg2ee: .bg2ee
        case .iwdee: .iwdee
        case .pstee: .pstee
        }
        return try GameText(install: GameInstall(game: id, root: try #require(fixture.game.installURL)))
    }

    // MARK: Without game data

    @Test("Details work without game data", arguments: Fixture.allCases)
    func withoutGameData(_ fixture: Fixture) throws {
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        for character in gam.party {
            let details = CharacterDetails(character: character, text: nil)
            let cre = try #require(character.creature.cre)
            #expect(details.inventory.filter { !$0.isEmpty }.count == cre.items.count)
            // Every labelled slot is listed, empty or not (the standard 38 without game data).
            #expect(details.inventory.filter { $0.id < 1000 }.count >= InventoryLayout.standard.slots.count)
            #expect(details.knownSpells.count == cre.knownSpells.count)
            #expect(details.effects.count == cre.effects.count)
            #expect(details.inventory.allSatisfy { $0.name == $0.resref })
        }
        let save = SaveDetails(gam: gam, text: nil)
        #expect(save.journal.count == gam.journal.count)
        #expect(save.variables.count == gam.globals.count)
        #expect(save.variables.map(\.name) == save.variables.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    @Test func biographyFromTheSaveWithoutGameData() throws {
        let save = try SaveGame(at: Fixture.bgeeMulticlass.directory)
        let details = CharacterDetails(character: save.gam.party[0], text: nil, overrides: try save.loadOverrides())
        #expect(details.biography?.hasPrefix("Inspired by your foster father") == true)
    }

    @Test func storedSpellsWithoutGameData() throws {
        let gam = try GAM(bytes: Fixture.bg2eeToBSequencersCast.read("BALDUR.gam"))
        let stored = CharacterDetails(character: gam.party[0], text: nil).storedSpells
        #expect(stored.count == 2)
        #expect(stored[0].source == "SPWI710")
        #expect(stored[0].spells == ["SPWI102", "SPWI101", "SPWI113"])
        #expect(stored[1].source == "SPWI617")
        #expect(stored[1].spells == ["SPWI114"])
        #expect(stored[1].condition == "HP below 25%")
    }

    @Test func memorizationGroupsTheSorcerersSlots() throws {
        let gam = try GAM(bytes: Fixture.bg2eeToBSorcerer.read("BALDUR.gam"))
        let details = CharacterDetails(character: gam.party[0], text: nil)
        #expect(details.memorization.reduce(0) { $0 + $1.spells.count } == 164)
        #expect(details.memorization.allSatisfy { $0.type == .wizard || $0.type == .innate })
        let level1 = try #require(details.memorization.first { $0.type == .wizard && $0.level == 1 })
        #expect(level1.isSpontaneous)
        #expect(level1.slots == 6)

        // After casting the sequencer, two casts of level 1 are left (4 of 6 spent).
        let cast = try GAM(bytes: Fixture.bg2eeToBSequencersCast.read("BALDUR.gam"))
        let castLevel1 = try #require(CharacterDetails(character: cast.party[0], text: nil).memorization
            .first { $0.type == .wizard && $0.level == 1 })
        #expect(castLevel1.castsLeft == 2)

        // A prepared caster isn't spontaneous.
        let mage = try GAM(bytes: Fixture.bg2eeSoAFamiliar.read("BALDUR.gam"))
        let mageLevels = CharacterDetails(character: mage.party[0], text: nil).memorization.filter { $0.type == .wizard }
        #expect(!mageLevels.isEmpty)
        #expect(mageLevels.allSatisfy { !$0.isSpontaneous })
    }

    @Test func storeLocalVariableEffectsShowTheVariable() throws {
        let gam = try GAM(bytes: Fixture.bg2eeToBSequencersCast.read("BALDUR.gam"))
        let effects = CharacterDetails(character: gam.party[0], text: nil).effects.filter { $0.opcode == 187 }
        #expect(!effects.isEmpty)
        #expect(effects.allSatisfy { !$0.resource.isEmpty })
        print("Opcode 187 variables:", effects.map(\.resource))
    }

    // MARK: With game data

    static let allInstalled = Game.allCases.allSatisfy(\.isInstalled)

    @Test("Inventory and spells have names", .enabled(if: allInstalled, "needs all four EEDITOR_*_DIR variables"),
          arguments: Fixture.allCases)
    func namesWithGameData(_ fixture: Fixture) throws {
        let text = try Self.text(for: fixture)
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        for character in gam.party {
            let details = CharacterDetails(character: character, text: text)
            let items = details.inventory.filter { !$0.isEmpty }
            let named = items.filter { $0.name != $0.resref }.count
            #expect(named * 2 >= items.count, "\(fixture): \(items.map(\.name))")
            #expect(details.inventory.allSatisfy { !$0.slot.hasPrefix("Slot ") || fixture.game == .pstee })
            #expect(details.knownSpells.allSatisfy { $0.name != $0.resref })
            #expect(details.effects.allSatisfy { !$0.name.hasPrefix("Opcode ") })
        }
        let save = SaveDetails(gam: gam, text: text)
        #expect(save.journal.allSatisfy { !$0.text.hasPrefix("Journal entry #") })
    }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func storedSpellsWithNames() throws {
        let text = try Self.text(for: .bg2eeToBSequencersCast)
        let gam = try GAM(bytes: Fixture.bg2eeToBSequencersCast.read("BALDUR.gam"))
        let stored = CharacterDetails(character: gam.party[0], text: text).storedSpells
        #expect(stored[0].source.localizedCaseInsensitiveContains("Sequencer"))
        #expect(stored[0].spells.allSatisfy { !$0.hasPrefix("SPWI") })
        #expect(stored[1].source.localizedCaseInsensitiveContains("Contingency"))
        print("Stored spells:", stored.map { "\($0.source): \($0.spells) \($0.condition ?? "")" })
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func kitsAndBiography() throws {
        let text = try Self.text(for: .sodFullParty)
        let save = try SaveGame(at: Fixture.sodFullParty.directory)
        let party = PartyMemberSummary.party(of: save.gam, text: text)
        let dynaheir = try #require(party.first { $0.name == "Dynaheir" })
        #expect(dynaheir.className == "Mage (Invoker)")
        #expect(party.first { $0.name == "Jaheira" }?.levelBreakdown == "Fighter 6 · Druid 6")
        let bio = CharacterDetails(character: save.gam.party[0], text: text, overrides: try save.loadOverrides()).biography
        #expect(bio?.hasPrefix("Drawn to the") == true)
    }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func pstNamelessOne() throws {
        let text = try Self.text(for: .psteeNewGame)
        let gam = try GAM(bytes: Fixture.psteeNewGame.read("BALDUR.gam"))
        let tno = try #require(PartyMemberSummary.party(of: gam, text: text).first)
        #expect(tno.raceName == "—")
        #expect(tno.levelBreakdown == "Fighter 3 · Mage 1 · Thief 1")
        let inventory = CharacterDetails(character: gam.party[0], text: text).inventory
        #expect(inventory.contains { $0.slot == "Hand" || $0.group != .other })
    }
}
