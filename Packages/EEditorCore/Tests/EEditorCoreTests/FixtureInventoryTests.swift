import CryptoKit
import Foundation
import Testing

@Suite("Fixture inventory")
struct FixtureInventoryTests {
    @Test("Every fixture exists with a GAM and SAV", arguments: Fixture.allCases)
    func fixtureExists(_ fixture: Fixture) throws {
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: fixture.directory.path), "missing fixture folder \(fixture.rawValue)")
        for name in ["BALDUR.gam", "BALDUR.SAV"] {
            #expect(fm.fileExists(atPath: fixture.directory.appendingPathComponent(name).path),
                    "\(fixture.rawValue) is missing \(name)")
        }
    }

    @Test("Fixture folders match the enum")
    func noUnlistedFixtures() throws {
        let fm = FileManager.default
        var found: Set<String> = []
        for game in try fm.contentsOfDirectory(atPath: Fixture.savesRoot.path) where !game.hasPrefix(".") {
            let gameDir = Fixture.savesRoot.appendingPathComponent(game)
            for scenario in try fm.contentsOfDirectory(atPath: gameDir.path) where !scenario.hasPrefix(".") {
                found.insert("\(game)/\(scenario)")
            }
        }
        #expect(found == Set(Fixture.allCases.map(\.rawValue)))
    }

    @Test("copyToTemp copies byte-for-byte and leaves the original untouched", arguments: Fixture.allCases)
    func copyToTemp(_ fixture: Fixture) throws {
        let before = try checksums(of: fixture.directory)
        let copy = try fixture.copyToTemp()
        defer { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }

        #expect(try checksums(of: copy) == before)
        // Writing to the copy must not affect the fixture.
        try Data([0]).write(to: copy.appendingPathComponent("BALDUR.gam"))
        #expect(try checksums(of: fixture.directory) == before)
    }

    private func checksums(of dir: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where !name.hasPrefix(".") {
            let data = try Data(contentsOf: dir.appendingPathComponent(name))
            result[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return result
    }
}
