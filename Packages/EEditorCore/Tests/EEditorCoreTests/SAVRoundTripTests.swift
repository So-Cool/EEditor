import Testing
@testable import EEditorCore

/// Proceed cautiously with real saves;
/// proof that our compressor writes what the engine writes.
@Suite("SAV round-trip on real data")
struct SAVRoundTripTests {
    @Test("The archive round-trips byte-for-byte", arguments: Fixture.allCases)
    func fixtureRoundTrip(_ fixture: Fixture) throws {
        let bytes = try fixture.read("BALDUR.SAV")
        let sav = try SAV(bytes: bytes)
        #expect(sav.serialize() == bytes)
        #expect(sav.trailing.isEmpty)
    }

    @Test("Every entry decompresses, and recompressing reproduces the engine's bytes", arguments: Fixture.allCases)
    func recompressionMatchesEngine(_ fixture: Fixture) throws {
        let sav = try SAV(bytes: fixture.read("BALDUR.SAV"))
        for entry in sav.entries {
            let data = try entry.data()
            #expect(data.count == entry.uncompressedSize)
            #expect(try Zlib.deflate(data) == entry.compressed, "\(fixture): \(entry.name)")
        }
    }

    @Test("Every save has an area, a worldmap and a talk-table override", arguments: Fixture.allCases)
    func expectedMembers(_ fixture: Fixture) throws {
        let sav = try SAV(bytes: fixture.read("BALDUR.SAV"))
        let extensions = Set(sav.entries.map { $0.name.split(separator: ".").last.map { $0.uppercased() } ?? "" })
        #expect(extensions.isSuperset(of: ["ARE", "WMP", "TOH"]))
        for area in sav.entries where area.name.uppercased().hasSuffix(".ARE") {
            #expect(try area.data().starts(with: Array("AREAV1.0".utf8)), "\(area.name)")
        }
    }

    @Test func gameSpecificMembers() throws {
        let pst = try SAV(bytes: Fixture.psteeNewGame.read("BALDUR.SAV"))
        #expect(pst.entries.contains { $0.name.uppercased().hasSuffix(".LUA") })
        let sod = try SAV(bytes: Fixture.sodFullParty.read("BALDUR.SAV"))
        let store = try #require(sod.entries.first { $0.name.uppercased().hasSuffix(".STO") })
        #expect(try store.data().starts(with: Array("STOR".utf8)))
    }
}
