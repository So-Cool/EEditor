import EEditorCore
import SwiftUI

/// The four games with their icons and a checkmark on the current one. Choosing one closes the
/// open save (asking first if it has unsaved changes) and lists that game's saves. Used in the
/// sidebar's game row and the File menu; takes the models as parameters (menus are hosted outside
/// the window's environment).
struct GamePicker: View {
    let settings: AppSettings
    let document: SaveDocumentModel

    var body: some View {
        // A picker inside a menu gives native checkmarks; menus only render plain Images.
        Picker("Game", selection: Binding(
            get: { document.currentGame },
            set: { game in if let game { document.requestSwitch(to: game, settings: settings) } }
        )) {
            ForEach(GameID.allCases) { game in
                Label {
                    Text(game.displayName)
                } icon: {
                    GameIcon.menuImage(game, settings: settings)
                }
                .labelStyle(.titleAndIcon) // menus otherwise drop the icon
                .tag(GameID?.some(game))
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}

/// The game you're working in, at the top of the sidebar; click to choose another.
struct GameSwitcher: View {
    let settings: AppSettings
    let document: SaveDocumentModel

    var body: some View {
        Menu {
            GamePicker(settings: settings, document: document)
        } label: {
            HStack(spacing: 8) {
                GameIcon(install: document.currentGame.flatMap { settings.install(for: $0) }, size: 24)
                Text(document.currentGame?.displayName ?? String(localized: "Choose a Game"))
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("The game you're working with")
    }
}

/// The game picker as a toolbar button, styled like the toolbar's other buttons.
struct GameToolbarButton: View {
    let settings: AppSettings
    let document: SaveDocumentModel

    var body: some View {
        Menu {
            GamePicker(settings: settings, document: document)
        } label: {
            Label("Game", systemImage: "gamecontroller")
        }
        .menuIndicator(.hidden)
        .help(document.currentGame.map { String(localized: "Game: \($0.displayName)") } ?? String(localized: "Choose a game"))
    }
}

/// The Game menu in the menu bar: the four games, ⌥⌘1–⌥⌘4.
struct GameCommands: Commands {
    let settings: AppSettings
    let document: SaveDocumentModel

    var body: some Commands {
        CommandMenu("Game") {
            ForEach(Array(GameID.allCases.enumerated()), id: \.element) { index, game in
                Toggle(isOn: Binding(
                    get: { document.currentGame == game },
                    set: { _ in document.requestSwitch(to: game, settings: settings) }
                )) {
                    Label {
                        Text(game.displayName)
                    } icon: {
                        GameIcon.menuImage(game, settings: settings)
                    }
                    .labelStyle(.titleAndIcon)
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.command, .option])
            }
        }
    }
}
