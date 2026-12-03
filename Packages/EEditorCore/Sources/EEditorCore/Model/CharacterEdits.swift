import Foundation

/// Why a party member couldn't be edited.
public enum CharacterEditError: Error, Equatable, LocalizedError {
    case noSuchMember(Int)
    /// The creature is kept as raw bytes (it didn't parse) or there's none.
    case creatureUnavailable(member: Int)
    /// Names can't be empty (or contain NUL).
    case nameEmpty
    /// Names are at most 32 bytes of UTF-8.
    case nameTooLong
    /// The name comes from the game's text table (joinable NPCs), not the save.
    case nameNotInSave(member: Int)

    public var errorDescription: String? {
        switch self {
        case let .noSuchMember(index): String(localized: "There's no party member \(index + 1).", bundle: .module)
        case let .creatureUnavailable(member): String(localized: "Party member \(member + 1)'s data couldn't be read, so it can't be edited.", bundle: .module)
        case .nameEmpty: String(localized: "A name can't be empty.", bundle: .module)
        case .nameTooLong: String(localized: "A name can be at most 32 bytes (fewer characters with accents or other scripts).", bundle: .module)
        case let .nameNotInSave(member): String(localized: "Party member \(member + 1)'s name comes from the game's text, so it can't be renamed in the save.", bundle: .module)
        }
    }
}

extension GAM {
    /// Changes a party member's CRE header (abilities, HP, XP…). Header fields don't change any
    /// sizes, so only the edited bytes differ when the GAM is written. Creatures that didn't
    /// parse are never edited.
    public mutating func updateCreature(partyIndex: Int, _ change: (inout CREHeader) throws -> Void) throws {
        try editCreature(partyIndex: partyIndex) { try change(&$0.header) }
    }

    /// Edits a party member's creature; nothing changes if `change` throws.
    public mutating func editCreature(partyIndex: Int, _ change: (inout CRE) throws -> Void) throws {
        guard party.indices.contains(partyIndex) else { throw CharacterEditError.noSuchMember(partyIndex) }
        guard case var .parsed(cre) = party[partyIndex].creature else {
            throw CharacterEditError.creatureUnavailable(member: partyIndex)
        }
        try change(&cre)
        party[partyIndex].creature = .parsed(cre)
    }
}

extension GAM {
    /// Whether a party member's name is stored in the save (protagonist, created characters) and
    /// so can be renamed. Joinable NPCs' names come from the text table.
    public func canRename(partyIndex: Int) -> Bool {
        party.indices.contains(partyIndex) && !party[partyIndex].npc.name.isEmpty
    }

    /// The text-table strrefs a joinable NPC's name comes from (long name, then short name;
    /// distinct, set). A save renames them by overriding those strings in its `DEFAULT.TOH`.
    public func nameStrrefs(partyIndex: Int) -> [StrRef] {
        guard party.indices.contains(partyIndex), party[partyIndex].npc.name.isEmpty,
              let header = party[partyIndex].creature.cre?.header else { return [] }
        var refs: [StrRef] = []
        for ref in [header.longName, header.shortName] where ref != 0xFFFF_FFFF && ref != 0 && !refs.contains(ref) {
            refs.append(ref)
        }
        return refs
    }

    /// Renames a party member whose name is stored in the save.
    public mutating func renameCharacter(partyIndex: Int, to name: String) throws {
        guard party.indices.contains(partyIndex) else { throw CharacterEditError.noSuchMember(partyIndex) }
        guard canRename(partyIndex: partyIndex) else { throw CharacterEditError.nameNotInSave(member: partyIndex) }
        try party[partyIndex].npc.setName(name)
    }
}

extension CREHeader {
    /// Current HP as the game treats it: a signed word (−2 marks some dead creatures).
    public var currentHitPoints: Int16 {
        get { Int16(bitPattern: currentHP) }
        set { currentHP = UInt16(bitPattern: newValue) }
    }

    /// GENDER.IDS value. The CRE has it twice (0x237 and 0x275); they agree except for a few
    /// non-human creatures, so 0x237 follows only when it agreed before.
    public var editableGender: UInt8 {
        get { gender }
        set {
            if sex == gender { sex = newValue }
            gender = newValue
        }
    }
}
