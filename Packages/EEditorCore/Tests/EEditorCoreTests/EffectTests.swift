import Testing
@testable import EEditorCore

@Suite("Embedded effects")
struct EffectTests {
    @Test func v1FieldsUseFeatureBlockOffsets() throws {
        var raw = [UInt8](repeating: 0, count: 0x30)
        raw[0x00] = 0xE9; raw[0x01] = 0x00   // opcode 233
        raw[0x02] = 2                        // target
        raw[0x0C] = 9                        // timing
        raw[0x12] = 100                      // probability 1
        raw.replaceSubrange(0x14 ..< 0x1C, with: ResRef("SPWI112").raw)
        raw.replaceSubrange(0x28 ..< 0x2C, with: [0xFE, 0xFF, 0xFF, 0xFF]) // save bonus -2
        let e = try Effect(version: .v1, raw: raw)
        #expect(e.opcode == 233)
        #expect(e.target == 2)
        #expect(e.timing == 9)
        #expect(e.probability1 == 100)
        #expect(e.resource.name == "SPWI112")
        #expect(e.saveBonus == -2)
        #expect(e.parameter3 == nil)
    }

    @Test func v2FieldsUseEFFV2OffsetsMinusHeader() throws {
        var e = Effect(version: .v2)
        e.opcode = 233
        e.parameter1 = 3
        e.parameter2 = 89
        e.duration = 600
        e.timing = 9
        e.probability1 = 100
        e.resource = ResRef("SPPR101")
        #expect(e.raw.count == 0x108)
        #expect(Array(e.raw[0x08 ..< 0x0C]) == [233, 0, 0, 0])
        #expect(Array(e.raw[0x18 ..< 0x1C]) == [89, 0, 0, 0])
        #expect(Array(e.raw[0x1C ..< 0x1E]) == [9, 0])
        #expect(Array(e.raw[0x24 ..< 0x26]) == [100, 0])
        #expect(ResRef(raw: Array(e.raw[0x28 ..< 0x30])).name == "SPPR101")
        #expect(e.parentResourceType == 0)
    }

    @Test func settersOnlyTouchTheirField() throws {
        let original = (0 ..< 0x108).map { UInt8($0 & 0xFF) }
        var e = try Effect(version: .v2, raw: original)
        let opcode = e.opcode
        e.opcode = opcode
        #expect(e.raw == original)
        e.power = 7
        var expected = original
        expected.replaceSubrange(0x10 ..< 0x14, with: [7, 0, 0, 0])
        #expect(e.raw == expected)
    }

    @Test func v1NarrowFieldsKeepLowBits() {
        var e = Effect(version: .v1)
        e.target = 0x1_02
        #expect(e.target == 0x02)
        #expect(e.raw.count == 0x30)
    }

    @Test func wrongSizeIsRejected() {
        #expect(throws: FormatError.self) { try Effect(version: .v2, raw: [UInt8](repeating: 0, count: 0x30)) }
    }

    @Test func changesAgainstTheSave() {
        func effect(_ opcode: UInt32, _ p1: UInt32, _ p2: UInt32) -> Effect {
            var e = Effect(version: .v2)
            e.opcode = opcode; e.parameter1 = p1; e.parameter2 = p2
            return e
        }
        let saved = [effect(233, 2, 90), effect(233, 1, 91), effect(166, 10, 0), effect(166, 10, 0)]
        #expect(EffectChanges(edited: saved, saved: saved).isEmpty)
        #expect(EffectChanges(edited: saved.reversed(), saved: saved).isEmpty, "order doesn't matter")

        // A proficiency star added in place: that effect is changed, nothing removed.
        var edited = saved
        edited[1].parameter1 = 2
        #expect(EffectChanges(edited: edited, saved: saved) == EffectChanges(changed: [1], removed: 0))

        // A new proficiency appended.
        edited = saved + [effect(233, 1, 100)]
        #expect(EffectChanges(edited: edited, saved: saved) == EffectChanges(changed: [4], removed: 0))

        // One of two identical effects removed.
        edited = Array(saved.dropLast())
        #expect(EffectChanges(edited: edited, saved: saved) == EffectChanges(changed: [], removed: 1))
    }
}
