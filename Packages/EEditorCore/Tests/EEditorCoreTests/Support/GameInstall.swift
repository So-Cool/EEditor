import Foundation
import Testing

/// Games EEditor supports. Game data (KEY/BIF/TLK) is copyrighted and never committed, so
/// tests that need it read the install path from an environment variable and skip if unset.
enum Game: String, CaseIterable, Sendable {
    case bgee, sod, bg2ee, iwdee, pstee

    /// SoD has no separate install; it's a DLC inside the BG:EE install.
    var environmentVariable: String {
        switch self {
        case .bgee, .sod: "EEDITOR_BGEE_DIR"
        case .bg2ee: "EEDITOR_BG2EE_DIR"
        case .iwdee: "EEDITOR_IWDEE_DIR"
        case .pstee: "EEDITOR_PSTEE_DIR"
        }
    }

    /// The install root, if the variable is set and points at a folder with `chitin.key`.
    var installURL: URL? {
        guard let path = ProcessInfo.processInfo.environment[environmentVariable], !path.isEmpty else {
            return nil
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.appendingPathComponent("chitin.key").path) else {
            return nil
        }
        return url
    }

    var isInstalled: Bool { installURL != nil }

    var skipReason: Comment { "\(environmentVariable) not set to a game install" }
}
