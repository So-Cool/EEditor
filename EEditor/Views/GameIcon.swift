import AppKit
import EEditorCore
import SwiftUI

/// A game's icon, taken at runtime from the game's own `.app` in its install folder. EEditor
/// ships no game artwork; without an install it shows a neutral symbol. Takes the install as a
/// parameter: it's used inside Form/List rows, which can be hosted without the environment.
struct GameIcon: View {
    let install: GameInstall?
    var size: CGFloat = 16

    var body: some View {
        if let image = Self.icon(for: install, size: size) {
            Image(nsImage: image)
        } else {
            Image(systemName: "gamecontroller")
                .frame(width: size, height: size)
                .foregroundStyle(.secondary)
        }
    }

    /// A plain Image for menus, which can't host custom views.
    @MainActor
    static func menuImage(_ game: GameID?, settings: AppSettings) -> Image {
        if let image = icon(for: game.flatMap { settings.install(for: $0) }, size: 16) {
            Image(nsImage: image)
        } else {
            Image(systemName: "gamecontroller")
        }
    }

    /// The bundle icon at the requested point size (menus need a small, fixed-size image); looked
    /// up once per install and size (menus and toolbars redraw often).
    @MainActor
    static func icon(for install: GameInstall?, size: CGFloat) -> NSImage? {
        guard let install else { return nil }
        let key = "\(install.root.path)#\(size)"
        if let cached = icons[key] { return cached }
        let icon = install.appBundleURL.flatMap { NSWorkspace.shared.icon(forFile: $0.path).copy() as? NSImage }
        icon?.size = NSSize(width: size, height: size)
        icons[key] = icon
        return icon
    }

    @MainActor private static var icons: [String: NSImage?] = [:]
}
