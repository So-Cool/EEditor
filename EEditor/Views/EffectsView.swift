import AppKit
import EEditorCore
import SwiftUI

/// The character's own effects (worn items' effects come from the items and aren't listed), editable:
/// add, edit (double-click or Return), duplicate, cut/copy/paste between characters, remove (Delete).
/// Takes the model as a parameter
/// (Table cells are hosted without the environment).
struct EffectsView: View {
    let rows: [CharacterDetails.EffectRow]
    let changes: EffectChanges
    let document: SaveDocumentModel
    let member: Int
    @State private var selection: Set<Int> = []
    @State private var editing: EffectEditRequest?
    @State private var message: String?
    /// How the table is sorted (only how it's shown: the save keeps its order). By the position in
    /// the save at first; clicking a column header sorts by it, again to reverse.
    @State private var sortOrder = [KeyPathComparator(\CharacterDetails.EffectRow.id)]

    var body: some View {
        VStack(spacing: 0) {
            if rows.isEmpty {
                ContentUnavailableView("No effects", systemImage: "wand.and.stars",
                                       description: Text("Add one with + below, or paste effects copied from another character."))
                    .frame(maxHeight: .infinity)
            } else {
                table
            }
            if changes.removed > 0 {
                Divider()
                Text(changes.removed == 1 ? "1 effect removed" : "\(changes.removed) effects removed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            Divider()
            actionBar
        }
        .sheet(item: $editing) { request in
            EffectEditor(request: request, game: document.game) { effect in
                if let index = request.index {
                    report(document.replaceEffect(at: index, with: effect, member: member))
                } else {
                    let after = selection.max()
                    report(document.insertEffects([effect], member: member, after: after))
                    selection = [after.map { $0 + 1 } ?? effectCount - 1]
                }
            }
        }
        .task(id: message) {
            // A refusal shows for a few seconds, then the bar goes back to the selection.
            guard message != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
            message = nil
        }
        .onChange(of: member) { selection = []; message = nil }
    }

    private var table: some View {
        Table(rows.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("") { EditedDot(changes.changed.contains($0.id)) }.width(10)
            TableColumn("No.", value: \.id) { Text("\($0.id + 1)").monospacedDigit().foregroundStyle(.secondary) }
                .width(36)
            TableColumn("Opcode", value: \.opcode) { Text("\($0.opcode)").monospacedDigit() }.width(52)
            TableColumn("Effect", value: \.name).width(min: 180, ideal: 260)
            TableColumn("Param 1", value: \.parameter1) { Text("\($0.parameter1)").monospacedDigit() }.width(60)
            TableColumn("Param 2", value: \.parameter2) { Text("\($0.parameter2)").monospacedDigit() }.width(60)
            TableColumn("Timing", value: \.timingValue) { Text($0.timing) }.width(min: 90, ideal: 130)
            TableColumn("Resource", value: \.resource).width(min: 60, ideal: 80)
            TableColumn("From", value: \.source)
        }
        .contextMenu(forSelectionType: Int.self) { ids in
            Button("Edit Effect…") { edit(ids.first) }.disabled(ids.count != 1)
            Button("Duplicate") { duplicate(ids) }
            Divider()
            Button("Cut") { selection = ids; cut() }
            Button("Copy") { selection = ids; copy() }
            Button("Paste") { selection = ids; paste() }
            Divider()
            Button(ids.count == 1 ? "Remove Effect" : "Remove \(ids.count) Effects") { remove(ids) }
        } primaryAction: { ids in
            if ids.count == 1 { edit(ids.first) }
        }
        .onCutCommand { cut() }
        .onCopyCommand { copy() }
        .onPasteCommand(of: [.plainText]) { _ in paste() }
        .onDeleteCommand { remove(selection) }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard !selection.isEmpty else { return .ignored }
            remove(selection)
            return .handled
        }
        .onKeyPress(.return) {
            guard selection.count == 1 else { return .ignored }
            edit(selection.first)
            return .handled
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            status
                .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
            HStack(spacing: 2) {
                button("Add Effect…", "plus", help: "Add an effect", enabled: true) {
                    if let effect = document.newEffect(opcode: 0, member: member) {
                        editing = EffectEditRequest(index: nil, effect: effect)
                    }
                }
                button("Edit Effect…", "square.and.pencil", help: "Edit the effect (double-click, Return)",
                       enabled: selection.count == 1) { edit(selection.first) }
                button("Duplicate", "plus.square.on.square", help: "Duplicate", enabled: !selection.isEmpty) { duplicate(selection) }
                button("Remove", "minus", help: "Remove (Delete)", enabled: !selection.isEmpty) { remove(selection) }
                Divider().frame(height: 16).padding(.horizontal, 4)
                button("Cut", "scissors", help: "Cut (⌘X)", enabled: !selection.isEmpty) { cut() }
                button("Copy", "doc.on.doc", help: "Copy (⌘C)", enabled: !selection.isEmpty) { copy() }
                button("Paste", "doc.on.clipboard", help: "Paste after the selection (⌘V)", enabled: true) { paste() }
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    @ViewBuilder private var status: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.orange).lineLimit(1)
        } else if selection.count == 1, let row = rows.first(where: { selection.contains($0.id) }) {
            Text("\(row.opcode) ").foregroundStyle(.secondary) + Text(row.name)
        } else if selection.count > 1 {
            Text("\(selection.count) effects selected").foregroundStyle(.secondary)
        } else {
            Text("The character's own effects; worn items' effects come from the items").foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, help: LocalizedStringResource, enabled: Bool,
                        action: @escaping () -> Void) -> some View {
        ActionBarButton(title: String(localized: title), symbol: symbol, help: String(localized: help), enabled: enabled, action: action)
    }

    // MARK: Actions

    /// Read from the model (`rows` is this render's, stale right after an edit).
    private var effectCount: Int { document.creature(member)?.effects.count ?? 0 }

    private func edit(_ index: Int?) {
        guard let index, let effect = document.creature(member)?.effects[safe: index] else { return }
        editing = EffectEditRequest(index: index, effect: effect)
    }

    private func duplicate(_ ids: Set<Int>) {
        guard let effects = document.creature(member)?.effects else { return }
        let copies = ids.sorted().compactMap { effects[safe: $0] }
        guard let last = ids.max(), !copies.isEmpty else { return }
        report(document.insertEffects(copies, member: member, after: last))
        selection = Set(last + 1 ... last + copies.count)
    }

    private func remove(_ ids: Set<Int>) {
        guard !ids.isEmpty else { return }
        document.removeEffects(ids, member: member)
        selection = []
    }

    @discardableResult private func copy() -> [NSItemProvider] {
        guard let text = document.effectClipboardText(selection, member: member) else { return [] }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return [NSItemProvider(object: text as NSString)]
    }

    @discardableResult private func cut() -> [NSItemProvider] {
        let providers = copy()
        if !providers.isEmpty { remove(selection) }
        return providers
    }

    private func paste() {
        let after = selection.max()
        let before = effectCount
        report(document.pasteEffects(NSPasteboard.general.string(forType: .string), member: member, after: after))
        let added = effectCount - before
        if message == nil, added > 0 {
            let start = after.map { $0 + 1 } ?? before
            selection = Set(start ..< start + added)
        }
    }

    private func report(_ problem: String?) {
        guard let problem else { return }
        message = problem
        NSSound.beep()
    }
}

/// An effect being edited (`index`) or added (nil).
struct EffectEditRequest: Identifiable {
    let id = UUID()
    let index: Int?
    let effect: Effect
}
