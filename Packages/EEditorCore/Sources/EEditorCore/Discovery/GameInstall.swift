import Foundation

/// The four Enhanced Editions. Siege of Dragonspear is a BG:EE campaign, not a separate game.
public enum GameID: String, CaseIterable, Codable, Sendable, Identifiable {
    case bgee, bg2ee, iwdee, pstee

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bgee: "Baldur's Gate: Enhanced Edition"
        case .bg2ee: "Baldur's Gate II: Enhanced Edition"
        case .iwdee: "Icewind Dale: Enhanced Edition"
        case .pstee: "Planescape: Torment: Enhanced Edition"
        }
    }

    public var shortName: String {
        switch self {
        case .bgee: "BG:EE"
        case .bg2ee: "BG2:EE"
        case .iwdee: "IWD:EE"
        case .pstee: "PST:EE"
        }
    }

    /// The `engine_mode` value in the install's `engine.lua`.
    var engineMode: Int {
        switch self {
        case .bgee: 0
        case .bg2ee: 1
        case .iwdee: 2
        case .pstee: 3
        }
    }

    /// Folder names under `~/Documents` that hold this game's saves.
    var documentsFolderNames: [String] {
        switch self {
        case .bgee: ["Baldur's Gate - Enhanced Edition"]
        case .bg2ee: ["Baldur's Gate II - Enhanced Edition"]
        case .iwdee: ["Icewind Dale - Enhanced Edition"]
        case .pstee: ["Planescape Torment - Enhanced Edition"]
        }
    }
}

/// A game install folder (the one holding `chitin.key`).
public struct GameInstall: Equatable, Hashable, Sendable {
    public let game: GameID
    public let root: URL

    public init(game: GameID, root: URL) {
        self.game = game
        self.root = root
    }

    /// The game's own application bundle inside the install (e.g. `IcewindDale.app`), whose icon
    /// the app shows at runtime; EEditor never ships game artwork. Nil if there's none.
    public var appBundleURL: URL? {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return contents.filter { $0.pathExtension.lowercased() == "app" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    /// Where the copy came from, as far as its files tell.
    public enum Vendor: String, Sendable {
        case steam, gog

        public var displayName: String {
            switch self {
            case .steam: "Steam"
            case .gog: "GOG"
            }
        }
    }

    /// Steam's copies have `steam_appid.txt`, GOG's `goggame-<id>.info` (in the root or in
    /// `Contents/Resources`); nil for any other (Beamdog's, the App Store's).
    public var vendor: Vendor? {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("steam_appid.txt").path) { return .steam }
        for folder in [root, root.appendingPathComponent("Contents/Resources", isDirectory: true)] {
            let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            if names.contains(where: { $0.lowercased().hasPrefix("goggame-") && $0.lowercased().hasSuffix(".info") }) { return .gog }
        }
        return nil
    }

    /// The text languages installed (`lang/<code>/dialog.tlk`), e.g. `de_DE`, sorted.
    public var languages: [String] {
        let lang = root.appendingPathComponent("lang", isDirectory: true)
        let codes = (try? FileManager.default.contentsOfDirectory(atPath: lang.path)) ?? []
        return codes.filter { code in
            let files = (try? FileManager.default.contentsOfDirectory(atPath: lang.appendingPathComponent(code).path)) ?? []
            return files.contains { $0.lowercased() == "dialog.tlk" }
        }.sorted()
    }

    /// Identifies an install from `engine_mode` in its `engine.lua`; nil if `root` isn't one.
    public static func identify(root: URL) -> GameID? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.appendingPathComponent("chitin.key").path),
              let lua = try? String(contentsOf: root.appendingPathComponent("engine.lua"), encoding: .utf8)
        else { return nil }
        for line in lua.split(whereSeparator: \.isNewline) {
            let code = line.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let parts = code.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == "engine_mode", let mode = Int(parts[1]) {
                return GameID.allCases.first { $0.engineMode == mode }
            }
        }
        return nil
    }

    /// Where installs usually live on macOS: Applications folders and Steam's library.
    public static var defaultSearchRoots: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true),
            home.appendingPathComponent("Library/Application Support/Steam/steamapps/common", isDirectory: true),
        ]
    }

    /// Installs found in `roots` and up to two folder levels below them (so
    /// `/Applications/Games/<install>` is found too), sorted by game then path.
    public static func candidates(in roots: [URL] = defaultSearchRoots) -> [GameInstall] {
        var found: Set<GameInstall> = []
        func visit(_ url: URL, depth: Int) {
            if let game = identify(root: url) {
                found.insert(GameInstall(game: game, root: url))
                return
            }
            guard depth > 0 else { return }
            let children = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: [.skipsHiddenFiles])) ?? []
            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                guard values?.isDirectory == true, values?.isPackage != true else { continue } // skip .app bundles
                visit(child, depth: depth - 1)
            }
        }
        for root in roots { visit(root, depth: 2) }
        return found.sorted { ($0.game.engineMode, $0.root.path) < ($1.game.engineMode, $1.root.path) }
    }
}
