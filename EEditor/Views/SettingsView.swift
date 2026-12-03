import EEditorCore
import SwiftUI

/// Where each game is installed and keeps its saves, and the language of its text. EEditor only
/// reads these folders.
/// An explicit layout rather than a grouped Form: grouped forms are hosted as table cells and
/// can merge the last row with the footer.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSection(title: "Game installs",
                                footnote: "EEditor reads names and other text from these folders. It never writes to them.") {
                    rows { InstallRow(settings: settings, game: $0) }
                }
                SettingsSection(title: "Saves",
                                footnote: "The folder holding the game's save folders (save, mpsave, …), usually ~/Documents/<Game> - Enhanced Edition, or inside the game's container for a Mac App Store copy.") {
                    rows { SavesFolderRow(settings: settings, game: $0) }
                }
                SettingsSection(title: "Game text",
                                footnote: "The language of names, descriptions and other game text. “As in game” follows the language chosen in the game's options.") {
                    rows { LanguageRow(settings: settings, game: $0) }
                }
            }
            .padding(20)
        }
        .frame(width: 620, height: 680)
        .task { await settings.rescanInBackground() }
    }

    private func rows<Row: View>(@ViewBuilder _ row: @escaping (GameID) -> Row) -> some View {
        ForEach(GameID.allCases) { game in
            row(game)
            if game != GameID.allCases.last { Divider() }
        }
    }
}

/// A headline, a box of rows, and a footnote under the box.
private struct SettingsSection<Rows: View>: View {
    let title: LocalizedStringKey
    let footnote: LocalizedStringKey
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            GroupBox {
                VStack(spacing: 10) { rows }.padding(6)
            }
            Text(footnote).font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// One row: the game's icon and name, a detail line, and a control on the right.
private struct SettingsRow<Detail: View, Control: View>: View {
    let game: GameID
    let install: GameInstall?
    @ViewBuilder let detail: Detail
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 10) {
            GameIcon(install: install, size: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(game.displayName)
                HStack(spacing: 4) { detail }.font(.callout)
            }
            Spacer(minLength: 12)
            control
        }
    }
}

/// Where a folder is, or "Not found".
private struct FolderDetail: View {
    let path: String?
    var vendor: GameInstall.Vendor?

    var body: some View {
        if let path {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            if let vendor { VendorBadge(vendor: vendor) }
        } else {
            Text("Not found").foregroundStyle(.secondary)
        }
    }
}

private struct VendorBadge: View {
    let vendor: GameInstall.Vendor

    var body: some View {
        Text(vendor.displayName)
            .font(.caption)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(.quaternary))
            .fixedSize()
    }
}

/// "Choose": every folder found (the current one ticked), then a folder of your own.
private struct FolderMenu: View {
    let found: [(url: URL, label: String)]
    let current: URL?
    let pick: (URL) -> Void
    let chooseOther: () -> Void

    var body: some View {
        Menu("Choose") {
            ForEach(found, id: \.url) { folder in
                Toggle(folder.label, isOn: Binding(get: { folder.url.standardizedFileURL == current?.standardizedFileURL },
                                                   set: { if $0 { pick(folder.url) } }))
            }
            if !found.isEmpty { Divider() }
            Button("Other Folder…", action: chooseOther)
        }
        .fixedSize()
    }
}

private struct InstallRow: View {
    let settings: AppSettings
    let game: GameID
    @State private var isChoosing = false
    @State private var rejected = false

    var body: some View {
        let install = settings.install(for: game)
        SettingsRow(game: game, install: install) {
            FolderDetail(path: install?.root.path, vendor: install?.vendor)
        } control: {
            FolderMenu(found: (settings.foundInstalls[game] ?? []).map { found in
                           (found.root, found.root.path + (found.vendor.map { " (\($0.displayName))" } ?? ""))
                       },
                       current: install?.root,
                       pick: { settings.setInstallPath($0, for: game) },
                       chooseOther: { isChoosing = true })
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result {
                rejected = !settings.setInstallPath(url, for: game)
            }
        }
        .alert("That folder isn't a \(game.shortName) install", isPresented: $rejected) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Choose the folder that contains chitin.key and engine.lua.")
        }
    }
}

private struct SavesFolderRow: View {
    let settings: AppSettings
    let game: GameID
    @State private var isChoosing = false

    var body: some View {
        let folder = settings.documentsFolder(for: game)
        SettingsRow(game: game, install: settings.install(for: game)) {
            FolderDetail(path: folder?.path)
        } control: {
            FolderMenu(found: (settings.foundDocumentsFolders[game] ?? []).map { ($0, $0.path) },
                       current: folder,
                       pick: { settings.setDocumentsFolder($0, for: game) },
                       chooseOther: { isChoosing = true })
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result { settings.setDocumentsFolder(url, for: game) }
        }
    }
}

/// "As in game" (naming the language the game is played in) or one of the install's languages.
private struct LanguageRow: View {
    let settings: AppSettings
    let game: GameID

    var body: some View {
        let install = settings.install(for: game)
        SettingsRow(game: game, install: install) {
            if let install {
                Text(Self.name(settings.textLanguage(for: install))).foregroundStyle(.secondary)
            } else {
                Text("Not installed").foregroundStyle(.secondary)
            }
        } control: {
            Picker("Language", selection: Binding(get: { settings.textLanguages[game] },
                                                  set: { settings.setTextLanguage($0, for: game) })) {
                Text("As in Game (\(Self.name(settings.playedLanguage(for: game) ?? GameLanguage.english)))").tag(String?.none)
                Divider()
                ForEach(install?.languages ?? [], id: \.self) { code in
                    Text(Self.name(code)).tag(Optional(code))
                }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(install == nil)
        }
    }

    /// "German" for `de_DE`: an install has one variant of each language.
    static func name(_ code: String) -> String {
        Locale.current.localizedString(forLanguageCode: String(code.prefix(2))) ?? code
    }
}
