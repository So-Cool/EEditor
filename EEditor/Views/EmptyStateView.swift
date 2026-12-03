import SwiftUI

struct EmptyStateView: View {
    @Environment(SaveDocumentModel.self) private var document
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(spacing: 24) {
            ContentUnavailableView {
                Label("No save open", systemImage: "scroll")
            } description: {
                Text("Choose a game in the sidebar or the Game menu to see its saves, or open a save folder (or drop one here). Edits are saved as a new copy; the original is never changed.")
            } actions: {
                VStack(spacing: 10) {
                    // The same menu as the sidebar's game row; both follow the model.
                    GameSwitcher(settings: settings, document: document)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.6)))
                        .fixedSize()
                    Text("or").foregroundStyle(.secondary)
                    Button("Open Save…") { document.isChoosingSave = true }
                        .keyboardShortcut(.defaultAction)
                        .fixedSize()
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            ExperimentalNotice()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The same warning as at the top of the README.
private struct ExperimentalNotice: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            (Text("EEditor is experimental. ").bold()
                + Text("Every effort has been made to keep it from corrupting game data: it never overwrites a save and only writes edited copies. But it may still get something wrong, so back up your saves before using it."))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(14)
        .frame(maxWidth: 460, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35)))
    }
}
