import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 5: spellbook edits keep the memorization table consistent.
@Suite("Editing spells")
struct SpellEditTests {
    private func creature(_ fixture: Fixture, member: Int = 0) throws -> CRE {
        try #require(try GAM(bytes: fixture.read("BALDUR.gam")).party[member].creature.cre)
    }

    /// The memorization table points at contiguous runs, in table order, covering every entry.
    private func expectConsistent(_ cre: CRE, _ context: String) {
        var start = 0
        for info in cre.memorizationInfo {
            #expect(Int(info.firstMemorizedIndex) == start, "\(context): row start")
            start += Int(info.memorizedCount)
        }
        #expect(start == cre.memorizedSpells.count, "\(context): rows cover the memorized spells")
    }

    /// Row → memorized resrefs (with a * for ready), for comparing other rows.
    private func runs(_ cre: CRE) -> [[String]] {
        cre.memorizationInfo.indices.map { row in cre.memorized(row: row).map { $0.resource.name + ($0.flags & 1 != 0 ? "*" : "") } }
    }

    @Test("Every fixture's memorization table has the layout EEditor edits", arguments: Fixture.allCases)
    func fixturesAreConsistent(_ fixture: Fixture) throws {
        for member in try GAM(bytes: fixture.read("BALDUR.gam")).party {
            guard let cre = member.creature.cre else { continue }
            expectConsistent(cre, "\(fixture)")
            var copy = cre
            try copy.editRuns { _ in } // a no-op edit changes nothing
            #expect(copy == cre)
        }
    }

    @Test func preparedCaster() throws {
        var mage = try creature(.bg2eeSoAFamiliar) // wizard L1: 4 slots, Magic Missile ×4
        let level1 = try #require(mage.memorizationRow(level: 0, type: 1))
        let before = runs(mage)
        #expect(throws: SpellEditError.levelFull(level: 0)) { try mage.memorize(ResRef("SPWI112"), level: 0, type: 1) }

        let first = Int(mage.memorizationInfo[level1].firstMemorizedIndex)
        try mage.forget(memorizedIndex: first)
        try mage.memorize(ResRef("SPWI112"), level: 0, type: 1, ready: false)
        expectConsistent(mage, "forget + memorize")
        #expect(mage.memorized(row: level1).map(\.resource.name) == ["SPWI123", "SPWI123", "SPWI123", "SPWI112"])
        #expect(mage.memorized(row: level1).last?.flags == 0)
        var expectedOthers = before
        expectedOthers[level1] = runs(mage)[level1]
        #expect(runs(mage) == expectedOthers, "other levels changed")

        try mage.setReady(true, memorizedIndex: first + 3)
        #expect(mage.memorized(row: level1).last?.flags == 1)
        try mage.replaceMemorized(at: first, with: ResRef("SPWI105"))
        #expect(mage.memorized(row: level1).first?.resource.name == "SPWI105")

        // A known spell's removal also forgets its memorized copies at that level.
        let known = try #require(mage.knownSpells.firstIndex { $0.resource.name == "SPWI123" })
        try mage.removeKnownSpell(at: known)
        expectConsistent(mage, "remove known")
        #expect(!mage.memorized(row: level1).contains { $0.resource.name == "SPWI123" })
        #expect(!mage.knownSpells.contains { $0.resource.name == "SPWI123" })

        let spellbook = mage.knownSpells
        #expect(throws: SpellEditError.alreadyKnown("SPWI105")) {
            try mage.addKnownSpell(ResRef("SPWI105"), level: 0, type: 1, spontaneous: false)
        }
        #expect(mage.knownSpells == spellbook)
        try mage.addKnownSpell(ResRef("SPWI401"), level: 3, type: 1, spontaneous: false)
        // After the last wizard spell of levels 1-4, before higher levels and innate abilities.
        let added = try #require(mage.knownSpells.firstIndex(of: KnownSpell(resource: ResRef("SPWI401"), level: 3, type: 1)))
        #expect(mage.knownSpells[..<added].allSatisfy { ($0.type, $0.level) <= (1, 3) })
        #expect(mage.knownSpells[(added + 1)...].allSatisfy { ($0.type, $0.level) > (1, 3) })
        #expect(try CRE(bytes: mage.serialize()) == CRE(bytes: CRE(bytes: mage.serialize()).serialize()))
    }

    @Test func spontaneousCaster() throws {
        var sorcerer = try creature(.bg2eeToBSequencersCast) // L1: 6 slots, 5 known, 2 of 6 casts left
        let level1 = try #require(sorcerer.memorizationRow(level: 0, type: 1))
        #expect(sorcerer.readyPerSpell(row: level1) == 2)
        let before = runs(sorcerer)

        try sorcerer.addKnownSpell(ResRef("SPWI112"), level: 0, type: 1, spontaneous: true)
        expectConsistent(sorcerer, "add known")
        let added = sorcerer.memorized(row: level1).filter { $0.resource.name == "SPWI112" }
        #expect(added.count == 6)
        #expect(added.filter { $0.flags & 1 != 0 }.count == 2, "new spell gets the level's casts left")
        var expectedOthers = before
        expectedOthers[level1] = runs(sorcerer)[level1]
        #expect(runs(sorcerer) == expectedOthers)

        try sorcerer.setCastsLeft(4, level: 0, type: 1)
        let counts = Dictionary(grouping: sorcerer.memorized(row: level1), by: \.resource).mapValues { $0.filter { $0.flags & 1 != 0 }.count }
        #expect(Set(counts.values) == [4])

        let known = try #require(sorcerer.knownSpells.firstIndex { $0.resource.name == "SPWI101" })
        try sorcerer.removeKnownSpell(at: known)
        expectConsistent(sorcerer, "remove known")
        #expect(sorcerer.memorized(row: level1).count == 30) // 5 spells × 6 again
        #expect(!sorcerer.memorized(row: level1).contains { $0.resource.name == "SPWI101" })
    }

    @Test("Innate uses keep the innate slot count in step")
    func innateAbilities() throws {
        var charname = try creature(.bg2eeToBSequencersCast) // innate: Slayer Change + SPWI710D, 2 uses, 2 slots
        let innate = try #require(charname.memorizationRow(level: 0, type: 2))
        func slots() -> (UInt16, UInt16, UInt32) {
            let info = charname.memorizationInfo[innate]
            return (info.memorizable, info.memorizableAfterEffects, info.memorizedCount)
        }
        let before = runs(charname)
        let slayer = try #require(charname.knownSpells.firstIndex { $0.resource.name == "SPIN822" && $0.type == 2 })
        try charname.removeKnownSpell(at: slayer)
        #expect(slots() == (1, 1, 1))

        try charname.addKnownSpell(ResRef("SPIN822"), level: 0, type: 2, spontaneous: false)
        expectConsistent(charname, "add innate")
        #expect(slots() == (2, 2, 2))
        #expect(charname.memorized(row: innate).last == MemorizedSpell(resource: ResRef("SPIN822"), flags: 0x1))

        try charname.memorize(ResRef("SPIN822"), level: 0, type: 2) // a second use: no slot limit
        #expect(slots() == (3, 3, 3))
        try charname.forget(memorizedIndex: Int(charname.memorizationInfo[innate].firstMemorizedIndex) + 2)
        #expect(slots() == (2, 2, 2))
        expectConsistent(charname, "add and forget a use")
        var expectedOthers = before
        expectedOthers[innate] = runs(charname)[innate]
        #expect(runs(charname) == expectedOthers, "other rows changed")
        #expect(Set(runs(charname)[innate]) == Set(before[innate]))
        #expect(try CRE(bytes: charname.serialize()) == CRE(bytes: CRE(bytes: charname.serialize()).serialize()))

        // Slot values that didn't match the uses are left alone.
        charname.memorizationInfo[innate].memorizableAfterEffects = 5
        try charname.memorize(ResRef("SPIN822"), level: 0, type: 2)
        #expect(slots() == (2, 5, 3))
    }

    @Test("Priest slots include the Wisdom bonus the game adds", .enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func wisdomSlots() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        #expect(text.wisdomBonusSlots(wisdom: 14) == [2, 0, 0, 0, 0, 0, 0])
        #expect(text.wisdomBonusSlots(wisdom: 8) == [0, 0, 0, 0, 0, 0, 0])
        #expect(text.wisdomBonusSlots(wisdom: 40) == text.wisdomBonusSlots(wisdom: 25))

        // Jaheira (druid, Wisdom 14, Honorary Ring of Sune): 3 level-1 slots stored, 6 in the game.
        let character = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam")).party[3]
        let level1 = try #require(CharacterDetails(character: character, text: text).memorization.first { $0.type == .priest && $0.level == 1 })
        #expect(level1.slots == 3 && level1.wisdomSlots == 2 && level1.totalSlots == 6 && level1.spells.count == 5)

        var jaheira = try #require(character.creature.cre)
        #expect(throws: SpellEditError.levelFull(level: 0)) { try jaheira.memorize(ResRef("SPPR101"), level: 0, type: 0, extraSlots: 2) }
        let row = try #require(jaheira.memorizationRow(level: 0, type: 0))
        try jaheira.forget(memorizedIndex: Int(jaheira.memorizationInfo[row].firstMemorizedIndex))
        #expect(throws: SpellEditError.levelFull(level: 0)) { try jaheira.memorize(ResRef("SPPR101"), level: 0, type: 0) }
        try jaheira.memorize(ResRef("SPPR101"), level: 0, type: 0, extraSlots: 2)
        #expect(jaheira.memorized(row: row).count == 5)
        #expect(jaheira.memorizationInfo[row].memorizable == 3, "stored slots are left alone")
    }

    /// Slot counts checked in the game on the SoD prologue save (Jaheira 6, Dynaheir 10 at level 1).
    @Test("Slots from worn items and Wisdom, as the game counts them", .enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func runtimeSlots() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        var gam = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam"))
        func totals(_ member: Int, _ type: CharacterDetails.SpellType) -> [Int: Int] {
            Dictionary(CharacterDetails(character: gam.party[member], text: text).memorization
                .filter { $0.type == type }.map { ($0.level, $0.totalSlots) }, uniquingKeysWith: { a, _ in a })
        }
        // Jaheira: stored 3/3/2, Wisdom 14 (+2 at level 1), ring +1 at levels 1–4 (none at 4: no base slot).
        #expect(totals(3, .priest) == [1: 6, 2: 4, 3: 3])
        // Dynaheir (Invoker 7): stored 5/4/3/2 (specialist slot included), Evermemory doubles level 1.
        #expect(totals(5, .wizard) == [1: 10, 2: 4, 3: 3, 4: 2])
        let dynaheir = try #require(CharacterDetails(character: gam.party[5], text: text).memorization.first { $0.type == .wizard && $0.level == 1 })
        #expect(dynaheir.isDoubled && dynaheir.itemSlots == 0 && dynaheir.wisdomSlots == 0)

        let ring = try #require((0 ..< 40).first { gam.party[3].creature.cre?.item(inSlot: $0)?.resource.name == "RING22" })
        try gam.editCreature(partyIndex: 3) { try $0.removeItem(fromSlot: ring) }
        #expect(totals(3, .priest) == [1: 5, 2: 3, 3: 2])
        try gam.updateCreature(partyIndex: 3) { $0.wisdom = 18 } // MXSPLWIS 18: +2/+2/+1/+1
        #expect(totals(3, .priest) == [1: 5, 2: 5, 3: 3])
    }

    /// Checked in the game: the ToB sorcerer with a Ring of Acuity has 8 level-2 casts (6 stored).
    @Test("Item slot bonuses for a sorcerer", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func sorcererSlots() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeToBContainers)
        let gam = try GAM(bytes: Fixture.bg2eeToBContainers.read("BALDUR.gam"))
        let levels = CharacterDetails(character: gam.party[0], text: text).memorization.filter { $0.type == .wizard }
        let totals = Dictionary(levels.map { ($0.level, $0.totalSlots) }, uniquingKeysWith: { a, _ in a })
        #expect(totals == [1: 6, 2: 8, 3: 7, 4: 7, 5: 6, 6: 6, 7: 5, 8: 3]) // ring: +2 at 2, +1 at 3 and 4
        #expect(levels.allSatisfy { $0.isSpontaneous })
        #expect(levels.first { $0.level == 2 }?.slots == 6, "copies per spell stay as stored")
    }

    /// `tob-slept` is what the game wrote after the `tob-containers` sorcerer (Ring of Acuity)
    /// rested: 8 copies of each level-2 spell and 7 at levels 3–4, all ready, stored slots still 6.
    /// Heal & Refill with those casts per day gives exactly the same spell data.
    @Test func sorcererRefillWithItemCasts() throws {
        var cre = try creature(.bg2eeToBContainers)
        let rows = (1 ... 3).map { cre.memorizationRow(level: $0, type: 1)! }
        let before = runs(cre)
        cre.healAndRefill(spontaneousCopies: [rows[0]: 8, rows[1]: 7, rows[2]: 7])
        expectConsistent(cre, "refill")
        let slept = try creature(.bg2eeToBSlept)
        #expect(cre.memorizationInfo == slept.memorizationInfo && cre.memorizedSpells == slept.memorizedSpells
                && cre.knownSpells == slept.knownSpells, "differs from what the game wrote after resting")
        func expected(_ row: Int, _ copies: Int) -> [String] {
            var order: [String] = []
            for name in before[row].map({ String($0.dropLast()) }) where !order.contains(name) { order.append(name) }
            return order.flatMap { Array(repeating: $0 + "*", count: copies) }
        }
        #expect(runs(cre)[rows[0]] == expected(rows[0], 8))
        #expect(runs(cre)[rows[1]] == expected(rows[1], 7))
        #expect(runs(cre)[rows[2]] == expected(rows[2], 7))
        #expect(cre.memorizationInfo[rows[0]].memorizable == 6, "stored slots stay as they are")
        var others = before
        for row in rows { others[row] = runs(cre)[row] }
        #expect(runs(cre) == others, "other levels changed")

        // Casts left with the item's copies: 8 per spell, 3 ready, spent first.
        try cre.setCastsLeft(3, level: 1, type: 1, copies: 8)
        let spell = cre.memorized(row: rows[0]).prefix(8).map { $0.flags & 1 }
        #expect(spell == [0, 0, 0, 0, 0, 1, 1, 1])
        // Without the ring: back to 6 copies, spent ones dropped first; never below stored slots.
        try cre.setCastsLeft(3, level: 1, type: 1, copies: 4)
        #expect(cre.copiesPerSpell(row: rows[0]) == 6)
        #expect(cre.readyPerSpell(row: rows[0]) == 3)
        try cre.addKnownSpell(ResRef("SPWI213"), level: 1, type: 1, spontaneous: true, copies: 8)
        #expect(cre.memorized(row: rows[0]).filter { $0.resource.name == "SPWI213" }.count == 8)
        expectConsistent(cre, "casts left and add")
        #expect(try CRE(bytes: cre.serialize()) == CRE(bytes: CRE(bytes: cre.serialize()).serialize()))
    }

    @Test("HLAs: the class table for multi/dual-classes, and the HLAs taken", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func highLevelAbilitiesTaken() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        let character = try GAM(bytes: Fixture.bg2eeSoAHighLevelAbilities.read("BALDUR.gam")).party[0]
        let cre = try #require(character.creature.cre)
        // Kensai dual-classed to thief: FIGHTER_THIEF's table (LUFT0), not the Kensai's (Fi0).
        let table = try #require(text.highLevelAbilityTable(classID: cre.header.classID, kit: cre.header.kit))
        #expect(Set((910 ... 919).map { "SPCL\($0)" }).isSubset(of: Set(table.map(\.resref))))
        #expect(table.filter(\.isPassive).map(\.resref) == ["SPCL915"])
        #expect(text.highLevelAbilities(classID: cre.header.classID, kit: cre.header.kit)?.contains("SPCL915") == false,
                "passive HLAs can't be added as spells")
        // A single-class Kensai still gets the fighter table.
        #expect(text.highLevelAbilities(classID: 2, kit: cre.header.kit)?.first == "SPCL900")

        let taken = CharacterDetails(character: character, text: text).highLevelAbilities
        let counts = Dictionary(taken.map { ($0.resref, $0.count) }, uniquingKeysWith: +)
        #expect(counts == ["SPCL910": 2, "SPCL911": 2, "SPCL912": 2, "SPCL913": 2, "SPCL914": 2, "SPCL915": 1,
                           "SPCL916": 1, "SPCL917": 2, "SPCL918": 2, "SPCL919": 2])
        #expect(taken.filter(\.isPassive).map(\.name) == ["Use Any Item"])
        #expect(taken.map(\.resref) == taken.map(\.resref).sorted(), "table order")
    }

    @Test func slotBonusDecoding() {
        var bonus = SlotBonuses()
        bonus.apply(parameter1: 1, parameter2: 0b1111) // +1 at levels 1–4
        bonus.apply(parameter1: UInt32(bitPattern: -1), parameter2: 0b10) // −1 at level 2
        #expect(bonus.added.prefix(5) == [1, 0, 1, 1, 0])
        bonus.apply(parameter1: 2, parameter2: 0) // doubles levels 1–2
        bonus.apply(parameter1: 5, parameter2: 0x200) // doubles level 5 only
        #expect(bonus.doubled == [0, 1, 4])
        #expect(bonus.total(level: 0, base: 3, wisdom: 2) == 12) // (3 + 2 + 1) × 2
        #expect(bonus.total(level: 3, base: 0) == 0, "no slots at a level the character can't cast")
        #expect(bonus.total(level: 4, base: 1) == 2)
    }

    @Test func healAndRefill() throws {
        var sorcerer = try creature(.bg2eeToBSequencersCast)
        sorcerer.memorizedSpells[0].flags = 0x2 // spent and disabled: the disabled bit stays
        sorcerer.header.currentHitPoints = 3
        sorcerer.header.fatigue = 40
        sorcerer.header.intoxication = 25
        let before = sorcerer
        sorcerer.healAndRefill()
        #expect(sorcerer.header.fatigue == 0 && sorcerer.header.intoxication == 0)
        #expect(sorcerer.memorizedSpells.allSatisfy { $0.flags & 1 != 0 })
        #expect(sorcerer.memorizedSpells[0].flags == 0x3)
        #expect(sorcerer.header.currentHitPoints == Int16(sorcerer.header.maxHP))
        #expect(sorcerer.knownSpells == before.knownSpells && sorcerer.effects == before.effects && sorcerer.items == before.items)
    }

    @Test func unusualLayoutIsRefused() throws {
        var mage = try creature(.bg2eeSoAFamiliar)
        mage.memorizationInfo[0].firstMemorizedIndex += 1
        #expect(throws: SpellEditError.unusualLayout) { try mage.setCastsLeft(1, level: 0, type: 1) }
        #expect(throws: SpellEditError.unusualLayout) { try mage.addKnownSpell(ResRef("SPWI113"), level: 0, type: 1, spontaneous: true) }
    }

    @Test("Spell edits survive Save as Copy; the original stays untouched")
    func throughSaveWriter() throws {
        let copy = try Fixture.bg2eeToBSequencersCast.copyToTemp()
        let folder = copy.deletingLastPathComponent().appendingPathComponent("000000051-Spells", isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: folder)
        let originalGAM = Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam")))
        let save = try SaveGame(at: folder)
        var gam = save.gam
        try gam.editCreature(partyIndex: 0) { cre in
            try cre.addKnownSpell(ResRef("SPWI112"), level: 0, type: 1, spontaneous: true)
            try cre.setCastsLeft(5, level: 0, type: 1)
            cre.healAndRefill()
        }
        let written = try SaveWriter.writeCopy(of: save, gam: gam)
        #expect(try SaveGame(at: written).gam.serialize() == gam.serialize())
        let cre = try #require(try SaveGame(at: written).gam.party[0].creature.cre)
        #expect(cre.knownSpells.contains { $0.resource.name == "SPWI112" })
        #expect(cre.memorizedSpells.allSatisfy { $0.flags & 1 != 0 })
        #expect(Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam"))) == originalGAM)
    }

    @Test("Spell catalog and HLA tables", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func catalogAndHLAs() throws {
        let text = try GameText(install: GameInstall(game: .bg2ee, root: try #require(Game.bg2ee.installURL)))
        let catalog = text.spellCatalog()
        let missile = try #require(catalog.first { $0.resref == "SPWI112" })
        #expect(missile.name == "Magic Missile" && missile.level == 1 && missile.spellbookType == 1)
        #expect(catalog.first { $0.resref == "SPPR101" }?.spellbookType == 0)
        // Sorcerer (class 19): Dragon's Breath is a GA_ ability; AP_ (passive) ones aren't listed.
        let sorcerer = try #require(text.highLevelAbilities(classID: 19, kit: 0))
        #expect(sorcerer.contains("SPWI922") && !sorcerer.contains("SPCL928"))
        let fighter = try #require(text.highLevelAbilities(classID: 2, kit: 0))
        #expect(fighter.contains("SPCL900"))
        #expect(text.highLevelAbilities(classID: 255, kit: 0) == nil)

        // In-game descriptions (the info popovers).
        #expect(text.spellDescription("SPWI112")?.contains("Magic Missile") == true)
        let ring = try #require(text.itemDescription("RING40"))
        #expect(ring.contains("Rings of Wizardry"))
        #expect(text.itemDescription("RING40", identified: false) != ring, "unidentified text differs")
        #expect(text.spellDescription("NOSUCHSP") == nil)
    }

    @Test("Giving back matches names as the engine does, whatever their case")
    func giveBackLowerCaseRecords() throws {
        let gam = try GAM(bytes: Fixture.bg2eeSoAHighLevelAbilities.read("BALDUR.gam"))
        var cre = try #require(gam.party[0].creature.cre)
        let lower = ResRef("spcl915")
        for i in cre.effects.indices where cre.effects[i].opcode == 313 && cre.effects[i].resource.matches(lower) {
            cre.effects[i].resource = lower
        }
        for i in cre.knownSpells.indices where cre.knownSpells[i].resource.matches(lower) { cre.knownSpells[i].resource = lower }
        for i in cre.memorizedSpells.indices where cre.memorizedSpells[i].resource.matches(lower) { cre.memorizedSpells[i].resource = lower }
        #expect(cre.highLevelAbilityPicks["SPCL915"] == 1)

        try cre.removeHighLevelAbility(GameText.HighLevelAbility(resref: "SPCL915", isPassive: false), spell: nil)
        #expect(cre.highLevelAbilityPicks["SPCL915"] == nil)
        #expect(!cre.knownSpells.contains { $0.resource.matches(lower) })
        #expect(!cre.memorizedSpells.contains { $0.resource.matches(lower) })
        #expect(throws: SpellEditError.alreadyKnown("spcl910")) {
            try cre.addKnownSpell(ResRef("spcl910"), level: 0, type: CRE.innateType, spontaneous: false)
        }
    }
}
