import Testing
@testable import EEditorCore

@Suite("GAM V2.0")
struct GAMTests {
    /// Builds a GAM in IESDP section order. Empty sections point where they would be (as the
    /// engine writes them); party inventory is offset 0 and header 0x48 is 0xFFFFFFFF.
    struct Builder {
        var version = "V2.0"
        var party: [[UInt8]] = [CRETests.Builder().build()]
        var nonParty: [[UInt8]] = [CRETests.Builder(effectVersion: .v1, order: CRETests.bifOrder).build()]
        var globals = 3
        var journal = 2
        var familiarInfo = true
        var familiarResources = 2 // spread over the counts
        var stored = 1
        var pocket = 1
        var gaps: [GAM.Region: [UInt8]] = [:]
        var trailing: [UInt8] = []
        var familiarExtraHeader: UInt32 = 0xFFFF_FFFF
        var partyInventoryCount: UInt32 = 0

        func build() -> [UInt8] {
            var body: [UInt8] = []
            var offsets: [GAM.Region: Int] = [:]
            func place(_ region: GAM.Region, _ bytes: [UInt8]) {
                body += gaps[region] ?? []
                offsets[region] = GAMHeader.size + body.count
                body += bytes
            }
            func npc(name: String) -> [UInt8] {
                var raw = [UInt8](repeating: 0, count: GAMNPC.size)
                raw.replaceSubrange(0xC0 ..< 0xC0 + name.utf8.count, with: Array(name.utf8))
                return raw
            }
            // Tables first (CRE offsets patched afterwards).
            place(.partyTable, party.indices.flatMap { npc(name: "Party\($0)") })
            for (i, cre) in party.enumerated() { place(.partyCRE(i), cre) }
            place(.nonPartyTable, nonParty.indices.flatMap { npc(name: "NPC\($0)") })
            for (i, cre) in nonParty.enumerated() { place(.nonPartyCRE(i), cre) }
            if partyInventoryCount > 0 {
                place(.partyInventory, [UInt8](repeating: 0, count: Int(partyInventoryCount) * GAM.partyInventoryEntrySize))
            }
            place(.globals, (0 ..< globals).flatMap { i -> [UInt8] in
                var raw = [UInt8](repeating: 0, count: GameVariable.size)
                let name = Array("VAR_\(i)".utf8)
                raw.replaceSubrange(0 ..< name.count, with: name)
                raw.setU32(UInt32(i * 10), at: 0x28)
                return raw
            })
            place(.journal, (0 ..< journal).flatMap { i -> [UInt8] in
                var w = ByteWriter()
                JournalEntry(text: StrRef(1000 + i), time: 60, chapter: 1, readBy: 0, section: 1, location: 0xFF).write(to: &w)
                return w.bytes
            })
            var familiar = [UInt8](repeating: 0, count: FamiliarInfo.size)
            if familiarInfo {
                familiar.setResRef(ResRef("FAMPSD"), at: 0)
                for i in 0 ..< familiarResources { familiar.setU32(1, at: 0x4C + 4 * i) }
                place(.familiarInfo, familiar)
            }
            place(.storedLocations, (0 ..< stored).flatMap { _ in locationBytes("AR0602", 100, 200) })
            place(.pocketPlane, (0 ..< pocket).flatMap { _ in locationBytes("AR4000", 300, 400) })
            if familiarInfo {
                place(.familiarExtra, (0 ..< familiarResources).flatMap { ResRef("FAM\($0)").raw })
            }

            // Patch NPC CRE pointers and the familiar resource pointer.
            for (table, cres, region) in [(GAM.Region.partyTable, party, { GAM.Region.partyCRE($0) }),
                                          (.nonPartyTable, nonParty, { .nonPartyCRE($0) })] as [(GAM.Region, [[UInt8]], (Int) -> GAM.Region)] {
                for (i, cre) in cres.enumerated() {
                    let at = offsets[table]! - GAMHeader.size + i * GAMNPC.size
                    body.setU32(UInt32(offsets[region(i)]!), at: at + 4)
                    body.setU32(UInt32(cre.count), at: at + 8)
                }
            }
            if familiarInfo {
                body.setU32(UInt32(offsets[.familiarExtra]!), at: offsets[.familiarInfo]! - GAMHeader.size + 0x48)
            }

            var header = [UInt8](repeating: 0, count: GAMHeader.size)
            header.replaceSubrange(0 ..< 8, with: Array("GAME\(version)".utf8))
            header.setU32(5000, at: 0x18) // gold
            header.setU32(120, at: 0x54)  // reputation 12
            header.replaceSubrange(0x94 ..< 0x97, with: Array("SOD".utf8))
            header.setU32(UInt32(offsets[.partyTable]!), at: 0x20); header.setU32(UInt32(party.count), at: 0x24)
            header.setU32(partyInventoryCount == 0 ? 0 : UInt32(offsets[.partyInventory]!), at: 0x28)
            header.setU32(partyInventoryCount, at: 0x2C)
            header.setU32(UInt32(offsets[.nonPartyTable]!), at: 0x30); header.setU32(UInt32(nonParty.count), at: 0x34)
            header.setU32(UInt32(offsets[.globals]!), at: 0x38); header.setU32(UInt32(globals), at: 0x3C)
            header.setU32(familiarExtraHeader, at: 0x48)
            header.setU32(UInt32(journal), at: 0x4C); header.setU32(UInt32(offsets[.journal]!), at: 0x50)
            header.setU32(familiarInfo ? UInt32(offsets[.familiarInfo]!) : 0, at: 0x68)
            header.setU32(UInt32(offsets[.storedLocations]!), at: 0x6C); header.setU32(UInt32(stored), at: 0x70)
            header.setU32(UInt32(offsets[.pocketPlane]!), at: 0x78); header.setU32(UInt32(pocket), at: 0x7C)
            return header + body + trailing
        }

        private func locationBytes(_ area: String, _ x: UInt16, _ y: UInt16) -> [UInt8] {
            var w = ByteWriter()
            StoredLocation(area: ResRef(area), x: x, y: y).write(to: &w)
            return w.bytes
        }
    }

    // MARK: Round-trip

    @Test("Round-trips byte-for-byte", arguments: [
        ("every section non-empty", Builder()),
        ("empty tail, as in real saves", Builder(familiarResources: 0, stored: 0, pocket: 0)),
        ("gaps and trailing", Builder(gaps: [.globals: [1, 2], .familiarInfo: [3], .pocketPlane: [4, 4]], trailing: [9, 9, 9])),
        ("no familiar info", Builder(familiarInfo: false, familiarResources: 0)),
        ("empty party and journal", Builder(party: [], journal: 0)),
        ("ToB V2.1", Builder(version: "V2.1")),
        ("party inventory, as in starting saves", Builder(party: [], partyInventoryCount: 100)),
    ])
    func roundTrip(_ name: String, _ builder: Builder) throws {
        let bytes = builder.build()
        #expect(try GAM(bytes: bytes).serialize() == bytes, "\(name)")
    }

    @Test func decodesSections() throws {
        let gam = try GAM(bytes: Builder().build())
        #expect(gam.header.gold == 5000)
        #expect(gam.header.partyReputation == 120)
        #expect(gam.header.campaign == "SOD")
        #expect(gam.party.map(\.npc.name) == ["Party0"])
        #expect(gam.party[0].creature.cre?.header.classID == 10)
        #expect(gam.nonParty[0].creature.cre?.effectVersion == .v1)
        #expect(gam.globals.map(\.name) == ["VAR_0", "VAR_1", "VAR_2"])
        #expect(gam.globals[2].intValue == 20)
        #expect(gam.journal.map(\.text) == [1000, 1001])
        #expect(gam.familiarInfo?.familiar(0).name == "FAMPSD")
        #expect(gam.familiarExtra.map(\.name) == ["FAM0", "FAM1"])
        #expect(gam.storedLocations.first?.area.name == "AR0602")
        #expect(gam.pocketPlane.first?.x == 300)
    }

    // MARK: The legacy editor's bug: growing a CRE must move every tail offset

    @Test func growingAPartyCREMovesEveryOffset() throws {
        let original = try GAM(bytes: Builder().build())
        var gam = original
        guard case var .parsed(cre) = gam.party[0].creature else { Issue.record("party CRE not parsed"); return }
        cre.items.append(CREItem(resource: ResRef("POTN08")))
        gam.party[0].creature = .parsed(cre)

        let written = try gam.serialize()
        let grown = try GAM(bytes: written)
        let delta = UInt32(CREItem.size)
        let (a, b) = (original.header, grown.header)
        #expect(b.nonPartyOffset == a.nonPartyOffset + delta)
        #expect(b.globalsOffset == a.globalsOffset + delta)
        #expect(b.journalOffset == a.journalOffset + delta)
        #expect(b.familiarInfoOffset == a.familiarInfoOffset + delta)
        #expect(b.storedLocationsOffset == a.storedLocationsOffset + delta)
        #expect(b.pocketPlaneOffset == a.pocketPlaneOffset + delta)
        #expect(grown.familiarInfo!.resourcesOffset == original.familiarInfo!.resourcesOffset + delta)
        #expect(b.familiarExtraOffset == 0xFFFF_FFFF)
        #expect(b.partyInventoryOffset == 0)
        #expect(grown.nonParty[0].npc.creOffset == original.nonParty[0].npc.creOffset + delta)
        #expect(grown.party[0].npc.creSize == original.party[0].npc.creSize + delta)

        // Everything else reads back the same.
        #expect(grown.party[0].creature.cre?.items == cre.items)
        #expect(grown.nonParty == original.nonParty.map { c in
            var c = c; c.npc.setCRE(offset: c.npc.creOffset + delta, size: c.npc.creSize); return c
        })
        #expect(grown.globals == original.globals)
        #expect(grown.journal == original.journal)
        #expect(grown.storedLocations == original.storedLocations)
        #expect(grown.pocketPlane == original.pocketPlane)
        #expect(grown.familiarExtra == original.familiarExtra)
        #expect(written.count == Builder().build().count + Int(delta))
        // Writing the re-read save again is stable.
        #expect(try grown.serialize() == written)
    }

    @Test func emptySectionOffsetsFollowTheirBoundary() throws {
        // As in real saves: stored, pocket and familiar resources are empty and point at the end.
        let builder = Builder(familiarResources: 0, stored: 0, pocket: 0)
        var gam = try GAM(bytes: builder.build())
        gam.globals.removeLast() // shrink by one variable
        let written = try gam.serialize()
        let shrunk = try GAM(bytes: written)
        let end = UInt32(written.count)
        #expect(shrunk.header.storedLocationsOffset == end)
        #expect(shrunk.header.pocketPlaneOffset == end)
        #expect(shrunk.familiarInfo?.resourcesOffset == end)
        #expect(shrunk.header.familiarInfoOffset + UInt32(FamiliarInfo.size) == end)
        #expect(shrunk.header.familiarExtraOffset == 0xFFFF_FFFF)
    }

    @Test("A section emptied after a gap points where it now would be, not past the end")
    func emptiedSectionAfterAGap() throws {
        var gam = try GAM(bytes: Builder(stored: 0, pocket: 0, gaps: [.journal: [7, 7, 7]]).build())
        gam.journal = []
        gam.globals.removeLast()
        let written = try gam.serialize()
        let reread = try GAM(bytes: written)
        #expect(reread.journal.isEmpty)
        #expect(Int(reread.header.journalOffset) <= written.count)
        #expect(reread.header.journalOffset == reread.header.storedLocationsOffset
            || reread.header.journalOffset == reread.header.familiarInfoOffset)
    }

    @Test func newSectionGoesToItsIESDPPosition() throws {
        var gam = try GAM(bytes: Builder(familiarResources: 0, stored: 0, pocket: 0).build())
        gam.storedLocations = [StoredLocation(area: ResRef("AR0100"), x: 1, y: 2)]
        let reread = try GAM(bytes: try gam.serialize())
        #expect(reread.storedLocations == gam.storedLocations)
        #expect(reread.header.storedLocationsOffset == reread.header.familiarInfoOffset + UInt32(FamiliarInfo.size))
        #expect(reread.header.pocketPlaneOffset == reread.header.storedLocationsOffset + UInt32(StoredLocation.size))
    }

    @Test func relayoutKeepsGapBytes() throws {
        let builder = Builder(gaps: [.journal: [7, 7, 7], .pocketPlane: [8]], trailing: [9])
        var gam = try GAM(bytes: builder.build())
        gam.journal = []
        gam.globals.append(gam.globals[0])
        let reread = try GAM(bytes: try gam.serialize())
        let kept = reread.layout.gaps.values.flatMap { $0 } + reread.layout.trailing
        #expect(kept.sorted() == [7, 7, 7, 8, 9])
        #expect(reread.globals.count == 4)
    }

    // MARK: Damaged or unusual input

    @Test func unparseableCREIsKeptRaw() throws {
        var bad = CRETests.Builder().build()
        bad.replaceSubrange(4 ..< 8, with: Array("V9.9".utf8))
        let bytes = Builder(nonParty: [bad]).build()
        let gam = try GAM(bytes: bytes)
        guard case let .unparsed(raw, reason) = gam.nonParty[0].creature else {
            Issue.record("expected an unparsed creature"); return
        }
        #expect(raw == bad)
        #expect(reason.contains("unsupportedVersion"))
        #expect(gam.party[0].creature.cre != nil)
        #expect(try gam.serialize() == bytes)
    }

    @Test func rejectsMalformedSaves() throws {
        let good = Builder().build()
        #expect(throws: FormatError.unsupportedVersion(format: GAM.format, found: "V1.1")) {
            try GAM(bytes: Builder(version: "V1.1").build())
        }
        #expect(throws: FormatError.self) { try GAM(bytes: Array(good.prefix(0x80))) }

        var bad = good
        bad.setU32(0x7FFF_FFFF, at: 0x3C) // globals count
        #expect(throws: FormatError.self) { try GAM(bytes: bad) }

        bad = good // a CRE size running past the end
        bad.setU32(UInt32(good.count), at: Int(GAMHeader.size) + 8)
        #expect(throws: FormatError.self) { try GAM(bytes: bad) }

        bad = good // non-party table inside the party CRE
        bad.setU32(UInt32(GAMHeader.size + GAMNPC.size + 4), at: 0x30)
        #expect(throws: FormatError.self) { try GAM(bytes: bad) }
    }

    @Test func refusesInconsistentFamiliarModel() throws {
        var gam = try GAM(bytes: Builder().build())
        gam.familiarExtra.append(ResRef("EXTRA"))
        #expect(throws: FormatError.self) { try gam.serialize() }
    }
    @Test("Familiar counts summing past UInt32.max are an error, not a crash")
    func hugeFamiliarCounts() throws {
        var bytes = try Fixture.bg2eeSoAFamiliar.read("BALDUR.gam")
        let info = Int(bytes.u32(at: 0x68))
        #expect(info != 0)
        for i in 0 ..< 81 { bytes.replaceSubrange(info + 0x4C + 4 * i ..< info + 0x50 + 4 * i, with: [0xFF, 0xFF, 0xFF, 0xFF]) }
        #expect(throws: FormatError.self) { try GAM(bytes: bytes) }
    }
}
