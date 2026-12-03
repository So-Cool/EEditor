import Foundation

/// What the spell picker needs to know about one game spell.
public struct SpellInfo: Sendable, Identifiable, Hashable {
    public var id: String { resref }
    public let resref: String
    /// The spell's name, else its resref.
    public let name: String
    /// SPL 0x1C: 1 wizard, 2 priest, 4 innate (others: psionic, song…).
    public let splType: UInt16
    /// SPL 0x34 (1-based).
    public let level: Int
    public let icon: ResRef
    /// Whether the spell has a name in the game's text (unnamed ones are usually internal).
    public let isNamed: Bool

    /// The CRE spellbook type (0 priest, 1 wizard, 2 innate), if it goes in a spellbook.
    public var spellbookType: UInt16? {
        switch splType {
        case 1: 1
        case 2: 0
        case 4: 2
        default: nil
        }
    }

    public init(resref: String, name: String, splType: UInt16, level: Int, icon: ResRef, isNamed: Bool) {
        self.resref = resref
        self.name = name
        self.splType = splType
        self.level = level
        self.icon = icon
        self.isNamed = isNamed
    }
}

extension GameText {
    /// Every spell in the game, sorted by name. Reads every SPL; call it off the main thread and
    /// keep the result.
    public func spellCatalog() -> [SpellInfo] {
        resources.names(of: .spl).compactMap(spellInfo)
            .sorted {
                switch $0.name.localizedCaseInsensitiveCompare($1.name) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: $0.resref < $1.resref
                }
            }
    }

    public func spellInfo(_ resref: String) -> SpellInfo? {
        guard let spl = try? resources.spell(resref) else { return nil }
        let name = tlk.flatMap { try? spl.name(in: $0) }.flatMap { $0.isEmpty ? nil : $0 }
        return SpellInfo(resref: resref.uppercased(), name: name ?? resref.uppercased(), splType: spl.spellType,
                         level: Int(spl.level), icon: spl.spellbookIcon, isNamed: name != nil)
    }

    /// One entry of a class's HLA table.
    public struct HighLevelAbility: Sendable, Equatable {
        public let resref: String
        /// `AP_` entries are passive: applied as effects, never in the spellbook.
        public let isPassive: Bool
        /// How many times it can be taken (`NUM_ALLOWED`); nil if the table doesn't say.
        public var numAllowed: Int? = nil
        /// Abilities it needs (`PREREQUISITE`) and ones that rule it out once taken (`EXCLUDED_BY`).
        public var prerequisites: [String] = []
        public var excludedBy: [String] = []

        public init(resref: String, isPassive: Bool, numAllowed: Int? = nil, prerequisites: [String] = [], excludedBy: [String] = []) {
            self.resref = resref
            self.isPassive = isPassive
            self.numAllowed = numAllowed
            self.prerequisites = prerequisites
            self.excludedBy = excludedBy
        }
    }

    /// A class's (or kit's) HLA table (`LUABBR.2DA` → `LU<abbr>.2DA`), `GA_` (innate ability)
    /// and `AP_` (passive) entries in table order. Multi- and dual-classes use the class's row
    /// (a Kensai dual-classed to thief has FIGHTER_THIEF's thief HLAs, not the Kensai's fighter
    /// ones); single classes use their kit's row first (Swashbuckler `Th1`). Nil when the game
    /// or class has no HLA table.
    public func highLevelAbilityTable(classID: UInt8, kit: UInt32) -> [HighLevelAbility]? {
        guard let abbreviations = try? resources.twoDA("LUABBR"), let column = abbreviations.columnIndex("ABBREV") else { return nil }
        let classSymbol = symbol("CLASS", Int(classID))
        var keys: [String] = []
        if let classSymbol, classSymbol.contains("_") { keys.append(classSymbol) }
        if let kitRow = kitRowName(kit) { keys.append(kitRow) }
        if let classSymbol { keys.append(classSymbol) }
        guard let row = keys.lazy.compactMap({ abbreviations.rowIndex($0) }).first,
              let abbreviation = abbreviations.value(rowIndex: row, columnIndex: column),
              let table = try? resources.twoDA("LU" + abbreviation.uppercased()),
              let ability = table.columnIndex("ABILITY") else { return nil }
        func abilities(_ row: Int, _ column: String) -> [String] {
            guard let index = table.columnIndex(column), let value = table.value(rowIndex: row, columnIndex: index) else { return [] }
            return value.uppercased().split(separator: ",").map { String($0.dropFirst($0.hasPrefix("GA_") || $0.hasPrefix("AP_") ? 3 : 0)) }
                .filter { $0 != "*" && !$0.isEmpty }
        }
        return table.rows.indices.compactMap { r in
            guard let value = table.value(rowIndex: r, columnIndex: ability)?.uppercased(),
                  value.hasPrefix("GA_") || value.hasPrefix("AP_") else { return nil }
            return HighLevelAbility(resref: String(value.dropFirst(3)), isPassive: value.hasPrefix("AP_"),
                                    numAllowed: table.columnIndex("NUM_ALLOWED").flatMap { table.int(rowIndex: r, columnIndex: $0) },
                                    prerequisites: abilities(r, "PREREQUISITE"), excludedBy: abilities(r, "EXCLUDED_BY"))
        }
    }

    /// The high-level abilities a class can take that go in the spellbook as innate abilities
    /// (the table's `GA_` entries). Nil when the game or class has no HLA table.
    public func highLevelAbilities(classID: UInt8, kit: UInt32) -> [String]? {
        highLevelAbilityTable(classID: classID, kit: kit)?.filter { !$0.isPassive }.map(\.resref)
    }

    /// Extra priest spell slots per level (1–7) for a Wisdom score (`MXSPLWIS.2DA`). The game adds
    /// them at runtime; saves store only the class's base slots. All zero without the table.
    public func wisdomBonusSlots(wisdom: Int) -> [Int] {
        // Rows are labelled by score, ascending; a score past the last row uses the last row.
        guard let table = try? resources.twoDA("MXSPLWIS"),
              let row = table.rows.indices.last(where: { (Int(table.rows[$0].label) ?? .max) <= wisdom })
        else { return Array(repeating: 0, count: 7) }
        return (0 ..< 7).map { table.int(rowIndex: row, columnIndex: $0) ?? 0 }
    }

    /// KITLIST's `ROWNAME` for a CRE kit value (e.g. `BERSERKER`), nil for no kit.
    func kitRowName(_ creKit: UInt32) -> String? {
        let id = Self.kitID(creKit)
        guard id != 0, id != 0x4000, let kitlist = try? resources.twoDA("KITLIST"),
              let idColumn = kitlist.columnIndex("KITIDS"), let nameColumn = kitlist.columnIndex("ROWNAME") else { return nil }
        guard let row = kitlist.rows.indices.first(where: { kitlist.int(rowIndex: $0, columnIndex: idColumn) == Int(id) }) else { return nil }
        return kitlist.value(rowIndex: row, columnIndex: nameColumn)?.uppercased()
    }
}
