import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 3: adding, replacing and removing party members' items.
@Suite("Editing items")
struct ItemEditTests {
    /// Each fixture's first party member carrying an item, with an empty and an occupied slot.
    private func firstMember(_ fixture: Fixture) throws -> (GAM, CRE, member: Int, empty: Int, occupied: Int) {
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        let member = try #require(gam.party.indices.first { i in
            guard let cre = gam.party[i].creature.cre else { return false }
            return (0 ..< cre.itemSlotCount).contains { cre.item(inSlot: $0) != nil }
        }, "\(fixture): nobody carries anything")
        let cre = try #require(gam.party[member].creature.cre)
        let slots = 0 ..< cre.itemSlotCount
        let empty = try #require(slots.last { cre.item(inSlot: $0) == nil }, "\(fixture): no empty slot")
        let occupied = try #require(slots.first { cre.item(inSlot: $0) != nil })
        return (gam, cre, member, empty, occupied)
    }

    /// Slot → resref for every slot, to check that other slots still hold the same items.
    private func contents(_ cre: CRE) -> [Int: String] {
        var result: [Int: String] = [:]
        for slot in 0 ..< cre.itemSlotCount { if let item = cre.item(inSlot: slot) { result[slot] = item.resource.name } }
        return result
    }

    @Test("Into an empty slot: appended, parses back, others unchanged", arguments: Fixture.allCases)
    func addToEmptySlot(_ fixture: Fixture) throws {
        var (gam, cre, member, empty, _) = try firstMember(fixture)
        let before = contents(cre)
        try gam.editCreature(partyIndex: member) { try $0.setItem(CREItem(resource: ResRef("POTN08"), charges1: 3, flags: 1), inSlot: empty) }
        let reparsed = try #require(try GAM(bytes: gam.serialize()).party[member].creature.cre)
        #expect(reparsed.items.count == cre.items.count + 1)
        #expect(reparsed.item(inSlot: empty) == CREItem(resource: ResRef("POTN08"), charges1: 3, flags: 1))
        var expected = before
        expected[empty] = "POTN08"
        #expect(contents(reparsed) == expected)
        #expect(reparsed.knownSpells == cre.knownSpells && reparsed.effects == cre.effects)
    }

    @Test("Replacing keeps the size; only that entry changes", arguments: Fixture.allCases)
    func replace(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.gam")
        var (gam, cre, member, _, occupied) = try firstMember(fixture)
        var item = try #require(cre.item(inSlot: occupied))
        item.charges1 = 7
        item.isStolen.toggle()
        try gam.editCreature(partyIndex: member) { try $0.setItem(item, inSlot: occupied) }
        let written = try gam.serialize()
        #expect(written.count == original.count)
        let entry = Int(gam.party[member].npc.creOffset) + Int(cre.header.itemsOffset) + Int(cre.itemSlots[occupied]) * 0x14
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: Set(entry ..< entry + 0x14)), "\(fixture): bytes outside the item entry changed")
        #expect(try GAM(bytes: written).party[member].creature.cre?.item(inSlot: occupied) == item)
    }

    @Test("Removing keeps every other slot pointing at its item", arguments: Fixture.allCases)
    func remove(_ fixture: Fixture) throws {
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        let cre = try #require(gam.party[0].creature.cre)
        for slot in 0 ..< cre.itemSlotCount where cre.item(inSlot: slot) != nil {
            var edited = gam
            try edited.editCreature(partyIndex: 0) { try $0.removeItem(fromSlot: slot) }
            let reparsed = try #require(try GAM(bytes: edited.serialize()).party[0].creature.cre)
            var expected = contents(cre)
            expected[slot] = nil
            #expect(contents(reparsed) == expected, "\(fixture): removing slot \(slot) moved other items")
            #expect(reparsed.items.count == cre.items.count - 1)
            if cre.selectedWeaponSlot == slot {
                #expect(reparsed.itemSlots[reparsed.itemSlots.count - 2] == 1000, "selected weapon not reset to fist")
            } else {
                #expect(reparsed.itemSlots.suffix(2) == cre.itemSlots.suffix(2))
            }
        }
    }

    @Test func selectedWeapon() throws {
        let gam = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam"))
        // Party member 0 has weapon 1 selected (0); members 3–5 quiver 1 (−24, a launcher).
        #expect(gam.party[0].creature.cre?.selectedWeaponSlot == 9)
        #expect(gam.party[3].creature.cre?.selectedWeaponSlot == 13)
        let pst = try GAM(bytes: Fixture.psteeNewGame.read("BALDUR.gam"))
        #expect(pst.party[0].creature.cre?.selectedWeaponSlot == nil)
    }

    @Test func errors() throws {
        var (gam, _, _, empty, _) = try firstMember(.bgeeMulticlass)
        #expect(throws: ItemEditError.slotEmpty(empty)) { try gam.editCreature(partyIndex: 0) { try $0.removeItem(fromSlot: empty) } }
        #expect(throws: ItemEditError.noSuchSlot(38)) { try gam.editCreature(partyIndex: 0) { try $0.setItem(CREItem(resource: ResRef("X")), inSlot: 38) } }
    }

    @Test("Item edits survive Save as Copy; the original stays untouched", arguments: Fixture.allCases)
    func throughSaveWriter(_ fixture: Fixture) throws {
        let copy = try fixture.copyToTemp()
        let folder = copy.deletingLastPathComponent().appendingPathComponent("000000051-Items", isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: folder)
        let originalGAM = Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam")))
        let save = try SaveGame(at: folder)
        var (gam, _, member, empty, occupied) = try firstMember(fixture)
        gam = save.gam
        // Two new items, one removed: the creature grows, so its sections move.
        let secondEmpty = try #require((0 ..< 38).first { $0 != empty && gam.party[member].creature.cre?.item(inSlot: $0) == nil && $0 != 37 })
        try gam.editCreature(partyIndex: member) { cre in
            try cre.removeItem(fromSlot: occupied)
            try cre.setItem(CREItem(resource: ResRef("MISC07"), charges1: 50, flags: 1), inSlot: empty)
            try cre.setItem(CREItem(resource: ResRef("POTN08"), charges1: 2, flags: 1), inSlot: secondEmpty)
        }
        let written = try SaveWriter.writeCopy(of: save, gam: gam)
        let reopened = try #require(try SaveGame(at: written).gam.party[member].creature.cre)
        #expect(reopened.item(inSlot: empty)?.resource.name == "MISC07")
        #expect(reopened.item(inSlot: secondEmpty)?.resource.name == "POTN08")
        #expect(reopened.item(inSlot: occupied) == nil)
        #expect(try SaveGame(at: written).gam.serialize() == gam.serialize())
        #expect(Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.gam"))) == originalGAM)
    }

    // MARK: Slot rules against real data

    @Test("Every item equipped in the fixtures fits its slot's rule", arguments: [Game.bgee, .bg2ee, .iwdee])
    func rulesMatchFixtures(_ game: Game) throws {
        guard let root = game.installURL else { return } // game data not available (CI)
        let id: GameID = game == .bg2ee ? .bg2ee : game == .iwdee ? .iwdee : .bgee
        let text = try GameText(install: GameInstall(game: id, root: root))
        var checked = 0
        for fixture in Fixture.allCases where fixture.game == game || (game == .bgee && fixture.game == .sod) {
            let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
            for member in gam.party {
                guard let cre = member.creature.cre else { continue }
                for slot in 0 ..< cre.itemSlotCount {
                    guard let item = cre.item(inSlot: slot), let info = text.itemInfo(item.resource.name) else { continue }
                    let fit = SlotRules.check(info, slot: slot, layout: .standard, game: id)
                    #expect(fit == .fits, "\(fixture): \(info.name) [\(info.resref), type 0x\(String(info.type, radix: 16))] in \(InventoryLayout.standard.slot(slot).label): \(fit)")
                    checked += 1
                }
            }
        }
        #expect(checked > 0)
    }

    @Test("The catalog lists every item with names, types and starting charges", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func catalog() throws {
        let text = try GameText(install: GameInstall(game: .bg2ee, root: try #require(Game.bg2ee.installURL)))
        let catalog = text.itemCatalog()
        #expect(catalog.count > 2000)
        let potion = try #require(catalog.first { $0.resref == "POTN08" })
        #expect(potion.name == "Potion of Healing" && potion.isStackable && potion.startingCharges == [1, 0, 0])
        let wand = try #require(catalog.first { $0.resref == "WAND03" })
        #expect(wand.type == 0x23 && !wand.isStackable && wand.startingCharges[0] > 0)
        #expect(SlotRules.check(potion, slot: 18, layout: .standard, game: .bg2ee) == .fits)
        #expect(SlotRules.check(potion, slot: 0, layout: .standard, game: .bg2ee) == .refused("The helmet slot only takes headgear."))
        #expect(SlotRules.check(potion, slot: 25, layout: .standard, game: .bg2ee) == .fits)
        #expect(!SlotRules.check(potion, slot: 37, layout: .standard, game: .bg2ee).fits)
    }

    @Test func pstRules() {
        let ring = ItemInfo(resref: "X", name: "X", type: 0x0A, stackAmount: 1, maxCharges: [], icon: ResRef(""),
                            isTwoHanded: false, hasItemSlotAbility: false)
        let layout = InventoryLayout(slots: [0: .init(index: 0, label: "Left earring", group: .equipped),
                                             20: .init(index: 20, label: "Inventory 1", group: .backpack)])
        #expect(SlotRules.check(ring, slot: 20, layout: layout, game: .pstee) == .fits)
        #expect(!SlotRules.check(ring, slot: 0, layout: layout, game: .pstee).fits)
        #expect(SlotRules.check(ring, slot: 0, layout: layout, game: .pstee, occupantType: 0x0A) == .fits)
    }
}
