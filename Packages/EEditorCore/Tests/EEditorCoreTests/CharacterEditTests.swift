import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 2: party members' header fields edit in place.
@Suite("Editing party members")
struct CharacterEditTests {
    /// One field edit and the CRE header bytes it may change.
    struct FieldEdit: Sendable, CustomTestStringConvertible {
        let name: String
        let bytes: Range<Int>
        let apply: @Sendable (inout CREHeader) -> Void
        let check: @Sendable (CREHeader) -> Bool
        var testDescription: String { name }
    }

    static let edits: [FieldEdit] = [
        FieldEdit(name: "strength", bytes: 0x238 ..< 0x239, apply: { $0.strength = 18 }, check: { $0.strength == 18 }),
        FieldEdit(name: "exceptional strength", bytes: 0x239 ..< 0x23A, apply: { $0.strengthBonus = 77 }, check: { $0.strengthBonus == 77 }),
        FieldEdit(name: "intelligence", bytes: 0x23A ..< 0x23B, apply: { $0.intelligence = 21 }, check: { $0.intelligence == 21 }),
        FieldEdit(name: "wisdom", bytes: 0x23B ..< 0x23C, apply: { $0.wisdom = 3 }, check: { $0.wisdom == 3 }),
        FieldEdit(name: "dexterity", bytes: 0x23C ..< 0x23D, apply: { $0.dexterity = 25 }, check: { $0.dexterity == 25 }),
        FieldEdit(name: "constitution", bytes: 0x23D ..< 0x23E, apply: { $0.constitution = 19 }, check: { $0.constitution == 19 }),
        FieldEdit(name: "charisma", bytes: 0x23E ..< 0x23F, apply: { $0.charisma = 1 }, check: { $0.charisma == 1 }),
        FieldEdit(name: "current HP", bytes: 0x24 ..< 0x26, apply: { $0.currentHitPoints = -2 }, check: { $0.currentHitPoints == -2 }),
        FieldEdit(name: "max HP", bytes: 0x26 ..< 0x28, apply: { $0.maxHP = 321 }, check: { $0.maxHP == 321 }),
        FieldEdit(name: "XP", bytes: 0x18 ..< 0x1C, apply: { $0.xp = 2_500_000 }, check: { $0.xp == 2_500_000 }),
        FieldEdit(name: "THAC0", bytes: 0x52 ..< 0x53, apply: { $0.thac0 = 3 }, check: { $0.thac0 == 3 }),
        // Natural and effective AC together, as the engine keeps them.
        FieldEdit(name: "natural AC", bytes: 0x46 ..< 0x4A, apply: { $0.naturalAC = -7 }, check: { $0.naturalAC == -7 && $0.effectiveAC == -7 }),
        FieldEdit(name: "saving throws", bytes: 0x54 ..< 0x59,
                  apply: { $0.savingThrows = [1, 2, 3, 4, 5] }, check: { $0.savingThrows == [1, 2, 3, 4, 5] }),
        FieldEdit(name: "alignment", bytes: 0x27B ..< 0x27C, apply: { $0.alignment = 0x33 }, check: { $0.alignment == 0x33 }),
    ]

    @Test("Each field edits only its own bytes", arguments: Fixture.allCases, edits)
    func fieldEdit(_ fixture: Fixture, _ edit: FieldEdit) throws {
        let original = try fixture.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        try gam.updateCreature(partyIndex: 0, edit.apply)
        let written = try gam.serialize()

        let reparsed = try GAM(bytes: written)
        let header = try #require(reparsed.party[0].creature.cre?.header)
        #expect(edit.check(header), "\(fixture): \(edit.name) didn't stick")
        #expect(reparsed == gam)

        #expect(written.count == original.count)
        let creOffset = Int(gam.party[0].npc.creOffset)
        let allowed = Set(edit.bytes.map { creOffset + $0 })
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: allowed), "\(fixture): \(edit.name) changed bytes outside its field")
    }

    @Test("Gender keeps the second copy in step only when they agreed", arguments: Fixture.allCases)
    func gender(_ fixture: Fixture) throws {
        var gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        let before = try #require(gam.party[0].creature.cre?.header)
        try gam.updateCreature(partyIndex: 0) { $0.editableGender = 2 }
        let after = try #require(gam.party[0].creature.cre?.header)
        #expect(after.gender == 2)
        #expect(after.sex == (before.sex == before.gender ? 2 : before.sex))

        var header = before
        header.gender = 4
        header.sex = 1
        header.editableGender = 2
        #expect(header.gender == 2 && header.sex == 1)
    }

    @Test("The alignment picker lists the nine alignments from ALIGNMEN.IDS",
          .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func alignments() throws {
        let text = try GameText(install: GameInstall(game: .bg2ee, root: try #require(Game.bg2ee.installURL)))
        #expect(text.alignments.map(\.value) == [0x11, 0x12, 0x13, 0x21, 0x22, 0x23, 0x31, 0x32, 0x33])
        #expect(text.alignments.first?.name == "Lawful Good")
        #expect(text.alignments.last?.name == "Chaotic Evil")
    }

    @Test("Renaming writes only the name field", arguments: Fixture.allCases)
    func rename(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        guard let member = gam.party.indices.first(where: { gam.canRename(partyIndex: $0) }) else {
            // PST:EE's fixture names come from the text table too; nothing to rename.
            #expect(throws: CharacterEditError.nameNotInSave(member: 0)) { try gam.renameCharacter(partyIndex: 0, to: "X") }
            return
        }
        try gam.renameCharacter(partyIndex: member, to: "Édouard")
        let written = try gam.serialize()
        let reparsed = try GAM(bytes: written)
        #expect(reparsed.party[member].npc.name == "Édouard")
        #expect(reparsed == gam)

        let npcOffset = Int(gam.header.raw.u32(at: 0x20)) + member * 0x160
        let allowed = Set((npcOffset + 0xC0) ..< (npcOffset + 0xE0))
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: allowed), "\(fixture): renaming changed bytes outside the name field")
    }

    @Test func invalidNames() throws {
        var gam = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam"))
        #expect(gam.canRename(partyIndex: 0))
        #expect(throws: CharacterEditError.nameEmpty) { try gam.renameCharacter(partyIndex: 0, to: "") }
        #expect(throws: CharacterEditError.nameEmpty) { try gam.renameCharacter(partyIndex: 0, to: "a\u{0}b") }
        #expect(throws: CharacterEditError.nameTooLong) { try gam.renameCharacter(partyIndex: 0, to: String(repeating: "x", count: 33)) }
        // 31 ASCII bytes + a two-byte "é" crosses the 32-byte limit.
        #expect(throws: CharacterEditError.nameTooLong) { try gam.renameCharacter(partyIndex: 0, to: String(repeating: "x", count: 31) + "é") }
        try gam.renameCharacter(partyIndex: 0, to: String(repeating: "x", count: 32))
        #expect(gam.party[0].npc.name == String(repeating: "x", count: 32))
        // A joinable NPC (name from the text table) can't be renamed.
        let joinable = try #require(gam.party.indices.first { !gam.canRename(partyIndex: $0) })
        #expect(throws: CharacterEditError.nameNotInSave(member: joinable)) { try gam.renameCharacter(partyIndex: joinable, to: "X") }
    }

    @Test("Gender switches the body to the ANIMATE.IDS twin", arguments: [Game.bgee, .bg2ee, .iwdee])
    func animationTwins(_ game: Game) throws {
        guard let root = game.installURL else { return } // game data not available (CI)
        let id: GameID = game == .bg2ee ? .bg2ee : game == .iwdee ? .iwdee : .bgee
        let text = try GameText(install: GameInstall(game: id, root: root))
        let animate = IDS(bytes: try #require(try text.resources.data("ANIMATE", .ids)))
        let males = animate.entries.filter { $0.symbol.contains("_MALE_") }
        #expect(males.count >= 39)
        for male in males {
            let female = try #require(text.animationID(male.value, forGender: 2), "\(male.symbol) has no female twin")
            #expect(animate.symbol(for: female) == male.symbol.replacingOccurrences(of: "_MALE_", with: "_FEMALE_"))
            #expect(text.animationID(female, forGender: 1) == male.value)
            #expect(text.animationID(male.value, forGender: 1) == male.value)
        }
        for fixture in Fixture.allCases where fixture.game == game || (game == .bgee && fixture.game == .sod) {
            let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
            for member in gam.party {
                let animation = Int(try #require(member.creature.cre?.header.animationID))
                #expect(text.animationID(animation, forGender: 2) != nil, "\(fixture): 0x\(String(animation, radix: 16)) has no twin")
            }
        }
    }

    @Test("PST:EE has no gendered bodies", .enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func noTwinsInPST() throws {
        let text = try GameText(install: GameInstall(game: .pstee, root: try #require(Game.pstee.installURL)))
        let gam = try GAM(bytes: Fixture.psteeNewGame.read("BALDUR.gam"))
        let animation = Int(try #require(gam.party[0].creature.cre?.header.animationID))
        #expect(text.animationID(animation, forGender: 2) == nil)
    }

    @Test("Gender and body together change only their bytes", arguments: Fixture.allCases)
    func genderAndBody(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        try gam.updateCreature(partyIndex: 0) { header in
            header.editableGender = 2
            header.animationID = 0x6111
        }
        let written = try gam.serialize()
        #expect(try GAM(bytes: written).party[0].creature.cre?.header.animationID == 0x6111)
        let creOffset = Int(gam.party[0].npc.creOffset)
        let allowed = Set([0x28, 0x29, 0x2A, 0x2B, 0x237, 0x275].map { creOffset + $0 })
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: allowed))
    }

    @Test func unavailableCreatures() throws {
        var gam = try GAM(bytes: Fixture.bgeeMulticlass.read("BALDUR.gam"))
        #expect(throws: CharacterEditError.noSuchMember(99)) { try gam.updateCreature(partyIndex: 99) { $0.strength = 1 } }
        gam.party[0].creature = .unparsed(bytes: [1, 2, 3], reason: "test")
        #expect(throws: CharacterEditError.creatureUnavailable(member: 0)) { try gam.updateCreature(partyIndex: 0) { $0.strength = 1 } }
        #expect(gam.party[0].creature == .unparsed(bytes: [1, 2, 3], reason: "test"))
    }

    @Test("Edits survive Save as Copy; the original stays untouched", arguments: Fixture.allCases)
    func throughSaveWriter(_ fixture: Fixture) throws {
        let copy = try fixture.copyToTemp()
        let folder = copy.deletingLastPathComponent().appendingPathComponent("000000051-Edit Me", isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: folder)
        let originalGAM = Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam")))
        let save = try SaveGame(at: folder)

        var gam = save.gam
        for member in gam.party.indices where gam.party[member].creature.cre != nil {
            try gam.updateCreature(partyIndex: member) { header in
                header.strength = 19
                header.xp = 123_456
                header.naturalAC = -3
                header.alignment = 0x11
            }
        }
        if let named = gam.party.indices.first(where: { gam.canRename(partyIndex: $0) }) {
            try gam.renameCharacter(partyIndex: named, to: "Renamed")
        }
        let written = try SaveWriter.writeCopy(of: save, gam: gam)

        let reopened = try SaveGame(at: written)
        #expect(reopened.gam == gam)
        for member in reopened.gam.party where member.creature.cre != nil {
            let header = try #require(member.creature.cre?.header)
            #expect(header.strength == 19 && header.xp == 123_456 && header.naturalAC == -3 && header.alignment == 0x11)
        }
        #expect(Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam"))) == originalGAM)
    }
}
