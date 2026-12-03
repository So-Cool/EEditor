import Foundation

public enum SaveEditError: Error, Equatable, LocalizedError {
    case noSuchJournalEntry(Int)
    case variableExists(String)
    case badVariableName

    public var errorDescription: String? {
        switch self {
        case let .noSuchJournalEntry(index): String(localized: "There's no journal entry \(index + 1).", bundle: .module)
        case let .variableExists(name): String(localized: "There's already a variable \(name).", bundle: .module)
        case .badVariableName: String(localized: "A variable name needs 1–32 letters, digits or underscores.", bundle: .module)
        }
    }
}

/// GLOBAL variables and journal entries (IESDP GAM V2.0 variables and journal).
extension GAM {
    public func globalIndex(_ name: String) -> Int? {
        globals.firstIndex { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Sets a variable's value (other bytes kept), or adds the variable.
    public mutating func setGlobal(_ name: String, _ value: Int32) throws {
        if let index = globalIndex(name) {
            globals[index].intValue = value
        } else {
            guard Self.isValidVariableName(name) else { throw SaveEditError.badVariableName }
            globals.append(GameVariable(name: name, value: value))
        }
    }

    /// Adds a variable; refused if one of that name (in any case) exists.
    public mutating func addGlobal(_ name: String, _ value: Int32) throws {
        guard globalIndex(name) == nil else { throw SaveEditError.variableExists(name.uppercased()) }
        try setGlobal(name, value)
    }

    public mutating func removeGlobal(_ name: String) {
        if let index = globalIndex(name) { globals.remove(at: index) }
    }

    /// 1–32 ASCII letters, digits, underscores and the other characters seen in game names
    /// (e.g. `4002_SPAWN`, `CHAPTER_BREAK_0`).
    public static func isValidVariableName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 32 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-#".contains($0)) }
    }

    /// The journal section for a kind (IESDP GAM journal 0x0A).
    public static func journalSection(_ kind: SaveDetails.JournalKind) -> UInt8 {
        switch kind {
        case .quest: 1
        case .completed: 2
        case .info: 4
        case .note: 0
        }
    }

    /// Changes an entry's chapter, kind and time (ticks). A user note stays a note.
    public mutating func updateJournal(at index: Int, chapter: UInt8, kind: SaveDetails.JournalKind, time: UInt32) throws {
        guard journal.indices.contains(index) else { throw SaveEditError.noSuchJournalEntry(index) }
        journal[index].chapter = chapter
        journal[index].time = time
        if journal[index].section != 0, kind != .note { journal[index].section = Self.journalSection(kind) }
    }

    public mutating func removeJournal(at indices: [Int]) throws {
        if let bad = indices.first(where: { !journal.indices.contains($0) }) { throw SaveEditError.noSuchJournalEntry(bad) }
        for index in Set(indices).sorted(by: >) { journal.remove(at: index) }
    }

    /// Adds an entry with a game string, as the game writes them: read by 255, text from the
    /// game's TLK (location 255). `time` is in ticks (game time × 15).
    public mutating func addJournal(strref: StrRef, chapter: UInt8, kind: SaveDetails.JournalKind, time: UInt32) {
        journal.append(JournalEntry(text: strref, time: time, chapter: chapter, readBy: 0xFF,
                                    section: Self.journalSection(kind == .note ? .info : kind), location: 0xFF))
    }
}

extension GameText {
    /// Game strings containing `query` (case-insensitive), in strref order, at most `limit`; a
    /// number also finds that strref, first. Stops early when its task is cancelled (a newer
    /// search replaced it): a word found nowhere means reading all of `dialog.tlk`.
    public func searchStrings(_ query: String, limit: Int = 200) -> [(strref: StrRef, text: String)] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let tlk, !query.isEmpty else { return [] }
        var found: [(strref: StrRef, text: String)] = []
        if let number = StrRef(query), let text = try? tlk.string(number), !text.isEmpty { found.append((number, text)) }
        for strref in 0 ..< StrRef(tlk.count) where found.count < limit {
            if strref % 1024 == 0, Task.isCancelled { return found }
            guard let text = try? tlk.string(strref), text.range(of: query, options: .caseInsensitive) != nil else { continue }
            found.append((strref, text))
        }
        return found
    }
}

extension GAM {
    /// Sets the party's reputation (×10, as stored) and the protagonist's own copy (CRE 0x44,
    /// the party-order-0 member): every fixture keeps the two equal; other members keep theirs.
    public mutating func setReputation(_ value: UInt32) {
        header.partyReputation = value
        guard let protagonist = party.indices.min(by: { party[$0].npc.partyOrder < party[$1].npc.partyOrder }) else { return }
        try? updateCreature(partyIndex: protagonist) { $0.reputation = UInt8(clamping: value) }
    }
}
