import Foundation
import Testing
@testable import EEditorCore

/// A malformed file is a typed error, never a crash.
/// Every save file of every fixture goes through its reader cut short at many points and with random bytes changed
/// (a fixed seed, so a failure reproduces).
/// A trap would stop the test run.
@Suite("Malformed input")
struct MalformedInputTests {
    /// The readers, each fed the bytes and allowed to throw.
    static func readAll(_ bytes: [UInt8], as kind: String) {
        switch kind {
        case "GAM":
            if let gam = try? GAM(bytes: bytes) { _ = try? gam.serialize() }
        case "SAV":
            if let sav = try? SAV(bytes: bytes) {
                for entry in sav.entries { _ = try? entry.data() }
                _ = sav.serialize()
            }
        case "CRE":
            if let cre = try? CRE(bytes: bytes) { _ = try? cre.serialize() }
        case "STO":
            if let sto = try? STO(bytes: bytes) { _ = sto.serialize() }
        case "TOH":
            if let toh = try? TOH(bytes: bytes) { _ = toh.serialize() }
        default:
            Issue.record("no reader for \(kind)")
        }
    }

    /// Every file a fixture's save holds, by reader: the GAM, the SAV, its members, and the
    /// party's creatures.
    static func files(_ fixture: Fixture) throws -> [(kind: String, name: String, bytes: [UInt8])] {
        let gamBytes = try fixture.read("BALDUR.gam")
        let savBytes = try fixture.read("BALDUR.SAV")
        var files: [(String, String, [UInt8])] = [("GAM", "BALDUR.gam", gamBytes), ("SAV", "BALDUR.SAV", savBytes)]
        for entry in try SAV(bytes: savBytes).entries {
            let name = entry.name.uppercased()
            if name.hasSuffix(".STO") { files.append(("STO", entry.name, try entry.data())) }
            if name.hasSuffix(".TOH") { files.append(("TOH", entry.name, try entry.data())) }
        }
        for (i, character) in try GAM(bytes: gamBytes).party.enumerated() {
            if let cre = character.creature.cre { files.append(("CRE", "party \(i)", try cre.serialize())) }
        }
        return files
    }

    @Test("Cut short anywhere: an error, not a crash", arguments: Fixture.allCases)
    func truncated(_ fixture: Fixture) throws {
        for file in try Self.files(fixture) {
            let count = file.bytes.count
            // Every cut in the first 0x200 bytes (headers and tables), then 64 spread over the rest.
            let cuts = Set(Array(0 ..< min(count, 0x200)) + (0 ..< 64).map { count * $0 / 64 })
            for cut in cuts.sorted() { Self.readAll(Array(file.bytes.prefix(cut)), as: file.kind) }
        }
    }

    @Test("Random bytes changed: an error, not a crash", arguments: Fixture.allCases)
    func corrupted(_ fixture: Fixture) throws {
        var random = SeededRandom(seed: UInt64(truncatingIfNeeded: fixture.rawValue.hashValueStable))
        for file in try Self.files(fixture) where !file.bytes.isEmpty {
            for _ in 0 ..< 150 {
                var bytes = file.bytes
                // A few bytes at once, half of them in the first 0x400 (where counts and offsets are).
                for _ in 0 ..< 1 + Int(random.next() % 4) {
                    let range = random.next() % 2 == 0 ? min(bytes.count, 0x400) : bytes.count
                    let at = Int(random.next() % UInt64(range))
                    bytes[at] = UInt8(truncatingIfNeeded: random.next())
                }
                Self.readAll(bytes, as: file.kind)
            }
        }
    }
}

/// A small deterministic generator (SplitMix64).
struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private extension String {
    /// FNV-1a: stable across runs, unlike `hashValue`.
    var hashValueStable: UInt64 {
        utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }
}
