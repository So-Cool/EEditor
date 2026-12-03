import EEditorCore
import SwiftUI

/// The party of the open save, or the save categories while browsing a game's saves.
struct PartySidebar: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SaveDocumentModel.self) private var document

    var body: some View {
        VStack(spacing: 0) {
            GameSwitcher(settings: settings, document: document)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            if document.save == nil, case .browsing = document.state {
                CategorySidebar(document: document)
            } else {
                party
            }
        }
        // While the column animates open or closed, clip rather than reflow the content.
        .frame(minWidth: 220)
        // Kept while hidden, so the save list's column count doesn't change with the sidebar.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { document.sidebarWidth = $0 } }
    }

    private var party: some View {
        @Bindable var document = document
        // The summary is part of the column's own layout (not a list inset), so it moves with
        // the column when the sidebar opens instead of sliding in from the bottom.
        return VStack(spacing: 0) {
            List(selection: $document.selection) {
                // Short lists: not foldable, as the fold toggle only shows on hover.
                if !document.party.isEmpty {
                    Section("Party") {
                        ForEach(document.displayedParty) { member in
                            PartyRow(member: member, portrait: document.savePortrait(member.id), images: document.images,
                                     isEdited: document.isMemberEdited(member.id))
                                .tag(SidebarItem.member(member.id))
                        }
                    }
                    .collapsible(false)
                    Section("Game") {
                        HStack {
                            Label("Journal", systemImage: "book.closed")
                            Spacer(minLength: 4)
                            EditedDot(document.isJournalEdited)
                        }
                        .tag(SidebarItem.journal)
                        HStack {
                            Label("Variables", systemImage: "list.bullet.rectangle")
                            Spacer(minLength: 4)
                            EditedDot(document.areVariablesEdited)
                        }
                        .tag(SidebarItem.variables)
                    }
                    .collapsible(false)
                }
            }
            if let save = document.save {
                Divider()
                SaveSummaryBar(gam: document.editedGAM ?? save.gam, gameDataProblem: document.gameDataProblem,
                               gold: $document.gold, reputation: $document.reputation,
                               isGoldEdited: document.isGoldEdited, isReputationEdited: document.isReputationEdited,
                               healSelected: document.selectedMember.map { member in { document.healAndRefill(member: member) } },
                               healParty: { document.healAndRefillParty() })
            }
        }
    }
}

/// "All Saves" and one row per save folder that has saves; choosing one filters the browser.
private struct CategorySidebar: View {
    let document: SaveDocumentModel

    var body: some View {
        let groups = document.saveGroups.filter { !$0.entries.isEmpty }
        List(selection: Binding(get: { document.browseFilter }, set: { if let new = $0 { document.browseFilter = new } })) {
            if !groups.isEmpty {
                Section {
                    CategoryRow(title: String(localized: "All Saves"), systemImage: "square.grid.2x2",
                                count: groups.reduce(0) { $0 + $1.entries.count })
                        .tag(SaveCategory.all)
                    ForEach(groups) { group in
                        CategoryRow(title: group.kind.title, systemImage: group.kind.systemImage, count: group.entries.count)
                            .tag(SaveCategory.kind(group.kind))
                    }
                } header: {
                    Text("Saves")
                }
                .collapsible(false)
            }
        }
    }
}

private struct CategoryRow: View {
    let title: String
    let systemImage: String
    let count: Int

    var body: some View {
        Label(title, systemImage: systemImage)
            .lineLimit(1)
            .badge(count)
    }
}

private extension SaveGroup.Kind {
    var systemImage: String {
        switch self {
        case .singlePlayer: "person"
        case .multiplayer: "person.2"
        case .sod: "flag"
        case .sodMultiplayer: "flag.2.crossed"
        }
    }
}

private struct PartyRow: View {
    let member: PartyMemberSummary
    /// The save's `PORTRT<n>.bmp` for this party slot.
    let portrait: URL?
    let images: ImageCache
    let isEdited: Bool

    var body: some View {
        HStack(spacing: 8) {
            SavePortrait(url: portrait, images: images)
                .frame(width: 27, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 3))
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name).font(.headline).lineLimit(1)
                Text("\(member.className) \(member.levels)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            EditedDot(isEdited)
        }
        .padding(.vertical, 2)
    }
}

/// A portrait BMP from the save folder. Takes the cache as a parameter: it sits in List rows.
struct SavePortrait: View {
    let url: URL?
    let images: ImageCache
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: url) {
            image = if let url { await images.bitmapFile(url) } else { nil }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
