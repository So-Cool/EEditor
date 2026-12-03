import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 4: container contents, from the save or the game, edited and saved.
@Suite("Containers")
struct ContainerTests {
    private func item(_ type: UInt16, _ resref: String = "X") -> ItemInfo {
        ItemInfo(resref: resref, name: resref, type: type, stackAmount: 1, maxCharges: [], icon: ResRef(""),
                 isTwoHanded: false, hasItemSlotAbility: false)
    }

    @Test func fromTheSave() throws {
        let sav = try SAV(bytes: Fixture.sodKeyRing.read("BALDUR.SAV"))
        let ring = try #require(try Containers.store(for: "BDKEYR", sav: sav, resources: nil))
        #expect(ring.items.map(\.item.resource.name) == ["BDKEY14", "BDKEY11"])
        #expect(try Containers.store(for: "BAG29", sav: sav, resources: nil) == nil) // not in this save, no game data
    }

    @Test("A container the game hasn't changed comes from game data", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func fromGameData() throws {
        let resources = try ResourceManager(installRoot: try #require(Game.bg2ee.installURL), language: "en_US")
        let sav = try SAV(bytes: Fixture.bg2eeToBSorcerer.read("BALDUR.SAV"))
        let bag = try #require(try Containers.store(for: "BAG29", sav: sav, resources: resources))
        #expect(bag.items.count == 19 && bag.isContainer)
        #expect(try Containers.store(for: "SW1H01", sav: sav, resources: resources) == nil) // not a container
    }

    @Test func fits() throws {
        let sav = try SAV(bytes: Fixture.bg2eeToBContainers.read("BALDUR.SAV"))
        var gems = try #require(try Containers.store(for: "BAG02", sav: sav, resources: nil))
        #expect(gems.fit(item(0x22), containerName: "Gem Bag") == .fits)
        // The list is joined as the user's locale joins lists (en_US adds a serial comma).
        let kinds = ListFormatter.localizedString(byJoining: ["amulets", "gems", "rings"])
        #expect(gems.fit(item(0x09), containerName: "Gem Bag") == .refused("The Gem Bag only takes \(kinds)."))
        let potions = try #require(try Containers.store(for: "BAG06", sav: sav, resources: nil))
        #expect(potions.fit(item(0x09), containerName: "Potion Case") == .fits)
        // Full: no more, but replacing an entry is still fine.
        while gems.items.count < Int(gems.capacity) { gems.addItem(CREItem(resource: ResRef("MISC22"), charges1: 1, flags: 1)) }
        #expect(gems.fit(item(0x22), containerName: "Gem Bag") == .refused("The Gem Bag is full (100 items)."))
        #expect(gems.fit(item(0x22), containerName: "Gem Bag", replacing: 0) == .fits)
    }

    @Test("A container-only edit saves a copy with the new store and an unchanged GAM")
    func saveContainerEdit() throws {
        let copy = try Fixture.bg2eeToBContainers.copyToTemp()
        let folder = copy.deletingLastPathComponent().appendingPathComponent("000000053-containers", isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: folder)
        let originalSAV = Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.SAV")))
        let save = try SaveGame(at: folder)
        var sav = try #require(try save.loadSAV())
        var bag = try #require(try Containers.store(for: "BAG29", sav: sav, resources: nil))
        try bag.removeItem(at: 0)
        bag.addItem(CREItem(resource: ResRef("POTN08"), charges1: 1, flags: 1), stock: 5)
        try bag.setItem(CREItem(resource: ResRef("WAND13"), charges1: 7, flags: 1), at: 18)
        try sav.setMember(name: Containers.memberName("BAG29"), data: bag.serialize())

        let written = try SaveWriter.writeCopy(of: save, gam: save.gam, sav: sav)
        #expect(try Data(contentsOf: written.appendingPathComponent("BALDUR.gam")) == Data(contentsOf: folder.appendingPathComponent("BALDUR.gam")))
        let reopened = try #require(try Containers.store(for: "BAG29", sav: try SaveGame(at: written).loadSAV(), resources: nil))
        #expect(reopened.items == bag.items)
        let newSAV = try #require(try SaveGame(at: written).loadSAV())
        let oldSAV = try SAV(bytes: originalSAV)
        #expect(newSAV.entries.filter { $0.name != "BAG29.sto" } == oldSAV.entries.filter { $0.name != "BAG29.sto" })
        #expect(Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.SAV"))) == originalSAV)
    }

    @Test("A store the save didn't have is added where the engine puts it", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func addStoreToSave() throws {
        let resources = try ResourceManager(installRoot: try #require(Game.bg2ee.installURL), language: "en_US")
        let copy = try Fixture.bg2eeToBSorcerer.copyToTemp()
        let folder = copy.deletingLastPathComponent().appendingPathComponent("000000050-sorcerer", isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: folder)
        let save = try SaveGame(at: folder)
        var sav = try #require(try save.loadSAV())
        var bag = try #require(try Containers.store(for: "BAG29", sav: sav, resources: resources))
        bag.addItem(CREItem(resource: ResRef("MISC07"), charges1: 100, flags: 1))
        try sav.setMember(name: Containers.memberName("BAG29"), data: bag.serialize())
        let written = try SaveWriter.writeCopy(of: save, gam: save.gam, sav: sav)
        let names = try #require(try SaveGame(at: written).loadSAV()).entries.map(\.name)
        #expect(names == ["AR4000.are", "BAG29.sto", "WORLDM25.wmp", "DEFAULT.toh"])
        #expect(try Containers.store(for: "BAG29", sav: try SaveGame(at: written).loadSAV(), resources: resources)?.items.count == 20)
    }
}
