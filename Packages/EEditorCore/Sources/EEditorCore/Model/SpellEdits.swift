import Foundation

/// Why a spell edit couldn't be made.
public enum SpellEditError: Error, Equatable, LocalizedError {
    /// The creature has no memorization row for this level and type.
    case noSuchLevel(level: Int, type: UInt16)
    case levelFull(level: Int)
    /// The spellbook already has this spell at that level and type.
    case alreadyKnown(String)
    case noSuchSpell(Int)
    /// The memorized spells aren't laid out as one contiguous run per row in table order, so
    /// EEditor won't rearrange them.
    case unusualLayout

    public var errorDescription: String? {
        switch self {
        case let .noSuchLevel(level, _): String(localized: "There's no spell level \(level + 1) for this kind of spell.", bundle: .module)
        case let .levelFull(level): String(localized: "All level \(level + 1) slots are already filled.", bundle: .module)
        case let .alreadyKnown(resref): String(localized: "\(resref) is already in the spellbook.", bundle: .module)
        case let .noSuchSpell(index): String(localized: "There's no spell \(index + 1).", bundle: .module)
        case .unusualLayout: String(localized: "This character's memorized spells are stored in an unusual way, so EEditor leaves them alone.", bundle: .module)
        }
    }
}

/// Spellbook edits on a creature. The memorization table (17 rows: priest 1–7, wizard 1–9,
/// innate) points at runs of memorized spells; every edit keeps those runs contiguous and in
/// table order and recomputes each row's start and count. Prepared casters (and innate abilities)
/// have one memorized entry per prepared spell; spontaneous casters (sorcerers, shamans) repeat
/// every known spell once per slot, with the same number ready for each. Innate abilities have
/// one entry per use, and the game keeps the innate row's slot count equal to its number of uses,
/// so edits keep it in step. Bit 0 of a memorized spell's flags means ready (castable); other
/// bits are kept.
/// See docs/format-notes.md ("Spells").
extension CRE {
    /// The CRE spellbook type of innate abilities.
    static let innateType: UInt16 = 2

    /// The memorization row for a level (0-based) and type, if the creature has one.
    public func memorizationRow(level: Int, type: UInt16) -> Int? {
        memorizationInfo.firstIndex { Int($0.level) == level && $0.type == type }
    }

    /// The memorized spells of a row.
    public func memorized(row: Int) -> ArraySlice<MemorizedSpell> {
        guard memorizationInfo.indices.contains(row) else { return [] }
        let info = memorizationInfo[row]
        let first = min(Int(info.firstMemorizedIndex), memorizedSpells.count)
        return memorizedSpells[first ..< min(first + Int(info.memorizedCount), memorizedSpells.count)]
    }

    /// Adds a spell to the spellbook. For a spontaneous caster's type (`spontaneous`), it also
    /// gets one memorized entry per cast: `copies` (the game's casts per day, items included), else
    /// as many as the level's other spells have, else the stored slots; as many ready as the
    /// level's other spells (all, if it's the first). An innate ability gets one ready use.
    public mutating func addKnownSpell(_ resref: ResRef, level: Int, type: UInt16, spontaneous: Bool, copies: Int? = nil) throws {
        if type == Self.innateType { try addInnateRowIfMissing(level: level) }
        guard let row = memorizationRow(level: level, type: type) ?? (spontaneous ? nil : -1) else {
            throw SpellEditError.noSuchLevel(level: level, type: type)
        }
        guard let storedLevel = UInt16(exactly: level) else { throw SpellEditError.noSuchLevel(level: level, type: type) }
        let spell = KnownSpell(resource: resref, level: storedLevel, type: type)
        guard !knownSpells.contains(where: { $0.resource.matches(resref) && $0.level == storedLevel && $0.type == type }) else {
            throw SpellEditError.alreadyKnown(resref.name)
        }
        // In the engine's order, by type then level (every fixture creature).
        let position = knownSpells.lastIndex { ($0.type, $0.level) <= (type, storedLevel) }.map { $0 + 1 } ?? 0
        knownSpells.insert(spell, at: position)
        if type == Self.innateType, row >= 0 {
            try editRuns { runs in runs[row].append(MemorizedSpell(resource: resref, flags: 0x1)) }
            return
        }
        guard spontaneous, row >= 0 else { return }
        let slots = copies ?? copiesPerSpell(row: row) ?? Int(memorizationInfo[row].memorizable)
        let ready = min(readyPerSpell(row: row) ?? slots, slots)
        try editRuns { runs in
            runs[row] += (0 ..< slots).map { MemorizedSpell(resource: resref, flags: $0 >= slots - ready ? 0x1 : 0) }
        }
    }

    /// Removes a spell from the spellbook, and its memorized entries at that level and type, so
    /// nothing unknown stays castable.
    public mutating func removeKnownSpell(at index: Int) throws {
        guard knownSpells.indices.contains(index) else { throw SpellEditError.noSuchSpell(index) }
        let spell = knownSpells[index]
        if let row = memorizationRow(level: Int(spell.level), type: spell.type) {
            try editRuns { runs in runs[row].removeAll { $0.resource == spell.resource } }
        }
        knownSpells.remove(at: index)
    }

    /// Memorizes a spell (prepared casters) or adds a use (innate abilities): one more entry.
    /// Prepared levels refuse it when their slots (after effects, plus `extraSlots` such as the
    /// Wisdom bonus the game adds at runtime) are all filled; innate uses have no limit.
    public mutating func memorize(_ resref: ResRef, level: Int, type: UInt16, ready: Bool = true, extraSlots: Int = 0) throws {
        if type == Self.innateType { try addInnateRowIfMissing(level: level) }
        guard let row = memorizationRow(level: level, type: type) else { throw SpellEditError.noSuchLevel(level: level, type: type) }
        let info = memorizationInfo[row]
        let slots = Int(max(info.memorizable, info.memorizableAfterEffects)) + extraSlots
        guard type == Self.innateType || Int(info.memorizedCount) < slots else {
            throw SpellEditError.levelFull(level: level)
        }
        try editRuns { runs in runs[row].append(MemorizedSpell(resource: resref, flags: ready ? 0x1 : 0)) }
    }

    /// Replaces a memorized entry's spell, keeping its flags.
    public mutating func replaceMemorized(at index: Int, with resref: ResRef) throws {
        guard memorizedSpells.indices.contains(index) else { throw SpellEditError.noSuchSpell(index) }
        memorizedSpells[index].resource = resref
    }

    /// Forgets one memorized entry.
    public mutating func forget(memorizedIndex index: Int) throws {
        guard memorizedSpells.indices.contains(index) else { throw SpellEditError.noSuchSpell(index) }
        guard let row = memorizationInfo.indices.first(where: { memorized(row: $0).indices.contains(index) }) else {
            throw SpellEditError.unusualLayout
        }
        let offset = index - Int(memorizationInfo[row].firstMemorizedIndex)
        try editRuns { runs in runs[row].remove(at: offset) }
    }

    /// Marks a memorized entry ready (castable) or spent; other flag bits are kept.
    public mutating func setReady(_ ready: Bool, memorizedIndex index: Int) throws {
        guard memorizedSpells.indices.contains(index) else { throw SpellEditError.noSuchSpell(index) }
        memorizedSpells[index].flags = ready ? memorizedSpells[index].flags | 0x1 : memorizedSpells[index].flags & ~0x1
    }

    /// Spontaneous casters: makes exactly `castsLeft` of each spell's entries ready at a level.
    /// With `copies` (the game's casts per day, items included), every spell first gets that many
    /// entries, as the game writes them after resting (ToB "slept" save, Ring of Acuity: 8 copies
    /// per level-2 spell with 6 stored slots); it never goes below the stored slots.
    public mutating func setCastsLeft(_ castsLeft: Int, level: Int, type: UInt16, copies: Int? = nil) throws {
        guard let row = memorizationRow(level: level, type: type) else { throw SpellEditError.noSuchLevel(level: level, type: type) }
        let stored = Int(memorizationInfo[row].memorizable)
        try editRuns { runs in
            if let copies { runs[row] = Self.resized(runs[row], copies: max(copies, stored)) }
            var seen: [ResRef: Int] = [:]
            let counts = Dictionary(runs[row].map { ($0.resource, 1) }, uniquingKeysWith: +)
            for i in runs[row].indices {
                let resref = runs[row][i].resource
                let position = seen[resref, default: 0]
                seen[resref] = position + 1
                // Spent entries first, then ready ones, as the game keeps them.
                let ready = position >= counts[resref]! - castsLeft
                runs[row][i].flags = ready ? runs[row][i].flags | 0x1 : runs[row][i].flags & ~0x1
            }
        }
    }

    /// Every memorized spell ready, current HP at the base maximum, no fatigue or intoxication.
    /// Not "rest": no time passes, and effects and everything else stay as they are. `spontaneousCopies`
    /// (row → the game's casts per day) also gives each spontaneous spell its full number of
    /// copies, as resting does, so casts added by items are refilled too.
    public mutating func healAndRefill(spontaneousCopies: [Int: Int] = [:]) {
        if !spontaneousCopies.isEmpty {
            let stored = memorizationInfo.map { Int($0.memorizable) }
            try? editRuns { runs in
                for (row, copies) in spontaneousCopies where runs.indices.contains(row) {
                    runs[row] = Self.resized(runs[row], copies: max(copies, stored[row]))
                }
            }
        }
        for i in memorizedSpells.indices { memorizedSpells[i].flags |= 0x1 }
        header.currentHitPoints = max(header.currentHitPoints, Int16(clamping: Int(header.maxHP)))
        header.fatigue = 0
        header.intoxication = 0
    }

    /// How many entries each spell has at a spontaneous level (the most of any spell; nil if none).
    public func copiesPerSpell(row: Int) -> Int? {
        Dictionary(memorized(row: row).map { ($0.resource, 1) }, uniquingKeysWith: +).values.max()
    }

    /// A spontaneous run with exactly `copies` entries per spell, spells in their first order and
    /// each spell's entries together. New entries are spent and go first (spent before ready, as
    /// the game keeps them) with the spell's other flag bits; extra entries are dropped from the
    /// front, spent ones first.
    static func resized(_ run: [MemorizedSpell], copies: Int) -> [MemorizedSpell] {
        var order: [ResRef] = []
        var bySpell: [ResRef: [MemorizedSpell]] = [:]
        for entry in run {
            if bySpell[entry.resource] == nil { order.append(entry.resource) }
            bySpell[entry.resource, default: []].append(entry)
        }
        return order.flatMap { resref -> [MemorizedSpell] in
            var entries = bySpell[resref]!.sorted { ($0.flags & 0x1) < ($1.flags & 0x1) } // stable: spent first
            let template = (entries.first?.flags ?? 0) & ~0x1
            if entries.count < copies {
                entries.insert(contentsOf: repeatElement(MemorizedSpell(resource: resref, flags: template), count: copies - entries.count), at: 0)
            } else if entries.count > copies {
                entries.removeFirst(entries.count - copies)
            }
            return entries
        }
    }

    /// How many entries of each spell are ready at a spontaneous level (nil if it has none).
    public func readyPerSpell(row: Int) -> Int? {
        let entries = memorized(row: row)
        guard let first = entries.first?.resource else { return nil }
        return entries.filter { $0.resource == first && $0.flags & 0x1 != 0 }.count
    }

    /// Splits the memorized spells into one run per row, applies the change, and joins them again
    /// in table order. Each row's start is the running total of the rows before it, empty rows
    /// included, which is how the game writes it (every fixture creature). Innate rows whose slot
    /// counts equalled their number of uses keep them equal; any other slot values are left alone.
    /// A creature without an innate abilities row (two in the fixtures) gets one, after the
    /// others as the engine places it, with no slots yet: uses then set them (`editRuns`).
    mutating func addInnateRowIfMissing(level: Int) throws {
        guard memorizationRow(level: level, type: Self.innateType) == nil, let storedLevel = UInt16(exactly: level) else { return }
        try editRuns { _ in }  // the layout check, before anything changes
        memorizationInfo.append(MemorizationInfo(level: storedLevel, memorizable: 0, memorizableAfterEffects: 0, type: Self.innateType,
                                                 firstMemorizedIndex: UInt32(memorizedSpells.count), memorizedCount: 0))
    }

    mutating func editRuns(_ change: (inout [[MemorizedSpell]]) throws -> Void) throws {
        var start = 0
        for info in memorizationInfo {
            guard Int(info.firstMemorizedIndex) == start else { throw SpellEditError.unusualLayout }
            start += Int(info.memorizedCount)
        }
        guard start == memorizedSpells.count else { throw SpellEditError.unusualLayout }
        let slotsFollowUses = memorizationInfo.map {
            $0.type == Self.innateType && $0.memorizable == $0.memorizedCount && $0.memorizableAfterEffects == $0.memorizedCount
        }
        var runs = memorizationInfo.indices.map { Array(memorized(row: $0)) }
        try change(&runs)
        start = 0
        for row in memorizationInfo.indices {
            memorizationInfo[row].firstMemorizedIndex = UInt32(start)
            memorizationInfo[row].memorizedCount = UInt32(runs[row].count)
            if slotsFollowUses[row] {
                memorizationInfo[row].memorizable = UInt16(clamping: runs[row].count)
                memorizationInfo[row].memorizableAfterEffects = UInt16(clamping: runs[row].count)
            }
            start += runs[row].count
        }
        memorizedSpells = runs.flatMap { $0 }
    }
}

extension CRE {
    /// Whether two creatures hold the same things, ignoring the order of effects, known spells
    /// and each level's memorized spells. Giving back an HLA's last pick and taking it again
    /// moves its spell, uses and record to the end of their lists; the content is as saved.
    public func hasSameContent(as other: CRE) -> Bool {
        canonical() == other.canonical()
    }

    private func canonical() -> CRE {
        var copy = self
        copy.effects.sort { $0.raw.lexicographicallyPrecedes($1.raw) }
        copy.knownSpells.sort { ($0.type, $0.level, $0.resource.name) < ($1.type, $1.level, $1.resource.name) }
        try? copy.editRuns { runs in
            for row in runs.indices { runs[row].sort { ($0.resource.name, $0.flags) < ($1.resource.name, $1.flags) } }
        }
        return copy
    }
}
