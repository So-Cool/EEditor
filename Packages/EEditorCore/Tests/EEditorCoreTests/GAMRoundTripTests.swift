import Testing
@testable import EEditorCore

/// Proceed cautiously with real saves;
/// the relayout that broke the legacy editor.
@Suite("GAM round-trip on real data")
struct GAMRoundTripTests {
    @Test("The save round-trips byte-for-byte", arguments: Fixture.allCases)
    func fixtureRoundTrip(_ fixture: Fixture) throws {
        let bytes = try fixture.read("BALDUR.gam")
        let gam = try GAM(bytes: bytes)
        #expect(try gam.serialize() == bytes)
        // Every embedded creature parsed (none fell back to raw).
        for c in gam.party + gam.nonParty {
            #expect(c.creature.cre != nil, "\(fixture): \(c.npc.name) did not parse")
        }
    }

    @Test func spotChecks() throws {
        let sod = try GAM(bytes: Fixture.sodFullParty.read("BALDUR.gam"))
        #expect(sod.header.campaign == "SOD")
        #expect(sod.party.count == 6)
        #expect(sod.party[0].npc.name == "Unedited Edward")

        let pst = try GAM(bytes: Fixture.psteeNewGame.read("BALDUR.gam"))
        #expect(pst.header.campaign == "PST")
        #expect(pst.party.count == 2)
        #expect(pst.journal.isEmpty)

        let tob = try GAM(bytes: Fixture.bg2eeToBSorcerer.read("BALDUR.gam"))
        #expect(tob.header.version == "V2.1")
        #expect(tob.header.loadingProgress == 5)

        let familiar = try GAM(bytes: Fixture.bg2eeSoAFamiliar.read("BALDUR.gam"))
        #expect(familiar.header.version == "V2.0")
        #expect(familiar.familiarInfo?.familiar(0).name == "FAMPSD")
        #expect(familiar.header.familiarExtraOffset == 0xFFFF_FFFF)

        let iwd = try GAM(bytes: Fixture.iwdeePremadeParty.read("BALDUR.gam"))
        #expect(iwd.party.count == 6)
        #expect(iwd.nonParty.isEmpty)
    }

    /// The embedded CREs the GAM parser sees match the independent reader in Support/.
    @Test("Embedded CREs match the independent reader", arguments: Fixture.allCases)
    func embeddedCREsMatch(_ fixture: Fixture) throws {
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        let independent = try fixture.embeddedCREs()
        let fromGAM = try (gam.party + gam.nonParty).map { try $0.creature.encoded() }
        #expect(fromGAM == independent.map(\.bytes))
    }

    @Test("Growing a party CRE keeps the save consistent", arguments: Fixture.allCases)
    func relayout(_ fixture: Fixture) throws {
        let originalBytes = try fixture.read("BALDUR.gam")
        let original = try GAM(bytes: originalBytes)
        var gam = original
        guard case var .parsed(cre) = gam.party[0].creature else { Issue.record("not parsed"); return }
        cre.items.append(CREItem(resource: ResRef("POTN08"), charges1: 1, flags: 1))
        gam.party[0].creature = .parsed(cre)

        let written = try gam.serialize()
        let grown = try GAM(bytes: written)
        let delta = UInt32(CREItem.size)
        #expect(written.count == originalBytes.count + Int(delta))

        // Every other creature is byte-identical.
        let before = try (original.party.dropFirst() + original.nonParty).map { try $0.creature.encoded() }
        let after = try (grown.party.dropFirst() + grown.nonParty).map { try $0.creature.encoded() }
        #expect(after == before)
        #expect(grown.party[0].creature.cre?.items == cre.items)
        #expect(grown.globals == original.globals)
        #expect(grown.journal == original.journal)

        // Tail offsets moved together; the sentinel didn't.
        let (a, b) = (original.header, grown.header)
        #expect(b.globalsOffset == a.globalsOffset + delta)
        #expect(b.journalOffset == a.journalOffset + delta)
        #expect(b.familiarInfoOffset == a.familiarInfoOffset + delta)
        #expect(b.storedLocationsOffset == a.storedLocationsOffset + delta)
        #expect(b.pocketPlaneOffset == a.pocketPlaneOffset + delta)
        #expect(grown.familiarInfo?.resourcesOffset == original.familiarInfo.map { $0.resourcesOffset + delta })
        #expect(b.familiarExtraOffset == 0xFFFF_FFFF)
        // In these saves the empty tail sections point just past familiar info.
        let tail = b.familiarInfoOffset + UInt32(FamiliarInfo.size)
        #expect(b.storedLocationsOffset == tail)
        #expect(b.pocketPlaneOffset == tail)
        // Re-writing the grown save is stable.
        #expect(try grown.serialize() == written)
    }

    // MARK: Game data: starting saves inside the BIFs

    static func checkStartingGAMs(_ game: Game) throws {
        let rm = try ResourceManager(installRoot: try #require(game.installURL))
        var v20 = 0
        for name in rm.names(of: .gam) {
            let bytes = try #require(try rm.data(name, .gam))
            if bytes.starts(with: Array("GAMEV1.1".utf8)) {
                #expect(throws: FormatError.unsupportedVersion(format: GAM.format, found: "V1.1")) { try GAM(bytes: bytes) }
                continue
            }
            #expect(try GAM(bytes: bytes).serialize() == bytes, "\(name).GAM did not round-trip")
            v20 += 1
        }
        print("\(game): \(v20) starting GAM V2.x round-tripped")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func gameBGEE() throws { try Self.checkStartingGAMs(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func gameBG2EE() throws { try Self.checkStartingGAMs(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func gameIWDEE() throws { try Self.checkStartingGAMs(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func gamePSTEE() throws { try Self.checkStartingGAMs(.pstee) }
}
