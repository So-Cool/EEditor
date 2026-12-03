import EEditorCore
import SwiftUI

/// Browse the game's items and pick one for a slot. Only items the slot takes are listed unless
/// "Show all items" is on; then the others are greyed out with the reason. Double-click or Return
/// chooses; Escape cancels.
struct ItemPicker: View {
    let slotLabel: String
    var isContainer = false
    let document: SaveDocumentModel
    let images: ImageCache
    let fit: (ItemInfo) -> SlotFit
    let choose: (ItemInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: [ItemInfo]?
    @State private var search = ""
    @State private var showsAll = false
    @State private var hidesUnusable = false
    @State private var selection: String?
    @FocusState private var isSearchFocused: Bool
    /// Worked out once per opening (thousands of items): whether each fits, and whether the
    /// member can use it (when "Hide unusable" is first on); `shown` changes with the search.
    @State private var fits: [String: SlotFit] = [:]
    @State private var usable: [String: Bool]?
    @State private var shown: [ItemInfo] = []

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose an item for \(slotLabel)").font(.headline)
                HStack {
                    TextField("Search by name or resref", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .focused($isSearchFocused)
                        .onSubmit(chooseSelection)
                    Toggle("Show all items", isOn: $showsAll)
                        .toggleStyle(.checkbox)
                        .fixedSize()
                    if let member = document.selectedMember, document.itemUser(member) != nil {
                        Toggle("Hide unusable", isOn: $hidesUnusable)
                            .toggleStyle(.checkbox)
                            .fixedSize()
                            .help("Hide items \(document.party[member].name) can't use")
                    }
                }
            }
            .padding(12)
            Divider()
            if let catalog {
                list(catalog)
            } else {
                ProgressView("Reading the game's items…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                if catalog != nil { Text("\(shown.count) items").foregroundStyle(.secondary).font(.callout) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isContainer ? "Put in Container" : "Put in Slot", action: chooseSelection)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedItem.map { !check($0).fits } ?? true)
            }
            .padding(12)
        }
        .frame(width: 560, height: 520)
        .task {
            isSearchFocused = true
            let items = await document.itemCatalog()
            fits = Dictionary(items.map { ($0.resref, fit($0)) }, uniquingKeysWith: { a, _ in a })
            catalog = items
            refilter()
        }
        .onChange(of: search) { refilter() }
        .onChange(of: showsAll) { refilter() }
        .onChange(of: hidesUnusable) { refilter() }
    }

    private func list(_ catalog: [ItemInfo]) -> some View {
        let items = shown
        return List(items, selection: $selection) { item in
            let check = check(item)
            ItemPickerRow(item: item, images: images, check: check, document: document)
                .tag(item.resref)
                .selectionDisabled(!check.fits)
        }
        .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
            if let id = ids.first { selection = id; chooseSelection() }
        }
        .overlay {
            if items.isEmpty { ContentUnavailableView.search(text: search) }
        }
    }

    private func check(_ item: ItemInfo) -> SlotFit { fits[item.resref] ?? fit(item) }

    /// Search across name and resref; without "Show all items", only items the slot takes.
    private func refilter() {
        guard let catalog else { return }
        if hidesUnusable, usable == nil {
            let member = document.selectedMember
            usable = Dictionary(catalog.map { item in
                (item.resref, member.flatMap { document.itemUsability(item.resref, member: $0)?.canUse } ?? true)
            }, uniquingKeysWith: { a, _ in a })
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        shown = catalog.filter { item in
            (query.isEmpty || item.name.localizedCaseInsensitiveContains(query) || item.resref.localizedCaseInsensitiveContains(query))
                && (showsAll || check(item).fits)
                && (!hidesUnusable || usable?[item.resref] ?? true)
        }
    }

    private var selectedItem: ItemInfo? {
        selection.flatMap { id in catalog?.first { $0.resref == id } }
    }

    private func chooseSelection() {
        guard let item = selectedItem ?? shown.first(where: { check($0).fits && !search.isEmpty }),
              check(item).fits else { return }
        choose(item)
        dismiss()
    }
}

/// Icon, name, resref and type; greyed out with the reason when the slot can't take it.
private struct ItemPickerRow: View {
    let item: ItemInfo
    let images: ImageCache
    let check: SlotFit
    let document: SaveDocumentModel

    var body: some View {
        HStack(spacing: 10) {
            IconImage(kind: .item(item.resref), images: images, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).lineLimit(1)
                Text(item.resref).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let member = document.selectedMember, let usability = document.itemUsability(item.resref, member: member),
               !usability.canUse {
                UnusableMark(blockers: usability.blockers)
            }
            Text(SlotRules.typeName(item.type)).font(.callout).foregroundStyle(.secondary)
            InfoButton(subject: .item(item.resref, identified: true), document: document)
        }
        .opacity(check.fits ? 1 : 0.4)
        .help(reason)
    }

    private var reason: String {
        if case let .refused(text) = check { return text }
        return ""
    }
}
