import Foundation

/// Save-wide views: the journal and the global variables.
public struct SaveDetails: Sendable, Equatable {
    public enum JournalKind: String, Sendable, CaseIterable {
        case quest = "Quest"
        case completed = "Completed quest"
        case info = "Information"
        case note = "Note"

        public var title: String {
            switch self {
            case .quest: String(localized: "Quest", bundle: .module)
            case .completed: String(localized: "Completed quest", bundle: .module)
            case .info: String(localized: "Information", bundle: .module)
            case .note: String(localized: "Note", bundle: .module)
            }
        }
    }

    public struct JournalRow: Identifiable, Sendable, Equatable {
        /// The entry's position in the GAM's journal.
        public let id: Int
        public let chapter: Int
        public let kind: JournalKind
        public let text: String
        /// When the entry was added, in ticks (game time × 15: every fixture's entries sit a few
        /// ticks below its game time × 15; the IESDP says seconds).
        public let time: UInt32
        public let strref: StrRef

        /// "Day 3, hour 14", as the game counts days (from 0).
        public var timeText: String { SaveDetails.timeText(ticks: time) }
    }

    /// Ticks as "Day d, hour h": 15 ticks per game-time unit, 300 units per hour.
    public static func timeText(ticks: UInt32) -> String {
        let hours = Int(ticks) / 15 / 300
        return String(localized: "Day \(hours / 24), hour \(hours % 24)", bundle: .module)
    }

    public struct VariableRow: Identifiable, Sendable, Equatable {
        public var id: String { name }
        public let name: String
        public let value: Int32
    }

    public let journal: [JournalRow]
    /// Sorted by name.
    public let variables: [VariableRow]

    public init(gam: GAM, text: GameText?, overrides: TOH? = nil) {
        var journal: [JournalRow] = []
        for (i, entry) in gam.journal.enumerated() {
            let body = text?.string(entry.text, overrides: overrides) ?? overrides?.string(entry.text)
            journal.append(JournalRow(id: i, chapter: Int(entry.chapter), kind: Self.kind(entry.section),
                                      text: body ?? String(localized: "Journal entry #\(String(entry.text))", bundle: .module), time: entry.time, strref: entry.text))
        }
        self.journal = journal
        variables = gam.globals.map { VariableRow(name: $0.name, value: $0.intValue) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Journal section bits (IESDP GAM journal 0x0A): 0 quest, 1 completed, 2 info; none = note.
    static func kind(_ section: UInt8) -> JournalKind {
        if section & 0x2 != 0 { return .completed }
        if section & 0x1 != 0 { return .quest }
        if section & 0x4 != 0 { return .info }
        return .note
    }
}
