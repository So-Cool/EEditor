import EEditorCore
import SwiftUI

/// The current game's saves, grouped by save folder, newest first. Read-only: opening a save only
/// reads it.
///
/// Plain stacks rather than lazy grids: every card exists, so scrolling to the selection always
/// works, and headers scroll with the content instead of pinning over it.
struct SaveBrowserView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SaveDocumentModel.self) private var document
    @State private var search = ""
    @State private var selected: SaveEntry.ID?
    @FocusState private var isFocused: Bool
    /// The cards' minimum width, set by the size slider (as in Finder).
    @AppStorage("saveCardSize") private var cardSize = 200.0
    private static let spacing: CGFloat = 16
    private static let padding: CGFloat = 20

    var body: some View {
        @Bindable var document = document
        Group {
            if let problem = document.browsingProblem {
                ContentUnavailableView {
                    Label("No saves folder", systemImage: "folder.badge.questionmark")
                } description: {
                    Text(problem)
                } actions: {
                    SettingsLink { Text("Open Settings…") }
                }
            } else if groups.allSatisfy({ $0.entries.isEmpty }) {
                ContentUnavailableView(search.isEmpty ? "No saves yet" : "No matching saves", systemImage: "tray")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(groups) { group in
                                let isExpanded = Set.expandedBinding($document.foldedSaveGroups, for: group.kind)
                                if showsHeaders {
                                    SectionHeader(title: group.kind.title, detail: "\(group.entries.count)", isExpanded: isExpanded)
                                        .padding(.horizontal, Self.padding)
                                        .padding(.top, 14)
                                        .padding(.bottom, 4)
                                }
                                if isExpanded.wrappedValue || !showsHeaders {
                                    cards(group.entries)
                                }
                            }
                        }
                        .padding(.bottom, Self.padding)
                    }
                    .focusable()
                    .focused($isFocused)
                    // The selected card shows focus; the ring would draw a bar along the edge.
                    .focusEffectDisabled()
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .return]) { press in
                        handle(press.key)
                    }
                    .onChange(of: selected) { _, id in
                        // Unanimated, so fast or repeated keys always land on the card.
                        if let id { proxy.scrollTo(id) }
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { statusBar }
                .onAppear {
                    isFocused = true
                    selectFirstIfNeeded()
                }
                .onChange(of: visibleGroups.map(\.id)) { selectFirstIfNeeded() }
                .onChange(of: search) { selectFirstIfNeeded() }
            }
        }
        .searchable(text: $search, prompt: "Filter saves")
    }

    /// The count of saves shown and the preview size slider, like Finder's status bar.
    private var statusBar: some View {
        let count = groups.reduce(0) { $0 + $1.entries.count }
        return HStack(spacing: 8) {
            Text(count == 1 ? "1 save" : "\(count) saves")
            Spacer()
            Image(systemName: "photo").imageScale(.small)
            Slider(value: $cardSize, in: 140 ... 360)
                .controlSize(.mini)
                .frame(width: 110)
                .help("Preview size")
            Image(systemName: "photo").imageScale(.large)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    /// One group's cards in rows of `columns`, the last row padded so cards keep their width.
    private func cards(_ entries: [SaveEntry]) -> some View {
        VStack(spacing: Self.spacing) {
            ForEach(Array(stride(from: 0, to: entries.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: Self.spacing) {
                    ForEach(start ..< start + columns, id: \.self) { i in
                        if i < entries.count {
                            let entry = entries[i]
                            SaveCard(entry: entry, isSelected: entry.id == selected, images: document.images)
                                .frame(maxWidth: .infinity)
                                .id(entry.id)
                                // Select on the first click without waiting out the double-click
                                // interval; the second click opens.
                                .onTapGesture { select(entry.id) }
                                .simultaneousGesture(TapGesture(count: 2).onEnded { open(entry) })
                                .contextMenu {
                                    Button("Open") { open(entry) }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.folder]) }
                                }
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Self.padding)
        .padding(.vertical, 10)
        .transition(.opacity)
    }

    /// Headers name the categories; a single category is already named in the sidebar.
    private var showsHeaders: Bool { document.browseFilter == .all }

    /// Groups in the sidebar's category, filtered by the search text; empty groups are dropped.
    private var groups: [SaveGroup] {
        document.saveGroups.filter { document.browseFilter.includes($0.kind) }.compactMap { group in
            let entries = search.isEmpty ? group.entries : group.entries.filter { $0.name.localizedCaseInsensitiveContains(search) }
            return entries.isEmpty ? nil : SaveGroup(kind: group.kind, folder: group.folder, entries: entries)
        }
    }

    /// The groups whose cards are showing: folded ones are skipped by the keyboard.
    private var visibleGroups: [SaveGroup] {
        showsHeaders ? groups.filter { !document.foldedSaveGroups.contains($0.kind) } : groups
    }

    /// How many cards fit on a row with the sidebar shown. From the window width, not this view's,
    /// so showing or hiding the sidebar resizes the cards instead of reflowing them mid-animation.
    private var columns: Int {
        let width = document.windowWidth - document.sidebarWidth - 2 * Self.padding
        return max(1, Int((width + Self.spacing) / (cardSize + Self.spacing)))
    }

    private func select(_ id: SaveEntry.ID) {
        selected = id
        isFocused = true
    }

    private func selectFirstIfNeeded() {
        let entries = visibleGroups.flatMap(\.entries)
        if !entries.contains(where: { $0.id == selected }) { selected = entries.first?.id }
    }

    /// Arrow keys move through the cards as laid out: each group starts a new row, so up and down
    /// step a row within a group and cross to the nearest card in the neighbouring group.
    private func handle(_ key: KeyEquivalent) -> KeyPress.Result {
        let groups = visibleGroups
        let all = groups.flatMap(\.entries)
        guard !all.isEmpty else { return .ignored }
        guard let g = groups.firstIndex(where: { $0.entries.contains { $0.id == selected } }),
              let i = groups[g].entries.firstIndex(where: { $0.id == selected })
        else {
            if key == .return { return .ignored }
            selected = all.first?.id
            return .handled
        }
        let entries = groups[g].entries
        switch key {
        case .return:
            open(entries[i])
        case .leftArrow, .rightArrow:
            let flat = all.firstIndex { $0.id == selected }!
            let next = flat + (key == .leftArrow ? -1 : 1)
            if all.indices.contains(next) { selected = all[next].id }
        case .upArrow:
            if i >= columns {
                selected = entries[i - columns].id
            } else if g > 0 {
                let above = groups[g - 1].entries
                let lastRow = (above.count - 1) / columns * columns
                selected = above[min(lastRow + i, above.count - 1)].id
            }
        case .downArrow:
            if i + columns < entries.count {
                selected = entries[i + columns].id
            } else if (i / columns) < (entries.count - 1) / columns {
                selected = entries.last?.id // a shorter last row
            } else if g + 1 < groups.count {
                let below = groups[g + 1].entries
                selected = below[min(i % columns, below.count - 1)].id
            }
        case .home:
            selected = all.first?.id
        case .end:
            selected = all.last?.id
        default:
            return .ignored
        }
        return .handled
    }

    private func open(_ entry: SaveEntry) {
        document.requestOpen(entry.folder, settings: settings)
    }
}

private struct SaveCard: View {
    let entry: SaveEntry
    let isSelected: Bool
    let images: ImageCache
    @State private var screenshot: CGImage?
    @State private var portrait: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Rectangle().fill(.quaternary)
                if let screenshot {
                    Image(decorative: screenshot, scale: 1).resizable().scaledToFill()
                } else if let portrait {
                    // Chapter-start saves have no screenshot: show the party leader instead.
                    Image(decorative: portrait, scale: 1).resizable().scaledToFit().padding(12)
                }
            }
            .aspectRatio(4 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(alignment: .topTrailing) {
                if entry.isThroneOfBhaal {
                    Text("ToB")
                        .font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.thinMaterial, in: Capsule())
                        .padding(6)
                }
            }
            Text(entry.name).font(.headline).lineLimit(1)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(8)
        .background(isSelected ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .help(entry.folder.path)
        .task(id: entry.id) {
            if let url = entry.screenshotURL {
                screenshot = await images.bitmapFile(url)
            } else if let url = entry.portraitURL {
                portrait = await images.bitmapFile(url)
            }
        }
    }

    private var subtitle: String {
        let date = entry.modified.formatted(.relative(presentation: .named))
        return entry.slot.map { String(localized: "Slot \(String($0)) · \(date)") } ?? date
    }
}
