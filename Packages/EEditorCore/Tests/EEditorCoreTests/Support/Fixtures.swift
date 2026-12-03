import Foundation
import Testing

/// The committed test saves under `Fixtures/Saves/<game>/<scenario>/`.
/// See `Fixtures/README.md` for what each one covers.
enum Fixture: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case bgeeMulticlass = "bgee/fighter-mage-thief-multiclass"
    case bgeeDualClass = "bgee/imoen-dual-class"
    case sodFullParty = "sod/full-party"
    case sodKeyRing = "sod/key-ring"
    case bg2eeSoAFamiliar = "bg2ee/soa-mage-familiar"
    case bg2eeToBSorcerer = "bg2ee/tob-sorcerer-sequencers"
    case bg2eeToBSequencersCast = "bg2ee/tob-sorcerer-sequencers-cast"
    case bg2eeToBContainers = "bg2ee/tob-containers"
    case bg2eeToBSlept = "bg2ee/tob-slept"
    case bg2eeSoAHighLevelAbilities = "bg2ee/soa-high-level-abilities"
    case bg2eeSoAVoiceNotes = "bg2ee/soa-voice-notes"
    case iwdeePremadeParty = "iwdee/premade-party"
    case psteeNewGame = "pstee/new-game"

    static let savesRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Support/
        .deletingLastPathComponent()   // EEditorCoreTests/
        .appendingPathComponent("Fixtures/Saves", isDirectory: true)

    var testDescription: String { rawValue }

    var game: Game {
        switch self {
        case .bgeeMulticlass, .bgeeDualClass: .bgee
        case .sodFullParty, .sodKeyRing: .sod
        case .bg2eeSoAFamiliar, .bg2eeToBSorcerer, .bg2eeToBSequencersCast, .bg2eeToBContainers, .bg2eeToBSlept,
             .bg2eeSoAHighLevelAbilities, .bg2eeSoAVoiceNotes: .bg2ee
        case .iwdeePremadeParty: .iwdee
        case .psteeNewGame: .pstee
        }
    }

    /// The committed folder. Never write here.
    var directory: URL { Self.savesRoot.appendingPathComponent(rawValue, isDirectory: true) }

    /// Reads a file from the committed fixture (read-only access).
    func read(_ fileName: String) throws -> [UInt8] {
        Array(try Data(contentsOf: directory.appendingPathComponent(fileName)))
    }

    /// Copies the whole save folder into a fresh temporary directory and returns the copy.
    /// Tests that write must only touch the copy.
    func copyToTemp() throws -> URL {
        let parent = FileManager.default.temporaryDirectory
            .appendingPathComponent("EEditorCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let copy = parent.appendingPathComponent(directory.lastPathComponent, isDirectory: true)
        try FileManager.default.copyItem(at: directory, to: copy)
        return copy
    }
}
