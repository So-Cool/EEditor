import Foundation

/// Display values for one party member, for the read-only character sheet. Works without game
/// data (names fall back to numbers or resrefs) so a save can be shown before an install is set.
public struct PartyMemberSummary: Identifiable, Sendable, Equatable {
    public struct Ability: Equatable, Sendable {
        public let label: String
        public let value: String
    }

    /// Position in the party (0 = protagonist slot).
    public let id: Int
    public let name: String
    /// Class, with the kit if any, e.g. "Fighter (Berserker)".
    public let className: String
    public let raceName: String
    public let alignmentName: String
    public let genderName: String
    /// e.g. "7" or "1/1/1".
    public let levels: String
    /// Levels named by class where that's known, e.g. "Fighter 1 · Mage 1 · Thief 1".
    public let levelBreakdown: String
    public let xp: UInt32
    public let currentHP: Int
    /// The CRE's maximum HP before bonuses (e.g. Constitution), so current HP can exceed it.
    public let baseMaxHP: Int
    public let armorClass: Int
    public let thac0: Int
    public let attacks: Int
    public let abilities: [Ability]
    /// Death, wands, polymorph, breath, spells.
    public let savingThrows: [Int]
    public let gold: UInt32
    public let reputation: Int
    /// CRE 0x3C: the large portrait's resref (nil if unset or no creature).
    public let largePortrait: ResRef?
    /// The creature is missing or couldn't be parsed; only the GAM record is available.
    public let creatureProblem: String?

    public static var savingThrowLabels: [String] {
        [String(localized: "Death", bundle: .module), String(localized: "Wands", bundle: .module),
         String(localized: "Polymorph", bundle: .module), String(localized: "Breath", bundle: .module),
         String(localized: "Spells", bundle: .module)]
    }

    /// `overrides`: the save's own strings, which rename joinable NPCs.
    public init(index: Int, character: GAMCharacter, text: GameText?, overrides: TOH? = nil) {
        id = index
        let cre = character.creature.cre
        let npcName = character.npc.name.trimmingCharacters(in: .whitespaces)
        if !npcName.isEmpty {
            name = npcName
        } else if let cre, let fromTLK = text?.string(cre.header.longName, overrides: overrides)
                    ?? text?.string(cre.header.shortName, overrides: overrides) {
            name = fromTLK
        } else {
            // Party members' CRE resrefs have their first letter replaced by "*".
            name = character.npc.creResRef.name.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
        }

        switch character.creature {
        case .parsed: creatureProblem = nil
        case let .unparsed(_, reason): creatureProblem = reason
        case .absent: creatureProblem = String(localized: "no creature data", bundle: .module)
        }

        largePortrait = cre.flatMap { $0.header.largePortrait.isEmpty ? nil : $0.header.largePortrait }

        guard let h = cre?.header else {
            className = "—"; raceName = "—"; alignmentName = "—"; genderName = "—"; levels = "—"; levelBreakdown = "—"
            xp = 0; currentHP = 0; baseMaxHP = 0; armorClass = 0; thac0 = 0; attacks = 0
            abilities = []; savingThrows = []; gold = 0; reputation = 0
            return
        }
        let baseClass = text?.className(Int(h.classID)) ?? String(localized: "Class \(String(h.classID))", bundle: .module)
        className = text?.kitName(h.kit).map { "\(baseClass) (\($0))" } ?? baseClass
        // PST:EE's RACE.IDS has no entry 0 (the Nameless One's race).
        raceName = text?.raceName(Int(h.race)) ?? (h.race == 0 && text != nil ? "—" : String(localized: "Race \(String(h.race))", bundle: .module))
        alignmentName = text?.alignmentName(Int(h.alignment)) ?? String(localized: "Alignment 0x\(String(h.alignment, radix: 16))", bundle: .module)
        genderName = text?.genderName(Int(h.gender)) ?? String(localized: "Gender \(String(h.gender))", bundle: .module)
        levels = Self.levels(h.levels, classSymbol: text?.symbol("CLASS", Int(h.classID)), game: text?.game)
        levelBreakdown = Self.levelBreakdown(levels: h.levels, classSymbol: text?.symbol("CLASS", Int(h.classID)),
                                             game: text?.game, fallback: levels)
        xp = h.xp
        currentHP = Int(h.currentHP)
        baseMaxHP = Int(h.maxHP)
        armorClass = Int(h.effectiveAC)
        thac0 = Int(Int8(bitPattern: h.thac0))
        attacks = Int(h.attacks)
        let strength = h.strength == 18 && h.strengthBonus > 0
            ? "18/\(h.strengthBonus == 100 ? "00" : String(format: "%02d", h.strengthBonus))"
            : "\(h.strength)"
        abilities = [
            Ability(label: String(localized: "STR", bundle: .module), value: strength),
            Ability(label: String(localized: "DEX", bundle: .module), value: "\(h.dexterity)"),
            Ability(label: String(localized: "CON", bundle: .module), value: "\(h.constitution)"),
            Ability(label: String(localized: "INT", bundle: .module), value: "\(h.intelligence)"),
            Ability(label: String(localized: "WIS", bundle: .module), value: "\(h.wisdom)"),
            Ability(label: String(localized: "CHA", bundle: .module), value: "\(h.charisma)"),
        ]
        savingThrows = h.savingThrows.map(Int.init)
        gold = h.gold
        reputation = Int(h.reputation)
    }

    /// "31", "6/6": one level per class. A single class's unused level bytes can hold leftovers
    /// the game ignores (Edwin's CRE: 31/1/1); PST:EE keeps fighter, mage and thief levels in all
    /// three. Without the class (no game data) every non-zero byte is shown.
    static func levels(_ bytes: [UInt8], classSymbol: String?, game: GameID?) -> String {
        var used = bytes
        if let classSymbol, game != .pstee {
            used = Array(bytes.prefix(classSymbol.split(separator: "_").count))
        }
        let nonZero = used.filter { $0 > 0 }
        return nonZero.isEmpty ? "0" : nonZero.map(String.init).joined(separator: "/")
    }

    /// Multiclass levels follow the class name's order (IESDP CRE 0x234: for FIGHTER_THIEF the
    /// first byte is the fighter level). PST:EE single-class characters carry fighter, mage and
    /// thief levels in the three bytes (assumed order; see docs/format-notes.md).
    static func levelBreakdown(levels: [UInt8], classSymbol: String?, game: GameID?, fallback: String) -> String {
        guard let classSymbol else { return fallback }
        var classes = classSymbol.split(separator: "_").map { $0.lowercased().capitalized }
        if game == .pstee, classes.count == 1, levels.filter({ $0 > 0 }).count > 1 {
            classes = ["Fighter", "Mage", "Thief"]
        }
        guard classes.count > 1 else { return fallback }
        return zip(classes, levels).filter { $0.1 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
    }

    /// Summaries for the whole party, in party order.
    public static func party(of gam: GAM, text: GameText?, overrides: TOH? = nil) -> [PartyMemberSummary] {
        gam.party.enumerated().map { PartyMemberSummary(index: $0.offset, character: $0.element, text: text, overrides: overrides) }
    }
}

extension GAM {
    /// Party members (indices into `party`) in the order the game shows them: by each NPC
    /// record's party order (GAM NPC 0x02), which needn't match the order they're stored in
    /// (a ToB save stores Edwin before Viconia with Viconia second in the party). The save's
    /// portraits (PORTRT0…) follow this order too. Ties keep the stored order.
    /// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/gam_v2.0.htm#gamv2_0_NPC
    public var partyDisplayOrder: [Int] {
        party.indices.sorted { (party[$0].npc.partyOrder, $0) < (party[$1].npc.partyOrder, $1) }
    }
}
