import Foundation
import Testing
@testable import EEditorCore

/// STO V1.0:
/// stores and container contents round-trip;
/// new and replaced SAV members are written exactly as the engine writes them.
@Suite("STO and container stores")
struct STOTests {
    /// Every store member in a fixture's SAV.
    private func stores(_ fixture: Fixture) throws -> [(SAVEntry, [UInt8])] {
        let sav = try SAV(bytes: fixture.read("BALDUR.SAV"))
        return try sav.entries.filter { $0.name.uppercased().hasSuffix(".STO") }.map { ($0, try $0.data()) }
    }

    @Test("Game-written stores round-trip byte-for-byte", arguments: Fixture.allCases)
    func fixtureRoundTrip(_ fixture: Fixture) throws {
        for (entry, bytes) in try stores(fixture) {
            let sto = try STO(bytes: bytes)
            #expect(sto.serialize() == bytes, "\(fixture): \(entry.name)")
            #expect(sto.isContainer)
            // Level-9 compression reproduces the engine's bytes.
            #expect(try Zlib.deflate(bytes) == entry.compressed, "\(fixture): \(entry.name) compression")
        }
    }

    @Test func fixtureContents() throws {
        let bags = Dictionary(uniqueKeysWithValues: try stores(.bg2eeToBContainers).map { ($0.0.name, try STO(bytes: $0.1)) })
        #expect(Set(bags.keys) == ["BAG02.sto", "BAG03.sto", "BAG05.sto", "BAG06.sto", "BAG29.sto"])
        #expect(bags["BAG29.sto"]?.items.count == 21)
        #expect(bags["BAG29.sto"]?.items.first { $0.item.resource.name == "WAND13" }?.item.charges1 == 50)
        #expect(bags["BAG05.sto"]?.items.map(\.stock) == [40, 40, 40])
        #expect(bags["BAG02.sto"]?.acceptedTypes == [0x01, 0x22, 0x0A])
        #expect(bags["BAG02.sto"]?.capacity == 100)
        let ring = try #require(try stores(.sodKeyRing).first.map { try STO(bytes: $0.1) })
        #expect(ring.items.map(\.item.resource.name) == ["BDKEY14", "BDKEY11"])
        #expect(ring.acceptedTypes == [0x08])
    }

    @Test("Removing a store member and setting it again reproduces the engine's SAV",
          arguments: [Fixture.bg2eeToBContainers, .sodKeyRing, .sodFullParty])
    func reinsertMember(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.SAV")
        for (entry, bytes) in try stores(fixture) {
            var sav = try SAV(bytes: original)
            sav.entries.removeAll { $0.name == entry.name }
            try sav.setMember(name: entry.name, data: bytes)
            #expect(sav.serialize() == original, "\(fixture): re-inserting \(entry.name) moved or changed something")
        }
    }

    @Test("A talk-table override added to a SAV without one goes where the engine puts it", arguments: Fixture.allCases)
    func reinsertOverride(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.SAV")
        var sav = try SAV(bytes: original)
        let toh = try #require(sav.entries.first { $0.name.uppercased().hasSuffix(".TOH") })
        sav.entries.removeAll { $0.name == toh.name }
        try sav.setMember(name: toh.name, data: try toh.data())
        #expect(sav.serialize() == original, "\(fixture): DEFAULT.TOH re-added elsewhere")
    }

    @Test func replaceMember() throws {
        var sav = try SAV(bytes: Fixture.bg2eeToBContainers.read("BALDUR.SAV"))
        let others = sav.entries.filter { $0.name != "BAG02.sto" }
        var bag = try STO(bytes: try #require(sav.entry(named: "BAG02.STO")).data())
        bag.items.removeLast()
        try sav.setMember(name: "bag02.STO", data: bag.serialize()) // case-insensitive
        let reparsed = try SAV(bytes: sav.serialize())
        #expect(try STO(bytes: try #require(reparsed.entry(named: "BAG02.sto")).data()).items.count == 2)
        #expect(reparsed.entries.filter { $0.name != "BAG02.sto" } == others)
        #expect(reparsed.entries.map(\.name) == sav.entries.map(\.name))
    }

    @Test("Adding and removing items relays out and keeps the rest", arguments: ["BAG29.sto", "BAG02.sto", "BAG06.sto"])
    func relayout(_ name: String) throws {
        let sav = try SAV(bytes: Fixture.bg2eeToBContainers.read("BALDUR.SAV"))
        let original = try STO(bytes: try #require(sav.entry(named: name)).data())
        var sto = original
        sto.items.append(STOItem(item: CREItem(resource: ResRef("POTN08"), charges1: 1, flags: 1)))
        sto.items.remove(at: 0)
        sto.items.append(STOItem(item: CREItem(resource: ResRef("MISC22"), charges1: 1, flags: 1), stock: 3))
        let reparsed = try STO(bytes: sto.serialize())
        #expect(reparsed.items == sto.items)
        #expect(reparsed.acceptedTypes == original.acceptedTypes)
        #expect(reparsed.drinks == original.drinks && reparsed.cures == original.cures)
        #expect(reparsed.serialize() == sto.serialize())
        // Header bytes outside the section offsets and counts are unchanged.
        let sectionFields = Set([0x2C, 0x30, 0x34, 0x38, 0x4C, 0x50, 0x70, 0x74].flatMap { $0 ..< $0 + 4 })
        let written = sto.serialize()
        for i in 0 ..< STO.headerSize where !sectionFields.contains(i) {
            #expect(written[i] == original.serialize()[i], "header byte 0x\(String(i, radix: 16)) changed")
        }
        // Emptying the container works too.
        sto.items = []
        #expect(try STO(bytes: sto.serialize()).items.isEmpty)
    }

    @Test("Every shipped store round-trips", arguments: [Game.bgee, .bg2ee, .iwdee])
    func shippedStores(_ game: Game) throws {
        guard let root = game.installURL else { return } // game data not available (CI)
        let resources = try ResourceManager(installRoot: root, language: "en_US")
        var count = 0
        for name in resources.names(of: .sto) {
            let bytes = try #require(try resources.data(name, .sto))
            let sto = try STO(bytes: bytes)
            #expect(sto.serialize() == bytes, "\(game): \(name)")
            count += 1
        }
        #expect(count > 50, "\(game): only \(count) stores")
    }

    @Test func malformed() throws {
        var bytes = Array("STORV1.0".utf8) + [UInt8](repeating: 0, count: STO.headerSize - 8)
        #expect(throws: FormatError.self) { try STO(bytes: Array(bytes.prefix(0x40))) }
        var wrong = bytes
        wrong[0] = UInt8(ascii: "X")
        #expect(throws: FormatError.badSignature(format: "STO", found: "XTOR")) { try STO(bytes: wrong) }
        var v11 = bytes
        v11.replaceSubrange(4 ..< 8, with: Array("V1.1".utf8))
        #expect(throws: FormatError.unsupportedVersion(format: "STO", found: "V1.1")) { try STO(bytes: v11) }
        bytes.setU32(0x1000, at: 0x34) // items far past the end
        bytes.setU32(2, at: 0x38)
        #expect(throws: FormatError.self) { try STO(bytes: bytes) }
        #expect(try STO(bytes: Array("STORV1.0".utf8) + [UInt8](repeating: 0, count: STO.headerSize - 8)).items.isEmpty)
    }
}
