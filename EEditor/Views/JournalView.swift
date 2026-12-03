import AppKit
import EEditorCore
import SwiftUI

/// The journal by chapter, editable: an entry's type, chapter and time (Edit…, double-click,
/// Return), removing entries (Delete), and adding a game string as an entry. Your own notes keep
/// their text (it lives in the save's DEFAULT.TOH, which EEditor doesn't write).
struct JournalView: View {
    let rows: [SaveDetails.JournalRow]
    /// Chapters folded by the user.
    @Binding var folded: Set<Int>
    let document: SaveDocumentModel
    @State private var selection: Set<Int> = []
    @State private var editing: SaveDetails.JournalRow?
    /// Adding an entry, to this chapter.
    @State private var addingTo: AddRequest?

    var body: some View {
        let changes = document.journalChanges
        let editedChapters = document.journalEditedChapters
        let chapterRange = document.journalChapters
        VStack(spacing: 0) {
            if rows.isEmpty {
                ContentUnavailableView("The journal is empty", systemImage: "book.closed",
                                       description: Text("Add an entry with + below."))
                    .frame(maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    // Headers are rows, not section headers: List pins section headers and draws a
                    // line under the pinned one.
                    ForEach(chapters, id: \.self) { chapter in
                        let isExpanded = Set.expandedBinding($folded, for: chapter)
                        SectionHeader(title: chapterRange == nil ? String(localized: "Entries") : String(localized: "Chapter \(chapter)"), isExpanded: isExpanded,
                                      isEdited: editedChapters.contains(chapter))
                            .listHeaderRow()
                        if isExpanded.wrappedValue {
                            ForEach(rows.filter { $0.chapter == chapter }) { row in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    EditedDot(changes.changed.contains(row.id))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("\(row.kind.title) · \(row.timeText)").font(.caption).foregroundStyle(.secondary)
                                        Text(row.text)
                                    }
                                }
                                .padding(.vertical, 4)
                                .tag(row.id)
                            }
                            Button(chapterRange == nil ? "Add Entry…" : "Add Entry to Chapter \(chapter)…", systemImage: "plus.circle") {
                                addingTo = AddRequest(chapter: chapter)
                            }
                            .buttonStyle(.borderless)
                            .padding(.vertical, 2)
                        }
                    }
                }
                .contextMenu(forSelectionType: Int.self) { ids in
                    Button("Edit Entry…") { edit(ids.first) }.disabled(ids.count != 1)
                    Button(ids.count == 1 ? "Remove Entry" : "Remove \(ids.count) Entries") { remove(ids) }
                } primaryAction: { ids in
                    if ids.count == 1 { edit(ids.first) }
                }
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
            Divider()
            HStack(spacing: 10) {
                Group {
                    if changes.removed > 0 {
                        Text(changes.removed == 1 ? "1 entry removed" : "\(changes.removed) entries removed")
                    } else {
                        Text(rows.count == 1 ? "1 entry" : "\(rows.count) entries")
                    }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                ActionBarButton(title: String(localized: "Add Entry…"), symbol: "plus", help: String(localized: "Add a game string as an entry"), enabled: true) {
                    let latest = rows.map(\.chapter).max() ?? chapterRange?.lowerBound ?? 0
                    addingTo = AddRequest(chapter: chapterRange.map { min(max(latest, $0.lowerBound), $0.upperBound) } ?? latest)
                }
                ActionBarButton(title: String(localized: "Edit Entry…"), symbol: "square.and.pencil",
                                help: String(localized: "Edit the entry (double-click, Return)"),
                                enabled: selection.count == 1) { edit(selection.first) }
                ActionBarButton(title: String(localized: "Remove"), symbol: "minus", help: String(localized: "Remove (Delete)"), enabled: !selection.isEmpty) {
                    remove(selection)
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .sheet(item: $editing) { row in
            JournalEntryEditor(row: row, chapters: chapterRange) { chapter, kind, time in
                _ = document.updateJournalEntry(row.id, chapter: chapter, kind: kind, time: time)
            }
        }
        .sheet(item: $addingTo) { request in
            JournalEntryPicker(document: document, chapter: request.chapter, chapters: chapterRange, time: document.journalTimeNow) {
                selection = [rows.count] // the new entry, at the end
            }
        }
    }

    private var chapters: [Int] { Set(rows.map(\.chapter)).sorted() }

    struct AddRequest: Identifiable {
        let id = UUID()
        let chapter: Int
    }

    private func edit(_ id: Int?) {
        editing = id.flatMap { id in rows.first { $0.id == id } }
    }

    private func remove(_ ids: Set<Int>) {
        guard !ids.isEmpty else { return }
        document.removeJournalEntries(ids)
        selection = []
    }
}

/// The kinds an entry from the game's text can be.
private let entryKinds: [SaveDetails.JournalKind] = [.quest, .completed, .info]

/// Type, chapter, day and hour of an entry (minutes kept); the text is the game's.
struct JournalEntryEditor: View {
    let row: SaveDetails.JournalRow
    /// The chapters the game's journal shows; nil when it has none (PST:EE).
    let chapters: ClosedRange<Int>?
    let done: (Int, SaveDetails.JournalKind, UInt32) -> Void
    @State private var kind: SaveDetails.JournalKind
    @State private var chapter: Int
    @State private var time: JournalTime
    @Environment(\.dismiss) private var dismiss

    init(row: SaveDetails.JournalRow, chapters: ClosedRange<Int>?, done: @escaping (Int, SaveDetails.JournalKind, UInt32) -> Void) {
        self.row = row
        self.chapters = chapters
        self.done = done
        _kind = State(initialValue: row.kind)
        _chapter = State(initialValue: row.chapter)
        _time = State(initialValue: JournalTime(ticks: row.time))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Journal Entry").font(.headline)
            ScrollView {
                Text(row.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 150)
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            Form {
                if row.kind == .note {
                    LabeledContent("Type", value: String(localized: "Note (your own; stays a note)"))
                } else {
                    Picker("Type", selection: $kind) {
                        ForEach(entryKinds, id: \.self) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                }
                if let chapters {
                    // An entry outside the game's chapters keeps its own.
                    LabeledContent("Chapter") {
                        NumberField(title: String(localized: "Chapter"), value: $chapter,
                                    range: min(chapters.lowerBound, row.chapter) ... max(chapters.upperBound, row.chapter), width: 50)
                    }
                }
                JournalTimeFields(time: $time)
                LabeledContent("Text", value: String(localized: "String \(String(row.strref))"))
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    done(chapter, kind, time.ticks)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 460)
    }
}

/// An entry's time as day and hour; the part of the hour is kept as it was.
struct JournalTime: Equatable {
    var day: Int
    var hour: Int
    let remainder: UInt32

    private static let hourTicks: UInt32 = 300 * 15

    init(ticks: UInt32) {
        let hours = Int(ticks / Self.hourTicks)
        day = hours / 24
        hour = hours % 24
        remainder = ticks % Self.hourTicks
    }

    var ticks: UInt32 { UInt32(clamping: (day * 24 + hour) * Int(Self.hourTicks)) &+ remainder }
}

private struct JournalTimeFields: View {
    @Binding var time: JournalTime

    var body: some View {
        LabeledContent("Time") {
            HStack(spacing: 6) {
                Text("Day").foregroundStyle(.secondary)
                NumberField(title: String(localized: "Day"), value: $time.day, range: 0 ... 2_000, width: 50)
                Text("hour").foregroundStyle(.secondary)
                NumberField(title: String(localized: "Hour"), value: $time.hour, range: 0 ... 23, width: 36)
            }
        }
    }
}

/// Finds a game string to add as an entry: any of the game's text can be a journal entry, since
/// the game's own entries are ordinary strings.
struct JournalEntryPicker: View {
    let document: SaveDocumentModel
    let chapters: ClosedRange<Int>?
    let added: () -> Void
    @State private var search = ""
    @State private var results: [(strref: StrRef, text: String)] = []
    @State private var isSearching = false
    @State private var chosen: StrRef?
    @State private var kind: SaveDetails.JournalKind = .quest
    @State private var chapter: Int
    @State private var time: JournalTime
    @Environment(\.dismiss) private var dismiss

    init(document: SaveDocumentModel, chapter: Int, chapters: ClosedRange<Int>?, time: UInt32, added: @escaping () -> Void) {
        self.document = document
        self.chapters = chapters
        self.added = added
        _chapter = State(initialValue: chapter)
        _time = State(initialValue: JournalTime(ticks: time))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add a Journal Entry").font(.headline)
            HStack {
                TextField("Search the game's text (words or a string number)", text: $search)
                    .textFieldStyle(.roundedBorder)
                if isSearching { ProgressView().controlSize(.small) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(results, id: \.strref) { result in
                        Button { chosen = result.strref } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(result.strref)").monospacedDigit().foregroundStyle(.secondary)
                                    .frame(width: 64, alignment: .trailing)
                                Text(result.text).lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 4)
                            .padding(.horizontal, 6)
                            .background(chosen == result.strref ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.clear),
                                        in: RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 260)
            .overlay {
                if results.isEmpty, !isSearching {
                    Text(search.isEmpty ? "Type a few words from the entry." : "Nothing found.").foregroundStyle(.secondary)
                }
            }
            Form {
                Picker("Type", selection: $kind) {
                    ForEach(entryKinds, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                if let chapters {
                    LabeledContent("Chapter") { NumberField(title: String(localized: "Chapter"), value: $chapter, range: chapters, width: 50) }
                }
                JournalTimeFields(time: $time)
            }
            HStack {
                Text("At most 200 matches are listed; more words narrow it down.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") {
                    guard let chosen else { return }
                    document.addJournalEntry(strref: chosen, chapter: chapter, kind: kind, time: time.ticks)
                    added()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen == nil)
            }
        }
        .padding(16)
        .frame(width: 620)
        .task(id: search) {
            // Waits for typing to pause; a newer search cancels this one.
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            isSearching = true
            let found = await document.searchGameText(search)
            guard !Task.isCancelled else { return }
            results = found
            isSearching = false
        }
    }
}
