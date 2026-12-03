import Foundation

/// One save in a game's save folders, as listed (not parsed) for the save browser.
public struct SaveEntry: Identifiable, Sendable, Equatable {
    public var id: URL { folder }
    public let folder: URL
    public let slot: Int?
    public let name: String
    /// When `BALDUR.gam` was last written.
    public let modified: Date
    /// `BALDUR.bmp`. Chapter-start saves made by the game have none.
    public let screenshotURL: URL?
    /// The party leader's `PORTRT0.bmp`, shown when there's no screenshot.
    public let portraitURL: URL?
    /// From the GAM header: "V2.0", or "V2.1" for Throne of Bhaal. Nil if unreadable.
    public let version: String?
    /// From the GAM header: "SOD", "PST" or empty. Nil if unreadable.
    public let campaign: String?

    public var isThroneOfBhaal: Bool { version == "V2.1" }
}

/// Saves from one save folder (e.g. `mpsave`), newest first.
public struct SaveGroup: Identifiable, Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case singlePlayer = "save"
        case multiplayer = "mpsave"
        case sod = "sodsave"
        case sodMultiplayer = "mpsodsave"

        public var title: String {
            switch self {
            case .singlePlayer: String(localized: "Single player", bundle: .module)
            case .multiplayer: String(localized: "Multiplayer", bundle: .module)
            case .sod: String(localized: "Siege of Dragonspear", bundle: .module)
            case .sodMultiplayer: String(localized: "Siege of Dragonspear multiplayer", bundle: .module)
            }
        }
    }

    public var id: Kind { kind }
    public let kind: Kind
    public let folder: URL
    public let entries: [SaveEntry]

    public init(kind: Kind, folder: URL, entries: [SaveEntry]) {
        self.kind = kind
        self.folder = folder
        self.entries = entries
    }
}

extension GameID {
    /// The folders holding this game's save folders: `~/Documents/<Game> - Enhanced Edition`
    /// (Beamdog, GOG and Steam copies), then the same folder in a Mac App Store copy's sandbox
    /// (`~/Library/Containers/<id>/Data/Documents/…`). Only containers whose names look like the
    /// games' are looked into: macOS asks the user before an app reads other apps' containers.
    public func documentsFolderCandidates(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let fm = FileManager.default
        var documents = [home.appendingPathComponent("Documents", isDirectory: true)]
        let containers = home.appendingPathComponent("Library/Containers", isDirectory: true)
        let names = (try? fm.contentsOfDirectory(atPath: containers.path)) ?? []
        for name in names.sorted() where Self.gameContainerWords.contains(where: name.lowercased().contains) {
            documents.append(containers.appendingPathComponent("\(name)/Data/Documents", isDirectory: true))
        }
        return documents.flatMap { folder in documentsFolderNames.map { folder.appendingPathComponent($0, isDirectory: true) } }
            .filter { fm.fileExists(atPath: $0.path) }
    }

    private static let gameContainerWords = ["beamdog", "baldur", "icewind", "torment", "planescape"]

    /// The save folders this game uses inside its documents folder.
    var saveFolderKinds: [SaveGroup.Kind] {
        self == .bgee ? [.singlePlayer, .multiplayer, .sod, .sodMultiplayer] : [.singlePlayer, .multiplayer]
    }
}

/// Lists a game's saves without parsing them: folder names, dates and the GAM header only, so
/// even a hundred saves list instantly. Read-only.
public enum SaveListing {
    public static func scan(documentsFolder: URL, game: GameID) -> [SaveGroup] {
        let fm = FileManager.default
        return game.saveFolderKinds.compactMap { kind in
            let folder = documentsFolder.appendingPathComponent(kind.rawValue, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            else { return nil }
            let entries = children.compactMap(entry).sorted { $0.modified > $1.modified }
            return SaveGroup(kind: kind, folder: folder, entries: entries)
        }
    }

    /// A save folder's entry, or nil if it isn't a save (no `BALDUR.gam`).
    static func entry(_ folder: URL) -> SaveEntry? {
        let fm = FileManager.default
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return nil }
        func file(_ name: String) -> URL? { files.first { $0.lastPathComponent.uppercased() == name } }
        guard let gam = file("BALDUR.GAM") else { return nil }

        let modified = (try? gam.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let header = gamHeader(gam)
        let (slot, name) = SaveGame.parseFolderName(folder.lastPathComponent)
        return SaveEntry(folder: folder, slot: slot, name: name, modified: modified, screenshotURL: file("BALDUR.BMP"),
                         portraitURL: file("PORTRT0.BMP"), version: header?.version, campaign: header?.campaign)
    }

    /// Version and campaign from the first 0xB4 bytes of a GAM; nil if it isn't a GAM.
    static func gamHeader(_ url: URL) -> (version: String, campaign: String)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: GAMHeader.size), data.count == GAMHeader.size else { return nil }
        let bytes = Array(data)
        guard bytes.prefix(4).elementsEqual("GAME".utf8) else { return nil }
        return (fixedText(bytes[4 ..< 8]), fixedText(bytes[0x94 ..< 0x9C]))
    }
}
