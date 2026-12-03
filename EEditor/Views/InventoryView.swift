import AppKit
import EEditorCore
import SwiftUI

/// Every item slot of one party member, editable, with containers (bags, cases, the key ring)
/// expanding under a chevron to their contents, edited the same way.
/// The selected line's actions
/// (Add/Change Item…, Clear, Cut/Copy/Paste, flags) are in the action bar below the table, the
/// context menu and the Edit menu;
/// double-click or Return opens the item picker, Delete/Backspace clears.
/// Charges (and a container entry's stock) are edited in place.
/// Takes the model as a parameter (Table cells are hosted without the environment).
struct InventoryView: View {
    let rows: [CharacterDetails.InventoryRow]
    let images: ImageCache
    let document: SaveDocumentModel
    let member: Int
    @State private var selection: Int?
    @State private var expanded: Set<String> = []
    @State private var picker: PickerRequest?
    @State private var message: String?
    @State private var linesCache = LinesCache()

    var body: some View {
        VStack(spacing: 0) {
            table
            Divider()
            InventoryActionBar(actions: actions, line: selectedLine, note: sharedNote, message: message,
                               document: document, images: images)
        }
        // Only while shown: the tab stays built (hidden) after switching away.
        .focusedSceneValue(\.inventoryActions, document.characterTab == .inventory ? actions : nil)
        .task(id: message) {
            // A refusal shows for a few seconds, then the bar goes back to the selection.
            guard message != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            message = nil
        }
        .sheet(item: $picker) { request in
            ItemPicker(slotLabel: request.label, isContainer: request.isContainer, document: document, images: images, fit: request.fit) { item in
                request.choose(item)
            }
        }
        .onChange(of: member) { selection = nil; message = nil }
        .onChange(of: selection) { message = nil }
    }

    // MARK: Lines

    /// Built once per member and edit: selection, actions and key handling all look lines up.
    private var lines: [InventoryLine] {
        linesCache.lines(member: member, generation: document.editGeneration, build: buildLines)
    }

    private func buildLines() -> [InventoryLine] {
        rows.map { row in
            var line = InventoryLine(id: row.id, kind: .slot(row))
            if !row.isEmpty, row.id < 1000, document.isContainer(row.resref), let store = document.store(for: row.resref) {
                let key = row.resref.uppercased()
                var children = store.items.enumerated().map { index, entry in
                    InventoryLine(id: InventoryLine.entryID(slot: row.id, index: index),
                                  kind: .entry(container: key, index: index, entry: entry))
                }
                if store.capacity == 0 || store.items.count < Int(store.capacity) {
                    children.append(InventoryLine(id: InventoryLine.entryID(slot: row.id, index: 999), kind: .add(container: key)))
                }
                line.children = children
            }
            return line
        }
    }

    private var table: some View {
        Table(of: InventoryLine.self, selection: $selection) {
            // First column: the outline column, where containers get their disclosure chevron.
            TableColumn("Slot") { line in
                HStack(spacing: 6) {
                    EditedDot(isEdited(line))
                    Text(slotLabel(line)).foregroundStyle(line.isEntry ? .secondary : .primary)
                }
                .padding(.leading, 6) // room after the disclosure chevron
            }
            .width(min: 110, ideal: 150)
            TableColumn("") { line in
                if let resref = line.resref {
                    IconImage(kind: .item(resref), images: images)
                } else {
                    Color.clear.frame(width: 32, height: 32)
                }
            }
            .width(36)
            TableColumn("Item") { line in ItemCell(line: line, document: document, member: member) }
                .width(min: 160, ideal: 260)
            // Editing a field selects its row, so the bar and menus act on the item being edited.
            TableColumn("Charges / Qty") { line in ChargesCell(line: line, document: document, member: member) { selection = line.id } }
                .width(min: 90, ideal: 130)
            TableColumn("Copies") { line in CopiesCell(line: line, document: document) { selection = line.id } }
                .width(min: 50, ideal: 60)
            TableColumn("Flags") { line in Text(flags(line)).foregroundStyle(.secondary) }
        } rows: {
            ForEach(lines) { line in
                if let children = line.children {
                    DisclosureTableRow(line, isExpanded: expansion(line)) {
                        ForEach(children) { TableRow($0) }
                    }
                } else {
                    TableRow(line)
                }
            }
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            if let id = ids.first, let target = target(for: id) { menu(for: target, id: id) }
        } primaryAction: { ids in
            if let id = ids.first, let target = target(for: id) { openPicker(target) }
        }
        .onCutCommand { cut() }
        .onCopyCommand { copy() }
        .onPasteCommand(of: [.plainText]) { _ in paste() }
        .onDeleteCommand { clear() }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard selectedTarget != nil else { return .ignored }
            clear()
            return .handled
        }
        .onKeyPress(.return) {
            guard let target = selectedTarget else { return .ignored }
            openPicker(target)
            return .handled
        }
    }

    private func expansion(_ line: InventoryLine) -> Binding<Bool> {
        let key = line.resref?.uppercased() ?? ""
        return Binding(get: { expanded.contains(key) }, set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } })
    }

    // MARK: Targets

    /// What a line edits: a slot, a container entry, or the empty "add" line of a container.
    enum Target: Equatable {
        case slot(Int)
        case entry(container: String, index: Int)
        case add(container: String)
    }

    private func line(for id: Int) -> InventoryLine? {
        for line in lines {
            if line.id == id { return line }
            if let child = line.children?.first(where: { $0.id == id }) { return child }
        }
        return nil
    }

    private func target(for id: Int) -> Target? {
        guard let line = line(for: id) else { return nil }
        switch line.kind {
        case let .slot(row): return row.id < 1000 ? .slot(row.id) : nil
        case let .entry(container, index, _): return .entry(container: container, index: index)
        case let .add(container): return .add(container: container)
        }
    }

    private var selectedLine: InventoryLine? { selection.flatMap(line(for:)) }
    private var selectedTarget: Target? { selection.flatMap(target(for:)) }

    private func item(_ target: Target) -> CREItem? {
        switch target {
        case let .slot(slot): document.creature(member)?.item(inSlot: slot)
        case let .entry(container, index): document.store(for: container)?.items[safe: index]?.item
        case .add: nil
        }
    }

    /// The selected line's actions, shared by the bar, the context menu and the Edit menu.
    private var actions: InventoryActions {
        let target = selectedTarget
        let item = target.flatMap(item)
        return InventoryActions(
            slotLabel: selectedLine.map(slotLabel).map { $0.isEmpty ? String(localized: "Container") : $0 },
            hasItem: item != nil,
            flags: Set(ItemFlag.allCases.filter { item?[keyPath: $0.keyPath] == true }),
            changeItem: { if let target { openPicker(target) } },
            clear: { clear() },
            cut: { _ = cut() },
            copy: { _ = copy() },
            paste: { paste() },
            setFlag: { flag, on in if let target { setFlag(flag, on, target) } })
    }

    // MARK: Actions

    private func openPicker(_ target: Target) {
        switch target {
        case let .slot(slot):
            guard let row = rows.first(where: { $0.id == slot }) else { return }
            if slot == 37, row.isEmpty, document.game != .pstee {
                message = String(localized: "The game fills the magic weapon slot itself.")
                return
            }
            picker = PickerRequest(id: "slot\(slot)", label: row.slot,
                                   fit: { document.slotFit($0, member: member, slot: slot) },
                                   choose: { document.putItem($0, member: member, slot: slot); selection = slot })
        case let .entry(container, index):
            picker = PickerRequest(id: "\(container)#\(index)", label: containerName(container), isContainer: true,
                                   fit: { document.containerFit($0, container: container, replacing: index) },
                                   choose: { document.putItem($0, container: container, at: index) })
        case let .add(container):
            picker = PickerRequest(id: "\(container)+", label: containerName(container), isContainer: true,
                                   fit: { document.containerFit($0, container: container, replacing: nil) },
                                   choose: { document.putItem($0, container: container, at: nil) })
        }
    }

    private func clear() {
        guard let target = selectedTarget, item(target) != nil else { return }
        switch target {
        case let .slot(slot): document.removeItem(member: member, slot: slot)
        case let .entry(container, index): document.removeContainerItem(container: container, at: index)
        case .add: break
        }
    }

    private func copy() -> [NSItemProvider] {
        let text: String? = switch selectedTarget {
        case let .slot(slot): document.clipboardText(member: member, slot: slot)
        case let .entry(container, index): document.clipboardText(container: container, at: index)
        default: nil
        }
        guard let text else { return [] }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return [NSItemProvider(object: text as NSString)]
    }

    private func cut() -> [NSItemProvider] {
        let providers = copy()
        if !providers.isEmpty { clear() }
        return providers
    }

    private func paste() {
        let text = NSPasteboard.general.string(forType: .string)
        switch selectedTarget {
        case let .slot(slot): message = document.paste(text, member: member, slot: slot)
        case let .entry(container, index): message = document.paste(text, container: container, at: index)
        case let .add(container): message = document.paste(text, container: container, at: nil)
        case nil: return
        }
        if message != nil { NSSound.beep() }
    }

    private func setFlag(_ flag: ItemFlag, _ on: Bool, _ target: Target) {
        switch target {
        case let .slot(slot): document.setItemFlag(flag.keyPath, on, member: member, slot: slot)
        case let .entry(container, index): document.setContainerFlag(flag.keyPath, on, container: container, at: index)
        case .add: break
        }
    }

    /// The same entries as the action bar and the Edit menu, for the right-clicked line.
    @ViewBuilder private func menu(for target: Target, id: Int) -> some View {
        let item = item(target)
        Button(item == nil ? "Add Item…" : "Change Item…") { openPicker(target) }
        Button(target.isSlot ? "Clear Slot" : "Remove from Container") { selection = id; clear() }.disabled(item == nil)
        Divider()
        Button("Cut") { selection = id; _ = cut() }.disabled(item == nil)
        Button("Copy") { selection = id; _ = copy() }.disabled(item == nil)
        Button("Paste") { selection = id; paste() }
        if case let .slot(slot) = target, (9 ... 16).contains(slot), document.creature(member)?.itemSlots.count == 40 {
            Divider()
            weaponMenu(slot: slot, hasItem: item != nil)
        }
        if let item {
            Divider()
            ForEach(ItemFlag.allCases) { flag in
                Toggle(flag.title, isOn: Binding(get: { item[keyPath: flag.keyPath] }, set: { setFlag(flag, $0, target) }))
            }
        }
    }

    /// Choosing what the character fights with: a weapon (and which of its attacks), the
    /// ammunition in a quiver slot, or bare hands.
    @ViewBuilder private func weaponMenu(slot: Int, hasItem: Bool) -> some View {
        let isQuiver = slot >= 13
        let abilities = document.weaponAbilities(member: member, slot: slot)
        let selected = document.creature(member)?.selectedWeaponSlot == slot
        let title = isQuiver ? String(localized: "Use This Ammunition") : String(localized: "Use This Weapon")
        if hasItem {
            if !isQuiver, abilities.count > 1 {
                Menu(title) {
                    ForEach(abilities, id: \.index) { ability in
                        Button(ability.name) { useWeapon(slot, ability: ability.index) }
                            .disabled(document.weaponSelectionProblem(member: member, slot: slot, ability: ability.index) != nil)
                    }
                }
            } else if let problem = document.weaponSelectionProblem(member: member, slot: slot, ability: abilities.first?.index ?? 0) {
                Button("\(title) (\(problem.trimmingCharacters(in: CharacterSet(charactersIn: "."))))") {}.disabled(true)
            } else {
                Button(selected ? String(localized: "\(title) (in use)") : title) { useWeapon(slot, ability: abilities.first?.index ?? 0) }
                    .disabled(selected && abilities.count <= 1)
            }
        }
        Button("Fight Unarmed") { document.fightUnarmed(member: member) }
            .disabled(document.creature(member)?.selectedWeaponSlot == nil)
    }

    private func useWeapon(_ slot: Int, ability: Int) {
        message = document.selectWeapon(member: member, slot: slot, ability: ability)
        if message != nil { NSSound.beep() }
    }

    // MARK: Display

    private func containerName(_ resref: String) -> String {
        document.itemInfo(resref)?.name ?? resref
    }

    /// When the party carries more than one of the selected container, they share its contents.
    private var sharedNote: String? {
        let container: String? = switch selectedTarget {
        case let .entry(container, _), let .add(container): container
        case let .slot(slot): document.creature(member)?.item(inSlot: slot).map(\.resource.name)
            .flatMap { document.isContainer($0) ? $0 : nil }
        case nil: nil
        }
        guard let container, document.containerCount(container) > 1 else { return nil }
        return String(localized: "Every \(containerName(container)) in the party shares these contents (the game keeps one store per kind of container).")
    }

    private func slotLabel(_ line: InventoryLine) -> String {
        switch line.kind {
        case let .slot(row): row.slot
        case let .entry(_, index, _): "\(index + 1)"
        case .add: ""
        }
    }

    private func isEdited(_ line: InventoryLine) -> Bool {
        switch line.kind {
        case let .slot(row):
            guard row.id < 1000 else { return false }
            return document.isSlotEdited(member: member, slot: row.id)
                || (!row.isEmpty && document.isContainer(row.resref) && document.isStoreEdited(row.resref))
        case let .entry(container, index, _): return document.isStoreEntryEdited(container, index: index)
        case .add: return false
        }
    }

    private func flags(_ line: InventoryLine) -> String {
        let item: CREItem?
        switch line.kind {
        case let .slot(row): item = row.id < 1000 ? document.creature(member)?.item(inSlot: row.id) : nil
            if row.isEmpty { return "" }
            if item == nil { return row.identified ? "" : String(localized: "Unidentified") }
        case let .entry(_, _, entry): item = entry.item
        case .add: return ""
        }
        guard let item else { return "" }
        var flags: [String] = []
        if !item.isIdentified { flags.append(String(localized: "Unidentified")) }
        if item.isStolen { flags.append(String(localized: "Stolen")) }
        if item.isUndroppable { flags.append(String(localized: "Undroppable")) }
        if item.isUnstealable { flags.append(String(localized: "Unstealable")) }
        return flags.joined(separator: ", ")
    }
}

extension InventoryView.Target {
    var isSlot: Bool { if case .slot = self { true } else { false } }
}

/// One line of the inventory table: a slot (a container's slot has its contents as children), an
/// item in a container, or a container's "add" line.
struct InventoryLine: Identifiable {
    enum Kind {
        case slot(CharacterDetails.InventoryRow)
        case entry(container: String, index: Int, entry: STOItem)
        case add(container: String)
    }

    let id: Int
    let kind: Kind
    var children: [InventoryLine]?

    /// Slots use their slot index (or 1000+); container lines 100 000 + slot × 1000 + entry.
    static func entryID(slot: Int, index: Int) -> Int { 100_000 + slot * 1000 + index }

    var resref: String? {
        switch kind {
        case let .slot(row): row.isEmpty ? nil : row.resref
        case let .entry(_, _, entry): entry.item.resource.name
        case .add: nil
        }
    }

    var isEntry: Bool { if case .slot = kind { false } else { true } }
}

/// The item picker's slot or container and what fits there.
struct PickerRequest: Identifiable {
    let id: String
    let label: String
    var isContainer = false
    let fit: (ItemInfo) -> SlotFit
    let choose: (ItemInfo) -> Void
}

/// Name over resref (two lines for every line, so all rows are equally tall; placeholders are
/// centred in that height).
private struct ItemCell: View {
    let line: InventoryLine
    let document: SaveDocumentModel
    let member: Int

    /// Why the character can't use the item, if they can't.
    private var unusable: [String]? {
        guard case let .item(resref, _) = info, let usability = document.itemUsability(resref, member: member),
              !usability.canUse else { return nil }
        return usability.blockers
    }

    private func placeholder(_ text: LocalizedStringKey) -> some View {
        ZStack(alignment: .leading) {
            VStack(alignment: .leading, spacing: 1) {
                Text(" ")
                Text(" ").font(.caption)
            }
            .hidden()
            Text(text).foregroundStyle(.tertiary)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                switch line.kind {
                case let .slot(row) where row.isEmpty:
                    placeholder("Empty")
                case let .slot(row):
                    Text(row.name)
                    Text(row.name != row.resref ? row.resref : " ").font(.caption).foregroundStyle(.secondary)
                case let .entry(_, _, entry):
                    let resref = entry.item.resource.name
                    let name = document.itemInfo(resref)?.name ?? resref
                    Text(name)
                    Text(name != resref ? resref : " ").font(.caption).foregroundStyle(.secondary)
                case .add:
                    placeholder("Add an item…")
                }
            }
            Spacer(minLength: 0)
            if case let .slot(row) = line.kind, let use = document.weaponUse(member)[row.id] { WeaponUseMark(use: use) }
            if let blockers = unusable { UnusableMark(blockers: blockers) }
            if let info { InfoButton(subject: info, document: document) }
        }
    }

    private var info: InfoButton.Subject? {
        switch line.kind {
        case let .slot(row) where !row.isEmpty: .item(row.resref, identified: row.identified)
        case let .entry(_, _, entry): .item(entry.item.resource.name, identified: entry.item.isIdentified)
        default: nil
        }
    }
}

/// Quantity for stackable items (the stack size), else one field per charged ability (a wand's
/// charges). Read-only text for items outside the slots.
private struct ChargesCell: View {
    let line: InventoryLine
    let document: SaveDocumentModel
    let member: Int
    let select: () -> Void

    var body: some View {
        switch line.kind {
        case let .slot(row) where row.isEmpty:
            EmptyView()
        case let .slot(row) where row.id >= 1000:
            Text(row.charges.map(String.init).joined(separator: " / ")).monospacedDigit()
        case let .slot(row):
            if let item = document.creature(member)?.item(inSlot: row.id) {
                fields(item) { document.setCharges($0, charge: $1, member: member, slot: row.id) }
            }
        case let .entry(container, index, entry):
            fields(entry.item) { document.setContainerCharges($0, charge: $1, container: container, at: index) }
        case .add:
            EmptyView()
        }
    }

    private func fields(_ item: CREItem, set: @escaping (Int, Int) -> Void) -> some View {
        let info = document.itemInfo(item.resource.name)
        let current = [item.charges1, item.charges2, item.charges3].map(Int.init)
        // Stackables: one quantity. Others: each ability with charges (or charges already set).
        let shown: [Int] = info?.isStackable == true ? [0]
            : (0 ..< 3).filter { ($0 < (info?.maxCharges.count ?? 0) && info!.maxCharges[$0] > 0) || current[$0] > 0 }
        return HStack(spacing: 6) {
            ForEach(shown, id: \.self) { charge in
                NumberField(title: info?.isStackable == true ? String(localized: "Quantity") : String(localized: "Charges"),
                            value: Binding(get: { current[charge] }, set: { set($0, charge) }),
                            range: 0 ... 65535, width: 44, showsStepper: false, onFocus: select)
                    .help(hint(info, charge))
            }
            if shown.isEmpty {
                // Neither charges nor a stack; as wide as a field so the columns line up.
                Text("—").foregroundStyle(.tertiary)
                    .frame(width: 44, alignment: .trailing)
                    .padding(.trailing, 5)
                    .help("This item has no charges and doesn't stack")
            }
        }
        .controlSize(.small)
    }

    private func hint(_ info: ItemInfo?, _ charge: Int) -> String {
        guard let info else { return String(localized: "Charges") }
        if info.isStackable { return String(localized: "Quantity (stacks up to \(info.stackAmount))") }
        guard charge < info.maxCharges.count else { return String(localized: "Charges") }
        return String(localized: "Charges (the item has \(info.maxCharges[charge]) when new)")
    }
}

/// How many copies of a container entry the container holds (the store's stock): 40 arrows can
/// be quantity 1 × 40 copies or quantity 40 × 1 copy; the game uses both.
private struct CopiesCell: View {
    let line: InventoryLine
    let document: SaveDocumentModel
    let select: () -> Void

    var body: some View {
        if case let .entry(container, index, entry) = line.kind {
            NumberField(title: String(localized: "Copies"),
                        value: Binding(get: { Int(entry.stock) }, set: { document.setContainerStock($0, container: container, at: index) }),
                        range: 0 ... 65535, width: 40, showsStepper: false, onFocus: select)
                .help("Copies of this entry in the container (each with the charges or quantity on the left)")
                .controlSize(.small)
        }
    }
}

/// Below the table: the selected line and item, its actions as buttons, and its flags as
/// checkboxes. A refusal message takes the selection's place for a few seconds; a note says when
/// containers share contents.
private struct InventoryActionBar: View {
    let actions: InventoryActions
    let line: InventoryLine?
    let note: String?
    let message: String?
    let document: SaveDocumentModel
    let images: ImageCache

    var body: some View {
        HStack(spacing: 10) {
            selection
                .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
            HStack(spacing: 2) {
                button(actions.hasItem ? "Change Item…" : "Add Item…", "square.and.pencil",
                       help: actions.hasItem ? "Change the item (double-click, Return)" : "Add an item (double-click, Return)",
                       enabled: actions.hasSelection, action: actions.changeItem)
                button("Clear", "xmark", help: "Remove the item (Delete)", enabled: actions.hasItem, action: actions.clear)
                Divider().frame(height: 16).padding(.horizontal, 4)
                button("Cut", "scissors", help: "Cut (⌘X)", enabled: actions.hasItem, action: actions.cut)
                button("Copy", "doc.on.doc", help: "Copy (⌘C)", enabled: actions.hasItem, action: actions.copy)
                button("Paste", "doc.on.clipboard", help: "Paste here (⌘V)", enabled: actions.hasSelection, action: actions.paste)
            }
            Divider().frame(height: 16)
            // Checkboxes when there's room, else the same toggles in a compact menu.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    ForEach(ItemFlag.allCases) { flag in
                        Toggle(flag.title, isOn: flagBinding(flag)).toggleStyle(.checkbox)
                    }
                }
                Menu("Flags") {
                    ForEach(ItemFlag.allCases) { flag in Toggle(flag.title, isOn: flagBinding(flag)) }
                }
                .fixedSize()
            }
            .disabled(!actions.hasItem)
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .help(note ?? "")
    }

    @ViewBuilder private var selection: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle")
                .foregroundStyle(.orange)
                .lineLimit(1)
        } else if let line, let label = actions.slotLabel {
            HStack(spacing: 6) {
                if let resref = line.resref {
                    IconImage(kind: .item(resref), images: images, size: 20)
                    Text("\(label): ").foregroundStyle(.secondary) + Text(document.itemInfo(resref)?.name ?? resref)
                } else {
                    Text(line.isEntry ? "Add to the container" : "\(label) — Empty").foregroundStyle(.secondary)
                }
                if note != nil {
                    Image(systemName: "person.2").foregroundStyle(.secondary).help(note ?? "")
                }
            }
            .lineLimit(1)
        } else {
            Text("Select a slot").foregroundStyle(.tertiary)
        }
    }

    private func flagBinding(_ flag: ItemFlag) -> Binding<Bool> {
        Binding(get: { actions.flags.contains(flag) }, set: { actions.setFlag(flag, $0) })
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, help: LocalizedStringResource, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        ActionBarButton(title: String(localized: title), symbol: symbol, help: String(localized: help), enabled: enabled,
                        action: action)
    }
}

/// The inventory's lines for one member and edit (a reference, so reading it in a view body
/// can fill it).
@MainActor
private final class LinesCache {
    private var key: (member: Int, generation: Int)?
    private var value: [InventoryLine] = []

    func lines(member: Int, generation: Int, build: () -> [InventoryLine]) -> [InventoryLine] {
        if let key, key.member == member, key.generation == generation { return value }
        value = build()
        key = (member, generation)
        return value
    }
}
