import Testing
@testable import EEditorCore

/// Parse → serialize with no edits must be byte-identical on real data.
@Suite("CRE round-trip on real data")
struct CRERoundTripTests {
    // MARK: Fixture saves (always run; a missing fixture fails)

    @Test("Every CRE in the save round-trips", arguments: Fixture.allCases)
    func fixtureRoundTrip(_ fixture: Fixture) throws {
        let embedded = try fixture.embeddedCREs()
        #expect(!embedded.isEmpty)
        for e in embedded {
            let cre = try CRE(bytes: e.bytes)
            #expect(try cre.serialize() == e.bytes, "\(e) did not round-trip")
        }
    }

    @Test func multiclassProtagonist() throws {
        let cre = try Fixture.bgeeMulticlass.partyCRE(0)
        #expect(cre.header.classID == 10) // FIGHTER_MAGE_THIEF
        #expect(cre.header.levels == [1, 1, 1])
    }

    @Test func dualClassImoen() throws {
        let imoen = try Fixture.bgeeDualClass.partyCRE(1)
        #expect(imoen.header.classID == 13)            // MAGE_THIEF
        #expect(imoen.header.flags & 0x40 != 0)        // was a thief
    }

    @Test func sorcererSpellbook() throws {
        let cre = try Fixture.bg2eeToBSorcerer.partyCRE(0)
        #expect(cre.header.classID == 19) // SORCERER
        #expect(cre.knownSpells.count == 29)
        #expect(cre.memorizedSpells.count == 164)
        #expect(cre.memorizationInfo.count == 17)
        // Every memorized spell is a known one (no sequencer is currently cast in this save).
        let known = Set(cre.knownSpells.map { $0.resource.name.uppercased() })
        #expect(cre.memorizedSpells.allSatisfy { known.contains($0.resource.name.uppercased()) })
        // Each memorization level's slice of the memorized table lies inside it.
        for info in cre.memorizationInfo {
            #expect(Int(info.firstMemorizedIndex + info.memorizedCount) <= cre.memorizedSpells.count)
        }
    }

    @Test func castSequencerAndContingencySurvive() throws {
        var cre = try Fixture.bg2eeToBSequencersCast.partyCRE(0)

        func check(_ cre: CRE) throws {
            let sequencer = try #require(cre.effects.first { $0.opcode == 256 })
            #expect(sequencer.parentResource?.name == "SPWI710")
            #expect([sequencer.resource.name, sequencer.resource2?.name, sequencer.resource3?.name]
                == ["SPWI102", "SPWI101", "SPWI113"])
            let contingency = try #require(cre.effects.first { $0.opcode == 232 })
            #expect(contingency.parentResource?.name == "SPWI617")
            #expect(contingency.resource.name == "SPWI114")
            #expect(contingency.parameter2 == 3)
        }
        try check(cre)
        #expect(cre.memorizedSpells.filter { $0.flags & 1 == 0 }.count == 25)

        // The stored spells also survive a relayout.
        let rawSequencer = cre.effects.first { $0.opcode == 256 }!.raw
        cre.items.append(CREItem(resource: ResRef("POTN08")))
        let reread = try CRE(bytes: try cre.serialize())
        try check(reread)
        #expect(reread.effects.first { $0.opcode == 256 }!.raw == rawSequencer)
    }

    @Test func pstSlotCount() throws {
        #expect(try Fixture.psteeNewGame.partyCRE(0).itemSlots.count == 57)
    }

    @Test("Adding an item to a real CRE relays out cleanly", arguments: Fixture.allCases)
    func fixtureRelayout(_ fixture: Fixture) throws {
        var cre = try fixture.partyCRE(0)
        let before = cre
        cre.items.append(CREItem(resource: ResRef("POTN08"), charges1: 1, flags: 1))
        let reread = try CRE(bytes: try cre.serialize())
        #expect(reread.header.itemsCount == before.header.itemsCount + 1)
        #expect(reread.items.dropLast() == before.items[...])
        #expect(reread.knownSpells == before.knownSpells)
        #expect(reread.memorizationInfo == before.memorizationInfo)
        #expect(reread.memorizedSpells == before.memorizedSpells)
        #expect(reread.itemSlots == before.itemSlots)
        #expect(reread.effects == before.effects)
        // Everything in the header except the section table is unchanged.
        #expect(reread.header.raw[..<0x2A0] == before.header.raw[..<0x2A0])
        #expect(reread.header.raw[0x2CC...] == before.header.raw[0x2CC...])
    }

    // MARK: Game data (every CRE V1.0 in the install)

    static func checkGameCREs(_ game: Game) throws {
        let rm = try ResourceManager(installRoot: try #require(game.installURL))
        var checked = 0
        var otherVersions: [String] = []
        var failures: [String] = []
        for name in rm.names(of: .cre) {
            guard let bytes = try rm.data(name, .cre) else { continue }
            guard bytes.starts(with: Array("CRE V1.0".utf8)) else {
                otherVersions.append("\(name) (\(String(decoding: bytes.prefix(8), as: UTF8.self)))")
                continue
            }
            do {
                if try CRE(bytes: bytes).serialize() != bytes { failures.append(name) }
            } catch {
                failures.append("\(name): \(error)")
            }
            checked += 1
        }
        #expect(checked > 1000)
        #expect(failures.isEmpty, "\(failures.count) of \(checked) failed, e.g. \(failures.prefix(5))")
        print("\(game): \(checked) CRE V1.0 round-tripped; skipped other versions: \(otherVersions)")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func gameBGEE() throws { try Self.checkGameCREs(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func gameBG2EE() throws { try Self.checkGameCREs(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func gameIWDEE() throws { try Self.checkGameCREs(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func gamePSTEE() throws { try Self.checkGameCREs(.pstee) }
}
