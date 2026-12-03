import EEditorCore
import SwiftUI

/// Browse the game's spells and add one to the spellbook at a type and level. For innate
/// abilities of a class with an HLA table (BG2:EE), "High-level abilities" narrows the list to the
/// HLAs the class can take. "Show all spells" also lists spells of other levels and unnamed (internal)
/// ones. Double-click or Return adds; Escape cancels.
struct SpellPicker: View {
    let request: SpellPickerRequest
    let document: SaveDocumentModel
    let member: Int
    let images: ImageCache
    let choose: (SpellInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var catalog: [SpellInfo]?
    @State private var search = ""
    @State private var showsAll = false
    @State private var hlaOnly = false
    @State private var selection: String?
    /// Looked up once (reading the HLA tables takes a while), not on every render.
    @State private var hlas: Set<String>?
    @State private var known: Set<String> = []
    /// The listed spells, recomputed when the search or a filter changes.
    @State private var spells: [SpellInfo] = []
    @FocusState private var isSearchFocused: Bool

    private var creType: UInt16 { UInt16(request.type.rawValue) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                HStack {
                    TextField("Search by name or resref", text: $search)
                        .textFieldStyle(.roundedBorder)
                        .focused($isSearchFocused)
                        .onSubmit(chooseSelection)
                    if hlas != nil {
                        Toggle("High-level abilities", isOn: $hlaOnly).toggleStyle(.checkbox).fixedSize()
                        NoteButton(title: String(localized: "High-level abilities"), lines: [
                            String(localized: "This adds only the spell."),
                            String(localized: "To take an HLA as the game does at level-up (a use per pick, and the record of the pick), use Add… under High-Level Abilities."),
                        ])
                        .controlSize(.small)
                    }
                    Toggle("Show all spells", isOn: $showsAll).toggleStyle(.checkbox).fixedSize()
                }
            }
            .padding(12)
            Divider()
            if catalog != nil {
                List(spells, selection: $selection) { spell in
                    SpellPickerRow(spell: spell, images: images, document: document).tag(spell.resref)
                }
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                    if let id = ids.first { selection = id; chooseSelection() }
                }
                .overlay { if spells.isEmpty { ContentUnavailableView.search(text: search) } }
            } else {
                ProgressView("Reading the game's spells…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                if catalog != nil { Text("\(spells.count) spells").foregroundStyle(.secondary).font(.callout) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add to Spellbook", action: chooseSelection)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
            .padding(12)
        }
        .frame(width: 560, height: 520)
        .task {
            isSearchFocused = true
            if request.type == .innate { hlas = document.highLevelAbilities(member).map(Set.init) }
            known = Set(document.creature(member)?.knownSpells.filter { $0.type == creType }.map(\.resource.name) ?? [])
            catalog = await document.spellCatalog()
            refilter()
        }
        .onChange(of: search) { refilter() }
        .onChange(of: showsAll) { refilter() }
        .onChange(of: hlaOnly) { refilter() }
    }

    private var title: String {
        switch request.type {
        case .innate: String(localized: "Add an innate ability")
        default: String(localized: "Add a level \(request.level) \(request.type.label.lowercased()) spell")
        }
    }

    private func refilter() {
        spells = catalog.map(filtered) ?? []
        if let selection, !spells.contains(where: { $0.resref == selection }) { self.selection = nil }
    }

    private func filtered(_ catalog: [SpellInfo]) -> [SpellInfo] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let (known, hlas, hlaOnly, showsAll, creType, type, level) = (known, hlas, hlaOnly, showsAll, creType, request.type, request.level)
        return catalog.filter { spell in
            guard !known.contains(spell.resref) else { return false }
            if !query.isEmpty, !spell.name.localizedCaseInsensitiveContains(query), !spell.resref.localizedCaseInsensitiveContains(query) {
                return false
            }
            if let hlas, hlaOnly, !showsAll { return hlas.contains(spell.resref) }
            if showsAll { return spell.spellbookType == creType || type == .innate }
            return spell.isNamed && spell.spellbookType == creType && (type == .innate || spell.level == level)
        }
    }

    private func chooseSelection() {
        guard let id = selection ?? (search.isEmpty ? nil : spells.first?.resref),
              let spell = catalog?.first(where: { $0.resref == id }) else { return }
        choose(spell)
        dismiss()
    }
}

private struct SpellPickerRow: View {
    let spell: SpellInfo
    let images: ImageCache
    let document: SaveDocumentModel

    var body: some View {
        HStack(spacing: 10) {
            IconImage(kind: .spell(spell.resref), images: images, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(spell.name).lineLimit(1)
                Text(spell.resref).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(spell.splType == 4 ? "Innate" : "Level \(spell.level)").font(.callout).foregroundStyle(.secondary)
            InfoButton(subject: .spell(spell.resref), document: document)
        }
    }
}
