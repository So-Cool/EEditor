import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 7: removing, adding and changing a creature's effects.
@Suite("Editing effects")
struct EffectEditTests {
    /// A fixture's first party member with at least two effects.
    private func member(_ fixture: Fixture) throws -> (GAM, CRE, Int) {
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        let member = try #require(gam.party.indices.first { (gam.party[$0].creature.cre?.effects.count ?? 0) >= 2 })
        return (gam, try #require(gam.party[member].creature.cre), member)
    }

    @Test("Remove, insert, replace and duplicate parse back; the rest of the save is unchanged", arguments: Fixture.allCases)
    func edits(_ fixture: Fixture) throws {
        let original = try GAM(bytes: fixture.read("BALDUR.gam"))
        var (gam, cre, member) = try member(fixture)
        var changed = cre.effects[1]
        changed.parameter1 = 1234
        changed.resource = ResRef("SPWI101")
        let added = cre.newEffect(opcode: 302)
        try gam.editCreature(partyIndex: member) { cre in
            try cre.replaceEffect(at: 1, with: changed)
            try cre.removeEffects(at: [0])
            try cre.insertEffects([added, cre.effects[0]]) // a new one and a duplicate, at the end
        }
        var expected = Array(cre.effects.dropFirst())
        expected[0] = changed
        expected += [added, changed]
        let reparsed = try GAM(bytes: gam.serialize())
        #expect(reparsed.party[member].creature.cre?.effects == expected)
        // Everything else as saved.
        var restored = reparsed
        try restored.editCreature(partyIndex: member) { $0.effects = cre.effects }
        #expect(try restored.serialize() == original.serialize())
    }

    @Test("A new effect is a permanent one, laid out as the engine writes them")
    func newEffect() throws {
        let cre = try #require(try GAM(bytes: Fixture.bg2eeSoAHighLevelAbilities.read("BALDUR.gam")).party[0].creature.cre)
        // The fixture's Use Any Item record (opcode 313, written by the game) is a new 313 effect
        // with its resource set.
        let record = try #require(cre.effects.first { $0.opcode == 313 && $0.resource.name == "SPCL915" })
        var made = cre.newEffect(opcode: 313)
        made.resource = ResRef("SPCL915")
        #expect(made == record)
    }

    @Test("V1 feature blocks convert to V2 with every field; V2 into a V1 creature is refused")
    func conversion() throws {
        var v1 = Effect(version: .v1)
        v1.opcode = 44; v1.target = 1; v1.power = 3; v1.parameter1 = 0xFFFF_FFFE; v1.parameter2 = 1; v1.timing = 9
        v1.dispelResistance = 2; v1.duration = 60; v1.probability1 = 90; v1.probability2 = 10
        v1.resource = ResRef("SPWI101"); v1.diceThrown = 2; v1.diceSides = 6; v1.savingThrowType = 4
        v1.saveBonus = -2; v1.special = 7
        let v2 = v1.convertedToV2()
        #expect(v2.version == .v2)
        for field: KeyPath<Effect, UInt32> in [\.opcode, \.target, \.power, \.parameter1, \.parameter2, \.timing, \.dispelResistance,
                                                 \.duration, \.probability1, \.probability2, \.diceThrown, \.diceSides,
                                                 \.savingThrowType, \.special] {
            #expect(v2[keyPath: field] == v1[keyPath: field])
        }
        #expect(v2.resource == v1.resource && v2.saveBonus == -2)
        #expect(v2.casterX == 0xFFFF_FFFF && v2.parentResourceSlot == 0xFFFF_FFFF)

        let gam = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam"))
        var cre = try #require(gam.party[0].creature.cre)
        try cre.insertEffects([v1])
        #expect(cre.effects.last == v2)
        // A creature storing V1 effects (made up: this one with no effects, marked V1) refuses V2.
        var bytes = try cre.serialize()
        bytes[0x33] = 0
        for i in 0x2C8 ..< 0x2CC { bytes[i] = 0 }
        let v1Creature = try CRE(bytes: bytes)
        #expect(v1Creature.effectVersion == .v1)
        #expect(throws: EffectEditError.olderFormat) { _ = try v1Creature.fitting(v2) }
        #expect(try v1Creature.fitting(v1) == v1)
    }

    @Test("The clipboard keeps every byte")
    func clipboard() throws {
        let cre = try #require(try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam")).party[0].creature.cre)
        let clip = EffectClipboard(game: "bgee", effects: Array(cre.effects.prefix(3)))
        let back = try #require(EffectClipboard(text: clip.text))
        #expect(back.game == "bgee" && back.decoded == Array(cre.effects.prefix(3)))
        #expect(EffectClipboard(text: "{\"eeditor\":\"item\"}") == nil && EffectClipboard(text: nil) == nil)
    }
}

extension EffectEditTests {
    @Test("A variable name is written zero-padded, up to 32 characters")
    func variableName() {
        var effect = Effect(version: .v2)
        effect.variableName = "BD_RPARAL_LONGER"
        effect.variableName = "BD_X"
        #expect(effect.variableName == "BD_X")
        #expect(effect.raw[0xA0 + 4 ..< 0xC0].allSatisfy { $0 == 0 })
        effect.variableName = String(repeating: "A", count: 40)
        #expect(effect.variableName?.count == 32 && effect.raw[0xC0 ..< 0xC4].allSatisfy { $0 == 0 })
    }
}
