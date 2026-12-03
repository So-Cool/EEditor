import AppKit
import EEditorCore
import SwiftUI

/// The save's GLOBAL variables:
/// values edited in place (select a row), variables added and removed (Delete),
/// sortable by name or value and filtered by name.
/// Takes the model as a parameter (Table cells are hosted without the environment).
struct VariablesView: View {
    let rows: [SaveDetails.VariableRow]
    let document: SaveDocumentModel
    @State private var search = ""
    @State private var selection: Set<String> = []
    @State private var sortOrder = [KeyPathComparator(\SaveDetails.VariableRow.name)]
    @State private var isAdding = false

    /// The rows come sorted by name: sorted again only for another order (thousands of rows,
    /// and the body runs on every selection change).
    private var shown: [SaveDetails.VariableRow] {
        sortOrder == [KeyPathComparator(\SaveDetails.VariableRow.name)] ? filtered : filtered.sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            Table(shown, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("") { EditedDot(document.isVariableEdited($0.name)) }.width(10)
                TableColumn("Name", value: \.name) { Text($0.name).textSelection(.enabled) }
                TableColumn("Value", value: \.value) { row in
                    // A field only on the selected row: thousands of AppKit fields made the table crawl.
                    if selection == [row.name] {
                        NumberField(title: row.name, value: Binding(get: { Int(row.value) }, set: { document.setVariable(row.name, $0) }),
                                    range: Int(Int32.min) ... Int(Int32.max), width: 90, showsStepper: false)
                    } else {
                        Text("\(row.value)").monospacedDigit()
                    }
                }
                .width(min: 100, ideal: 110)
            }
            .searchable(text: $search, prompt: "Filter variables")
            .contextMenu(forSelectionType: String.self) { names in
                Button(names.count == 1 ? "Remove Variable" : "Remove \(names.count) Variables") { remove(names) }
            }
            .onDeleteCommand { remove(selection) }
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                guard !selection.isEmpty else { return .ignored }
                remove(selection)
                return .handled
            }
            Divider()
            HStack(spacing: 10) {
                Group {
                    if document.removedVariableCount > 0 {
                        let removed = document.removedVariableCount
                        Text(removed == 1 ? "1 variable removed" : "\(removed) variables removed")
                    } else {
                        Text("\(rows.count) variables")
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                ActionBarButton(title: String(localized: "Add Variable…"), symbol: "plus", help: String(localized: "Add a variable"), enabled: true) { isAdding = true }
                ActionBarButton(title: String(localized: "Remove"), symbol: "minus", help: String(localized: "Remove (Delete)"), enabled: !selection.isEmpty) { remove(selection) }
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .sheet(isPresented: $isAdding) {
            NewVariableSheet(document: document) { selection = [$0] }
        }
    }

    private var filtered: [SaveDetails.VariableRow] {
        search.isEmpty ? rows : rows.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private func remove(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        document.removeVariables(names)
        selection = []
    }
}

/// A name and a value for a new GLOBAL variable.
private struct NewVariableSheet: View {
    let document: SaveDocumentModel
    let added: (String) -> Void
    @State private var name = ""
    @State private var value = 1
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces).uppercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Variable").font(.headline)
            Form {
                TextField("Name", text: $name, prompt: Text("e.g. MY_QUEST"))
                LabeledContent("Value") {
                    NumberField(title: String(localized: "Value"), value: $value, range: Int(Int32.min) ... Int(Int32.max), width: 100)
                }
            }
            Group {
                if let problem {
                    Text(problem).foregroundStyle(.orange)
                } else if document.saveDetails?.variables.contains(where: { $0.name == trimmed }) == true {
                    Text("There's already a variable \(trimmed).").foregroundStyle(.orange)
                } else {
                    Text("GLOBAL variables, as scripts read them; names are upper case, up to 32 characters.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    if let reason = document.addVariable(trimmed, value) {
                        problem = reason
                        NSSound.beep()
                    } else {
                        added(trimmed)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(trimmed.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 380)
    }
}
