import Testing
@testable import EEditorCore

@Suite("ITM/SPL on real data")
struct ItemSpellGameDataTests {
    // MARK: Every item and spell in each install

    static func checkCorpus(_ game: Game) throws {
        let rm = try ResourceManager(installRoot: try #require(game.installURL))
        let tlk = try #require(try rm.tlk())
        var parsed = (items: 0, spells: 0)
        var named = 0
        var rejected: [String] = []
        var failures: [String] = []

        for name in rm.names(of: .itm) {
            do {
                let itm = try #require(try rm.item(name))
                parsed.items += 1
                if let n = try itm.name(in: tlk), !n.isEmpty { named += 1 }
            } catch FormatError.badSignature {
                rejected.append("\(name).ITM")
            } catch {
                failures.append("\(name).ITM: \(error)")
            }
        }
        for name in rm.names(of: .spl) {
            do {
                _ = try #require(try rm.spell(name))
                parsed.spells += 1
            } catch FormatError.badSignature {
                rejected.append("\(name).SPL")
            } catch {
                failures.append("\(name).SPL: \(error)")
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(5))")
        #expect(parsed.items > 500 && parsed.spells > 100)
        #expect(named > parsed.items / 2, "only \(named) of \(parsed.items) items have a name")
        // Mislabelled or damaged resources shipped with the games (see docs/format-notes.md).
        #expect(rejected.count <= 2, "\(rejected)")
        print("\(game): \(parsed.items) ITM, \(parsed.spells) SPL parsed, \(named) items named; rejected: \(rejected)")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func corpusBGEE() throws { try Self.checkCorpus(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func corpusBG2EE() throws { try Self.checkCorpus(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func corpusIWDEE() throws { try Self.checkCorpus(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func corpusPSTEE() throws { try Self.checkCorpus(.pstee) }

    // MARK: Fixtures × game data

    @Test("Party items and known spells resolve in the save's game",
          .enabled(if: Game.allCases.allSatisfy(\.isInstalled), "needs all four EEDITOR_*_DIR variables"),
          arguments: Fixture.allCases)
    func fixtureReferencesResolve(_ fixture: Fixture) throws {
        let rm = try ResourceManager(installRoot: try #require(fixture.game.installURL))
        let tlk = try #require(try rm.tlk())
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        var missing: [String] = []
        var named = 0
        var total = 0
        for member in gam.party {
            let cre = try #require(member.creature.cre)
            for item in cre.items {
                guard let itm = try rm.item(item.resource.name) else { missing.append("\(item.resource).ITM"); continue }
                total += 1
                if try itm.name(in: tlk) != nil { named += 1 }
            }
            for spell in cre.knownSpells {
                guard let spl = try rm.spell(spell.resource.name) else { missing.append("\(spell.resource).SPL"); continue }
                total += 1
                if try spl.name(in: tlk) != nil { named += 1 }
            }
        }
        #expect(missing.isEmpty, "\(fixture): \(missing)")
        // Some internal items are deliberately nameless (e.g. PST:EE's MORTEP), so not all.
        #expect(named * 2 > total, "\(fixture): only \(named) of \(total) named")
    }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func castSequencerAndContingencyNames() throws {
        let rm = try ResourceManager(installRoot: try #require(Game.bg2ee.installURL))
        let tlk = try #require(try rm.tlk())
        let cre = try Fixture.bg2eeToBSequencersCast.partyCRE(0)
        let sequencer = try #require(cre.effects.first { $0.opcode == 256 }?.parentResource)
        let contingency = try #require(cre.effects.first { $0.opcode == 232 }?.parentResource)
        let sequencerName = try #require(try rm.spell(sequencer.name)?.name(in: tlk))
        let contingencyName = try #require(try rm.spell(contingency.name)?.name(in: tlk))
        #expect(sequencerName.localizedCaseInsensitiveContains("Sequencer"), "\(sequencerName)")
        #expect(contingencyName.localizedCaseInsensitiveContains("Contingency"), "\(contingencyName)")
        // The spells stored in the sequencer are real spells with names too.
        let stored = try #require(cre.effects.first { $0.opcode == 256 })
        for ref in [stored.resource, stored.resource2!, stored.resource3!] {
            #expect(try rm.spell(ref.name)?.name(in: tlk) != nil, "\(ref)")
        }
    }

    // MARK: Description placeholders

    @Test("Descriptions fill in gender, protagonist and drop other placeholders",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func descriptionTokens() throws {
        let text = try GameText(install: GameInstall(game: .bg2ee, root: try #require(Game.bg2ee.installURL)))
        let female = TextTokens(gender: 2, protagonist: "Aster")
        let strength = try #require(text.spellDescription("SPWI214", tokens: female))
        #expect(strength.contains("then her Strength") && !strength.contains("<"))
        #expect(text.spellDescription("SPWI214")?.contains("then his or her Strength") == true)
        #expect(text.spellDescription("SPCL102", tokens: TextTokens(gender: 1))?.contains("healing himself") == true)
        #expect(text.itemDescription("AERIEBAB", tokens: female)?.hasPrefix("The child of Aerie and Aster.") == true)
    }

    @Test("PST:EE tutorial placeholders and highlight codes are dropped",
          .enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func pstDescriptionMarkup() throws {
        let text = try GameText(install: GameInstall(game: .pstee, root: try #require(Game.pstee.installURL)))
        let bandage = try #require(text.itemDescription("BANDAGE"))
        #expect(!bandage.contains("<") && !bandage.contains("^"))
        #expect(bandage.contains("freeing up slots for other items. You will then"))
    }

    @Test func tokenResolution() {
        let tokens = TextTokens(gender: 2)
        #expect(tokens.resolve("<PRO_HESHE> nods. Then <PRO_HESHE> waits.") == "She nods. Then she waits.")
        #expect(tokens.resolve("a <b> 1 < 2 <UNKNOWN> end") == "a <b> 1 < 2 end")
        #expect(tokens.resolve("^NNote <X>^-") == "Note ")
    }

    // MARK: Usability flags

    @Test("Item restrictions come from the usability flags and KITLIST",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func itemRestrictions() throws {
        let text = try GameText(install: GameInstall(game: .bg2ee, root: try #require(Game.bg2ee.installURL)))
        let bastard = try #require(text.itemRestrictions("SW1H01"))
        #expect(bastard.classes.allowed == ["Fighter", "Ranger", "Paladin", "Bard", "Fighter/Mage", "Fighter/Mage/Thief", "Fighter/Thief"])
        #expect(bastard.classes.isShorterAsAllowed)
        #expect(bastard.kits.excluded == ["Beast Master"])
        #expect(bastard.races.excluded.isEmpty && bastard.alignments.excluded.isEmpty)
        let longSword = try #require(text.itemRestrictions("SW1H04"))
        #expect(longSword.classes.allowed.contains("Thief"))
        let plate = try #require(text.itemRestrictions("PLAT01"))
        #expect(plate.kits.excluded == ["Kensai", "Archer", "Stalker", "Beast Master", "Barbarian"])
        #expect(text.itemRestrictions("NOSUCHIT") == nil)
    }

    @Test("PST:EE restrictions use its own flags: factions, companions",
          .enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func pstItemRestrictions() throws {
        let text = try GameText(install: GameInstall(game: .pstee, root: try #require(Game.pstee.installURL)))
        let celestialFire = try #require(text.itemRestrictions("CFCLUB"))
        #expect(celestialFire.classes.excluded == ["Mage"])
        #expect(celestialFire.alignments.allowed == ["Lawful Good"])
        #expect(celestialFire.characters.allowed == ["Nameless One"])
        #expect(text.itemRestrictions("ENLIGHT")?.factions.allowed == ["Godsmen"])
    }

    @Test func alignmentFlags() {
        let evil = GameText.alignments(0x2)
        #expect(evil.excluded == ["Lawful Evil", "Neutral Evil", "Chaotic Evil"])
        // Good–evil neutral (bit 3) and law–chaos neutral (bit 5) both exclude True Neutral.
        #expect(GameText.alignments(0x8).excluded == ["Lawful Neutral", "True Neutral", "Chaotic Neutral"])
        #expect(GameText.alignments(0x20).excluded == ["Neutral Good", "True Neutral", "Neutral Evil"])
    }
}
