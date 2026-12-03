import EEditorCore
import Foundation
import Observation

/// Game install locations, save folders and the language of the game's text: auto-detected,
/// overridable in Settings, kept in UserDefaults.
@MainActor @Observable
final class AppSettings {
    private(set) var installPaths: [GameID: URL] = [:]
    /// Where each game keeps its save folders (`save/`, `mpsave/`, …), usually
    /// `~/Documents/<Game> - Enhanced Edition`.
    private(set) var documentsFolders: [GameID: URL] = [:]
    /// The language chosen for each game's text; none means the language the game is played in.
    private(set) var textLanguages: [GameID: String] = [:]
    /// Every install found in the usual places, and every save folder, for Settings' menus.
    private(set) var foundInstalls: [GameID: [GameInstall]] = [:]
    private(set) var foundDocumentsFolders: [GameID: [URL]] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for game in GameID.allCases {
            if let path = defaults.string(forKey: Self.key(game)) {
                installPaths[game] = URL(fileURLWithPath: path, isDirectory: true)
            }
            if let path = defaults.string(forKey: Self.documentsKey(game)) {
                documentsFolders[game] = URL(fileURLWithPath: path, isDirectory: true)
            }
            textLanguages[game] = defaults.string(forKey: Self.languageKey(game))
        }
        rescan()
    }

    /// Looks for installs and save folders again; fills in any game not set yet with the first.
    func rescan() {
        apply(installs: GameInstall.candidates(), documents: Self.documentsFolders())
    }

    /// The same off the main thread (it walks /Applications and Steam's library): for Settings.
    func rescanInBackground() async {
        let (installs, documents) = await Task.detached { (GameInstall.candidates(), Self.documentsFolders()) }.value
        apply(installs: installs, documents: documents)
    }

    nonisolated private static func documentsFolders() -> [GameID: [URL]] {
        Dictionary(uniqueKeysWithValues: GameID.allCases.map { ($0, $0.documentsFolderCandidates()) })
    }

    private func apply(installs: [GameInstall], documents: [GameID: [URL]]) {
        identified = [:]
        for game in GameID.allCases {
            foundInstalls[game] = installs.filter { $0.game == game }
            foundDocumentsFolders[game] = documents[game] ?? []
            if installPaths[game] == nil { installPaths[game] = foundInstalls[game]?.first?.root }
            if documentsFolders[game] == nil { documentsFolders[game] = foundDocumentsFolders[game]?.first }
        }
    }

    /// The configured install, if its folder is still a valid install of that game (checked once
    /// per folder until the next `rescan`: menus ask on every redraw).
    func install(for game: GameID) -> GameInstall? {
        guard let root = installPaths[game], identify(root) == game else { return nil }
        return GameInstall(game: game, root: root)
    }

    @ObservationIgnored private var identified: [String: GameID?] = [:]

    private func identify(_ root: URL) -> GameID? {
        if let cached = identified[root.path] { return cached }
        let game = GameInstall.identify(root: root)
        // Only a positive answer is kept: a folder unreadable for a moment (a drive not mounted
        // yet, Steam updating) is asked again next time.
        if game != nil { identified[root.path] = game }
        return game
    }

    /// Sets an install folder; returns false (and changes nothing) if it isn't that game.
    @discardableResult
    func setInstallPath(_ url: URL, for game: GameID) -> Bool {
        identified[url.path] = nil
        guard identify(url) == game else { return false }
        installPaths[game] = url
        defaults.set(url.path, forKey: Self.key(game))
        return true
    }

    /// The game's documents folder, if it still exists.
    func documentsFolder(for game: GameID) -> URL? {
        guard let folder = documentsFolders[game], FileManager.default.fileExists(atPath: folder.path) else { return nil }
        return folder
    }

    func setDocumentsFolder(_ url: URL, for game: GameID) {
        documentsFolders[game] = url
        defaults.set(url.path, forKey: Self.documentsKey(game))
    }

    /// The language the game is played in (`Baldur.lua` in its documents folder), if set.
    func playedLanguage(for game: GameID, saveDocuments: URL? = nil) -> String? {
        [saveDocuments, documentsFolder(for: game)].compactMap { $0 }.lazy
            .compactMap { GameLanguage.played(documentsFolder: $0) }.first
    }

    /// The language to read an install's text in: the one chosen in Settings, else the one the
    /// game is played in (from the open save's documents folder first), else English.
    func textLanguage(for install: GameInstall, saveDocuments: URL? = nil) -> String {
        GameLanguage.text(preferred: textLanguages[install.game],
                          played: playedLanguage(for: install.game, saveDocuments: saveDocuments),
                          installed: install.languages)
    }

    /// Chooses the text language; nil goes back to the one the game is played in.
    func setTextLanguage(_ language: String?, for game: GameID) {
        textLanguages[game] = language
        defaults.set(language, forKey: Self.languageKey(game))
    }

    private static func key(_ game: GameID) -> String { "installPath.\(game.rawValue)" }
    private static func documentsKey(_ game: GameID) -> String { "documentsFolder.\(game.rawValue)" }
    private static func languageKey(_ game: GameID) -> String { "textLanguage.\(game.rawValue)" }
}
