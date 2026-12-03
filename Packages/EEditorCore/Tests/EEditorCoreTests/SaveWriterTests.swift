import Foundation
import Testing
@testable import EEditorCore

/// Saving writes a new "(edit N)" copy and never touches the original.
@Suite("Saving as a copy")
struct SaveWriterTests {
    /// A temp copy of a fixture, renamed like a game save folder.
    private func gameSave(_ fixture: Fixture, folderName: String = "000000051-My Save") throws -> URL {
        let copy = try fixture.copyToTemp()
        let renamed = copy.deletingLastPathComponent().appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.moveItem(at: copy, to: renamed)
        return renamed
    }

    /// File name → (bytes, modification date) for a whole folder.
    private func snapshot(_ folder: URL) throws -> [String: ([UInt8], Date)] {
        var result: [String: ([UInt8], Date)] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) {
            let date = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast
            result[file.lastPathComponent] = (Array(try Data(contentsOf: file)), date)
        }
        return result
    }

    private func expectUnchanged(_ folder: URL, _ before: [String: ([UInt8], Date)]) throws {
        let after = try snapshot(folder)
        #expect(Set(after.keys) == Set(before.keys), "original's files changed")
        for (name, (bytes, date)) in before {
            #expect(after[name]?.0 == bytes, "original \(name) changed")
            #expect(after[name]?.1 == date, "original \(name) was touched")
        }
    }

    private func siblings(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path).sorted()
    }

    @Test("An unedited copy is byte-identical and leaves the original alone", arguments: Fixture.allCases)
    func uneditedCopy(_ fixture: Fixture) throws {
        let folder = try gameSave(fixture)
        let before = try snapshot(folder)
        let save = try SaveGame(at: folder)

        let copy = try SaveWriter.writeCopy(of: save, gam: save.gam)

        #expect(copy.lastPathComponent == "000000051-My Save (edit 1)")
        let copied = try snapshot(copy)
        #expect(Set(copied.keys) == Set(before.keys))
        for (name, (bytes, _)) in before {
            #expect(copied[name]?.0 == bytes, "\(fixture): \(name) differs in the copy")
        }
        try expectUnchanged(folder, before)
        #expect(try siblings(folder) == ["000000051-My Save", "000000051-My Save (edit 1)"], "staging folder left behind")
    }

    @Test("Edited gold and reputation change only those bytes", arguments: Fixture.allCases)
    func editedCopy(_ fixture: Fixture) throws {
        let folder = try gameSave(fixture)
        let before = try snapshot(folder)
        let save = try SaveGame(at: folder)
        var gam = save.gam
        gam.header.gold = 123_456
        gam.header.partyReputation = 170

        let copy = try SaveWriter.writeCopy(of: save, gam: gam)

        let reopened = try SaveGame(at: copy)
        #expect(reopened.gam.header.gold == 123_456)
        #expect(reopened.gam.header.partyReputation == 170)
        #expect(reopened.gam == gam)
        let original = before["BALDUR.gam"]!.0
        let written = Array(try Data(contentsOf: copy.appendingPathComponent("BALDUR.gam")))
        #expect(written.count == original.count)
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: Set(0x18 ..< 0x1C).union(0x54 ..< 0x58)), "\(fixture): bytes outside gold/reputation changed")
        try expectUnchanged(folder, before)
    }

    @Test func numbering() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let save = try SaveGame(at: folder)
        let first = try SaveWriter.writeCopy(of: save, gam: save.gam)
        let second = try SaveWriter.writeCopy(of: save, gam: save.gam)
        #expect(first.lastPathComponent == "000000051-My Save (edit 1)")
        #expect(second.lastPathComponent == "000000051-My Save (edit 2)")

        // A copy of a copy continues the numbering instead of nesting.
        let third = try SaveWriter.writeCopy(of: try SaveGame(at: first), gam: save.gam)
        #expect(third.lastPathComponent == "000000051-My Save (edit 3)")

        // Gaps aren't reused.
        try FileManager.default.removeItem(at: second)
        #expect(SaveWriter.copyFolderName(for: folder) == "000000051-My Save (edit 4)")
    }

    @Test func numberingIgnoresOtherSlotsAndNames() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let parent = folder.deletingLastPathComponent()
        for other in ["000000052-My Save (edit 7)", "000000051-Other (edit 9)", "000000051-My Save (edit x)"] {
            try FileManager.default.createDirectory(at: parent.appendingPathComponent(other), withIntermediateDirectories: false)
        }
        #expect(SaveWriter.copyFolderName(for: folder) == "000000051-My Save (edit 1)")
    }

    @Test func folderWithoutSlot() throws {
        let folder = try gameSave(.bgeeMulticlass, folderName: "My Save")
        let save = try SaveGame(at: folder)
        let copy = try SaveWriter.writeCopy(of: save, gam: save.gam)
        #expect(copy.lastPathComponent == "My Save (edit 1)")
    }

    @Test func nameParsing() {
        #expect(SaveWriter.editNumber("My Save (edit 12)")! == ("My Save", 12))
        #expect(SaveWriter.editNumber("My Save (edit )") == nil)
        #expect(SaveWriter.editNumber("My Save (edit 1) x") == nil)
        #expect(SaveWriter.baseName("Quick-Save (edit 1) (edit 2)") == "Quick-Save (edit 1)")
        #expect(SaveWriter.baseName("Chapter 1 Start") == "Chapter 1 Start")
    }

    @Test("An existing folder with the copy's name is never replaced")
    func collision() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let save = try SaveGame(at: folder)
        // Appears between choosing the name and publishing: simulated from the staging hook.
        let squatter = folder.deletingLastPathComponent().appendingPathComponent("000000051-My Save (edit 1)")
        #expect(throws: SaveWriteError.nameTaken("000000051-My Save (edit 1)")) {
            try SaveWriter.writeCopy(of: save, gam: save.gam, sav: nil) { _ in
                try FileManager.default.createDirectory(at: squatter, withIntermediateDirectories: false)
                try Data("mine".utf8).write(to: squatter.appendingPathComponent("keep.txt"))
            }
        }
        #expect(try Data(contentsOf: squatter.appendingPathComponent("keep.txt")) == Data("mine".utf8))
        #expect(try siblings(folder) == ["000000051-My Save", "000000051-My Save (edit 1)"], "staging folder left behind")
    }

    @Test("A save that has gone missing says so")
    func originalMissing() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let save = try SaveGame(at: folder)
        try FileManager.default.removeItem(at: folder)
        #expect(throws: SaveWriteError.originalMissing("000000051-My Save")) {
            try SaveWriter.writeCopy(of: save, gam: save.gam)
        }
        #expect(try siblings(folder).isEmpty, "nothing should be created")
    }

    @Test("A copy that doesn't read back is discarded")
    func verificationFailure() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let before = try snapshot(folder)
        let save = try SaveGame(at: folder)
        #expect(throws: SaveWriteError.verificationFailed(file: "BALDUR.bmp")) {
            try SaveWriter.writeCopy(of: save, gam: save.gam, sav: nil) { staging in
                try Data([0]).write(to: staging.appendingPathComponent("BALDUR.bmp"))
            }
        }
        #expect(try siblings(folder) == ["000000051-My Save"])
        try expectUnchanged(folder, before)
    }
    @Test("The copy is the save as it was opened, even if the game rewrote the slot since")
    func originalChangedAfterOpening() throws {
        let folder = try gameSave(.bg2eeToBContainers)
        let opened = try snapshot(folder)
        let save = try SaveGame(at: folder)
        // The game quicksaves into the same slot while EEditor has it open.
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("BALDUR.bmp"))
        try Data([4, 5, 6]).write(to: folder.appendingPathComponent("BALDUR.SAV"))
        try Data([7]).write(to: folder.appendingPathComponent("PORTRT9.bmp"))
        var gam = save.gam
        gam.header.gold = 12345

        let copy = try SaveWriter.writeCopy(of: save, gam: gam)
        let written = try snapshot(copy)
        #expect(Set(written.keys) == Set(opened.keys))
        for (name, (bytes, _)) in opened where name != "BALDUR.gam" {
            #expect(written[name]?.0 == bytes, "\(name) isn't the opened save's")
        }
        #expect(try GAM(bytes: written["BALDUR.gam"]!.0).header.gold == 12345)
    }

    @Test("A SAV that would drop members, or replace one that couldn't be read, is refused")
    func savThatWouldLoseData() throws {
        let folder = try gameSave(.bg2eeToBContainers)
        let save = try SaveGame(at: folder)
        var sav = try #require(try save.loadSAV())
        sav.entries.removeLast()
        #expect(throws: SaveWriteError.wouldLoseData("BALDUR.SAV")) {
            try SaveWriter.writeCopy(of: save, gam: save.gam, sav: sav)
        }

        // An unreadable BALDUR.SAV: an edit can't stand in for it.
        try Data([0x53, 0x41, 0x56, 0x20, 0]).write(to: folder.appendingPathComponent("BALDUR.SAV"))
        let damaged = try SaveGame(at: folder)
        #expect(throws: (any Error).self) { try damaged.loadSAV() }
        var fresh = SAV()
        try fresh.setMember(name: "DEFAULT.TOH", data: TOH().serialize())
        #expect(throws: SaveWriteError.wouldLoseData("BALDUR.SAV")) {
            try SaveWriter.writeCopy(of: damaged, gam: damaged.gam, sav: fresh)
        }
        #expect(try siblings(folder) == ["000000051-My Save"])
    }
    @Test("A copy after a party creature grows: every file reads back, the rest of the party as saved")
    func grownCreatureCopy() throws {
        let folder = try gameSave(.bg2eeSoAFamiliar)
        let save = try SaveGame(at: folder)
        var gam = save.gam
        let before = try #require(gam.party[0].creature.cre)
        let empty = try #require((0 ..< before.itemSlotCount).first { before.item(inSlot: $0) == nil && $0 < 37 })
        try gam.editCreature(partyIndex: 0) { cre in
            try cre.setItem(CREItem(resource: ResRef("MISC07"), charges1: 50, flags: 1), inSlot: empty)
            try cre.addKnownSpell(ResRef("SPWI199"), level: 0, type: 1, spontaneous: false)
        }

        let copy = try SaveGame(at: try SaveWriter.writeCopy(of: save, gam: gam))
        let grown = try #require(copy.gam.party[0].creature.cre)
        #expect(grown.item(inSlot: empty)?.resource == ResRef("MISC07"))
        #expect(grown.knownSpells.contains { $0.resource.matches(ResRef("SPWI199")) })
        #expect(try copy.gam.serialize() == copy.files["BALDUR.gam"])
        for i in 1 ..< save.gam.party.count {
            #expect(try copy.gam.party[i].creature.cre?.serialize() == save.gam.party[i].creature.cre?.serialize())
        }
        for (name, bytes) in save.files where name != "BALDUR.gam" {
            #expect(copy.files[name] == bytes, "\(name) changed")
        }
    }

    @Test("A creature edit that throws leaves the save as it was")
    func throwingEditChangesNothing() throws {
        var gam = try GAM(bytes: Fixture.bg2eeSoAFamiliar.read("BALDUR.gam"))
        let before = try gam.serialize()
        struct Stop: Error {}
        #expect(throws: Stop.self) {
            try gam.editCreature(partyIndex: 0) { cre in
                try cre.addKnownSpell(ResRef("SPWI199"), level: 0, type: 1, spontaneous: false)
                cre.header.gold = 1
                throw Stop()
            }
        }
        #expect(try gam.serialize() == before)
    }
    @Test("A GAM-only edit saves even when a member of BALDUR.SAV is damaged (the SAV is copied as it was)")
    func damagedSAVMemberCopiedAsIs() throws {
        let folder = try gameSave(.bg2eeToBContainers)
        var savBytes = Array(try Data(contentsOf: folder.appendingPathComponent("BALDUR.SAV")))
        let sav = try SAV(bytes: savBytes)
        let world = try #require(sav.entries.firstIndex { $0.name.uppercased().hasSuffix(".WMP") })
        // Flip a byte inside the world map's compressed data: the archive parses, the member doesn't inflate.
        var offset = 8
        for entry in sav.entries[..<world] { offset += 4 + entry.nameBytes.count + 8 + entry.compressed.count }
        offset += 4 + sav.entries[world].nameBytes.count + 8 + 6
        savBytes[offset] ^= 0xFF
        try Data(savBytes).write(to: folder.appendingPathComponent("BALDUR.SAV"))
        #expect(throws: (any Error).self) { try SAV(bytes: savBytes).entries[world].data() }

        let save = try SaveGame(at: folder)
        var gam = save.gam
        gam.header.gold = 4242
        let copy = try SaveGame(at: try SaveWriter.writeCopy(of: save, gam: gam))
        #expect(copy.gam.header.gold == 4242)
        #expect(copy.files["BALDUR.SAV"] == savBytes)
    }

    @Test("Copy numbering ignores case, as macOS does, and absurd numbers")
    func numberingIgnoresCaseAndHugeNumbers() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let parent = folder.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("000000051-my save (edit 1)"), withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("000000051-My Save (edit 9223372036854775807)"), withIntermediateDirectories: false)
        #expect(SaveWriter.copyFolderName(for: folder) == "000000051-My Save (edit 2)")
        let save = try SaveGame(at: folder)
        #expect(try SaveWriter.writeCopy(of: save, gam: save.gam).lastPathComponent == "000000051-My Save (edit 2)")
    }

    @Test("A folder with far more files than a save isn't read whole")
    func notASaveFolder() throws {
        let folder = try gameSave(.bgeeMulticlass)
        for i in 0 ..< 250 { try Data([0]).write(to: folder.appendingPathComponent("stray\(i).txt")) }
        #expect(throws: SaveGameError.notASaveFolder("000000051-My Save")) { try SaveGame(at: folder) }
    }
    @Test("A copy of an engine slot's save (quick, auto, chapter) gets a regular slot of its own")
    func engineSlotCopyGetsRegularSlot() throws {
        let folder = try gameSave(.bgeeMulticlass, folderName: "000000001-Quick-Save")
        let parent = folder.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("000000057-Somewhere"), withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("000000040-Quick-Save (edit 3)"), withIntermediateDirectories: false)
        let save = try SaveGame(at: folder)
        let copy = try SaveWriter.writeCopy(of: save, gam: save.gam)
        #expect(copy.lastPathComponent == "000000058-Quick-Save (edit 4)")
        #expect(try siblings(folder) == ["000000001-Quick-Save", "000000040-Quick-Save (edit 3)", "000000057-Somewhere", "000000058-Quick-Save (edit 4)"])
    }

    @Test("A long name is shortened so the copy's name fits the file system")
    func longNameFits() throws {
        let long = "000000051-" + String(repeating: "Ä", count: 120)  // 240 bytes in UTF-8
        let folder = try gameSave(.bgeeMulticlass, folderName: long)
        let save = try SaveGame(at: folder)
        let copy = try SaveWriter.writeCopy(of: save, gam: save.gam)
        #expect(copy.lastPathComponent.utf8.count <= 255)
        #expect(copy.lastPathComponent.hasPrefix("000000051-ÄÄÄ") && copy.lastPathComponent.hasSuffix(" (edit 1)"))
    }

    @Test("A linked file is copied as a file; hidden files and folders aren't part of the save")
    func linkedAndHiddenFiles() throws {
        let folder = try gameSave(.bgeeMulticlass)
        let fm = FileManager.default
        let portrait = folder.appendingPathComponent("PORTRT0.bmp")
        let elsewhere = folder.deletingLastPathComponent().appendingPathComponent("portrait-elsewhere.bmp")
        try fm.moveItem(at: portrait, to: elsewhere)
        try fm.createSymbolicLink(at: portrait, withDestinationURL: elsewhere)
        try Data([1]).write(to: folder.appendingPathComponent(".DS_Store"))
        try fm.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: false)
        let save = try SaveGame(at: folder)
        let copy = try SaveWriter.writeCopy(of: save, gam: save.gam)
        let copied = try fm.contentsOfDirectory(atPath: copy.path)
        #expect(copied.contains("PORTRT0.bmp"))
        #expect(try Data(contentsOf: copy.appendingPathComponent("PORTRT0.bmp")) == Data(contentsOf: elsewhere))
        #expect(!copied.contains(".DS_Store") && !copied.contains("sub"))
        #expect(try fm.attributesOfItem(atPath: copy.appendingPathComponent("PORTRT0.bmp").path)[.type] as? FileAttributeType == .typeRegular)
    }
}
