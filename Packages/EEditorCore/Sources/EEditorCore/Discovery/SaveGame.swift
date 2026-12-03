import Foundation

public enum SaveGameError: Error, Equatable, LocalizedError {
    /// The folder holds far more than a save does.
    case notASaveFolder(String)
    /// Its files kept changing while they were read (the game saving into it).
    case changedWhileReading(String)

    public var errorDescription: String? {
        switch self {
        case let .notASaveFolder(name):
            String(localized: "“\(name)” holds more files than a save does, so EEditor didn't open it. Open the save's own folder (the one with BALDUR.gam and BALDUR.SAV).", bundle: .module)
        case let .changedWhileReading(name):
            String(localized: "“\(name)” kept changing while EEditor read it (is the game saving into it?). Try again once the game has finished saving.", bundle: .module)
        }
    }
}

/// A save folder opened for reading (`NNNNNNNNN-Name/` with `BALDUR.gam`, `BALDUR.SAV`,
/// portraits and a screenshot). Nothing here writes to disk.
public struct SaveGame: Sendable {
    public let folder: URL
    public let gam: GAM
    /// The GAM's file name as read (`BALDUR.gam`; saving writes the edited GAM under it).
    public let gamFileName: String
    /// The slot number before the dash, if the folder follows the game's naming.
    public let slot: Int?
    /// The save's name (folder name without the slot prefix).
    public let name: String
    public let savURL: URL?
    /// `BALDUR.bmp`, the screenshot shown in the game's load screen.
    public let screenshotURL: URL?
    /// `PORTRT0.bmp`… in party order.
    public let portraitURLs: [URL]
    /// Every file in the folder as it was when the save was opened, by name. Saving copies these,
    /// not what's on disk then: the game may have rewritten the slot (quick and auto saves)
    /// while EEditor had it open, and a copy must never mix the two.
    public let files: [String: [UInt8]]

    /// The game's documents folder this save sits in (`<documents>/save/<slot>-<name>`), where
    /// `Baldur.lua` and the player's own `sounds` and `portraits` live.
    public var documentsFolder: URL { folder.deletingLastPathComponent().deletingLastPathComponent() }

    /// Opens a save folder, or the folder containing a given `BALDUR.gam`.
    public init(at url: URL) throws {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let folder = isDirectory.boolValue ? url : url.deletingLastPathComponent()
        // Regular files, and links to them (copied as files); hidden files (.DS_Store) and
        // folders aren't part of a save.
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                options: [.skipsHiddenFiles])
            .filter { (try? $0.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
        func file(_ name: String) -> URL? { files.first { $0.lastPathComponent.uppercased() == name } }

        guard let gamURL = file("BALDUR.GAM") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: folder.appendingPathComponent("BALDUR.gam").path])
        }
        self.folder = folder
        // Every file is read now (see `files`), so a folder that isn't a save (a stray BALDUR.gam
        // in Downloads) is refused rather than read whole. Saves hold a dozen files, a few MB.
        let total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        guard files.count <= 200, total <= 256 << 20 else {
            throw SaveGameError.notASaveFolder(folder.lastPathComponent)
        }
        // Read again if a file changed meanwhile: the game may be writing this slot (an auto or
        // quick save), and a snapshot mixing two states must not be what a copy is made from.
        func stamps() -> [String: [FileAttributeKey: Any]] {
            Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, (try? FileManager.default.attributesOfItem(atPath: $0.path)) ?? [:]) })
        }
        func same(_ a: [String: [FileAttributeKey: Any]], _ b: [String: [FileAttributeKey: Any]]) -> Bool {
            a.keys == b.keys && a.allSatisfy { name, attributes in
                (attributes[.size] as? Int) == (b[name]?[.size] as? Int)
                    && (attributes[.modificationDate] as? Date) == (b[name]?[.modificationDate] as? Date)
            }
        }
        var contents: [String: [UInt8]] = [:]
        for attempt in 1 ... 3 {
            let before = stamps()
            contents = [:]
            for file in files { contents[file.lastPathComponent] = Array(try Data(contentsOf: file)) }
            if same(before, stamps()) { break }
            guard attempt < 3 else { throw SaveGameError.changedWhileReading(folder.lastPathComponent) }
            Thread.sleep(forTimeInterval: 0.5)
        }
        self.files = contents
        gamFileName = gamURL.lastPathComponent
        gam = try GAM(bytes: contents[gamFileName]!)
        savURL = file("BALDUR.SAV")
        screenshotURL = file("BALDUR.BMP")
        portraitURLs = files
            .filter { $0.lastPathComponent.uppercased().hasPrefix("PORTRT") && $0.pathExtension.lowercased() == "bmp" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        (slot, name) = Self.parseFolderName(folder.lastPathComponent)
    }

    /// `000000027-My Save` → (27, "My Save"); a name without a slot prefix is kept whole.
    public static func parseFolderName(_ folderName: String) -> (slot: Int?, name: String) {
        if let dash = folderName.firstIndex(of: "-"), let number = Int(folderName[..<dash]) {
            return (number, String(folderName[folderName.index(after: dash)...]))
        }
        return (nil, folderName)
    }

    /// Parses `BALDUR.SAV` as it was when the save was opened (nil if the save has none).
    public func loadSAV() throws -> SAV? {
        try savURL.map { try SAV(bytes: files[$0.lastPathComponent] ?? []) }
    }

    /// The save's talk-table override (`DEFAULT.TOH` in the SAV), e.g. the protagonist's
    /// custom biography. Empty if the save has none.
    public func loadOverrides() throws -> TOH {
        guard let entry = try loadSAV()?.entries.first(where: { $0.name.uppercased().hasSuffix(".TOH") }) else {
            return TOH()
        }
        return try TOH(bytes: try entry.data())
    }

    /// Best guess at which game wrote this save: the `~/Documents/<Game>` folder it lives in,
    /// else hints in the GAM (campaign PST or SOD, ToB's V2.1). Nil when it can't tell.
    public func guessGame() -> GameID? {
        let components = folder.standardizedFileURL.pathComponents
        for game in GameID.allCases where game.documentsFolderNames.contains(where: components.contains) {
            return game
        }
        switch gam.header.campaign.uppercased() {
        case "PST": return .pstee
        case "SOD": return .bgee
        default: break
        }
        return gam.header.version == "V2.1" ? .bg2ee : nil
    }
}
