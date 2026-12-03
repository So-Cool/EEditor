import Foundation

/// Everything the read-only detail tabs show about one character: inventory, spellbook,
/// stored spells (sequencers, contingencies), effects and biography. Names come from game data
/// when available; otherwise resrefs and numbers are shown.
public struct CharacterDetails: Sendable, Equatable {
    public struct InventoryRow: Identifiable, Sendable, Equatable {
        /// Slot-array index, or 1000+ for items no slot refers to.
        public let id: Int
        public let slot: String
        public let group: InventoryLayout.Group
        public let resref: String
        public let name: String
        /// Charges/quantities that are set.
        public let charges: [Int]
        public let identified: Bool
        public let stolen: Bool
        public let undroppable: Bool
        /// The slot's part in a fight ("selected 0", "launcher", "off-hand"), part of the row so a
        /// table redraws the row when the selection changes.
        public var weaponRole: String? = nil
        /// An empty slot (listed so items can be put there).
        public var isEmpty: Bool { resref.isEmpty }
    }

    public enum SpellType: Int, Sendable, CaseIterable, Comparable {
        case priest = 0, wizard = 1, innate = 2, other = 99

        init(_ raw: UInt16) { self = SpellType(rawValue: Int(raw)) ?? .other }

        public var label: String {
            switch self {
            case .priest: String(localized: "Priest", bundle: .module)
            case .wizard: String(localized: "Wizard", bundle: .module)
            case .innate: String(localized: "Innate", bundle: .module)
            case .other: String(localized: "Other", bundle: .module)
            }
        }

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public struct KnownSpell: Identifiable, Sendable, Equatable {
        public let id: Int
        public let resref: String
        public let name: String
        public let type: SpellType
        /// 1-based.
        public let level: Int
    }

    public struct MemorizedSpell: Sendable, Equatable {
        public let resref: String
        public let name: String
        public let castable: Bool
    }

    /// One spell level of one spell type, with its memorized entries.
    public struct MemorizationLevel: Identifiable, Sendable, Equatable {
        public var id: String { "\(type.rawValue)-\(level)" }
        public let type: SpellType
        public let level: Int
        /// Slots as stored in the save (the class's base number).
        public let slots: Int
        public let slotsAfterEffects: Int
        /// Priest slots the game adds for high Wisdom (`MXSPLWIS.2DA`), not stored in the save.
        public let wisdomSlots: Int
        /// Slots added by worn items and effects (opcodes 42/62; see `SlotBonuses`).
        public let itemSlots: Int
        /// Whether an item or effect doubles this level's slots.
        public let isDoubled: Bool
        /// The slots the character has in the game: stored + Wisdom + items, then doubled.
        public let totalSlots: Int
        public let spells: [MemorizedSpell]
        /// Sorcerer (wizard spells) or shaman (priest spells): the engine memorizes every known
        /// spell once per slot, and casting spends one copy of each. Decided by class, because a
        /// mage who fills every slot with one spell looks the same in the data.
        public let isSpontaneous: Bool

        /// For spontaneous casters: casts left at this level (fewest ready copies of any spell).
        public var castsLeft: Int {
            Dictionary(grouping: spells, by: \.resref).values.map { $0.filter(\.castable).count }.min() ?? 0
        }
    }

    /// A high-level ability the character has taken (opcode 313 records), with how many times.
    public struct TakenHighLevelAbility: Identifiable, Sendable, Equatable {
        public var id: String { resref }
        public let resref: String
        public let name: String
        public let count: Int
        /// Applied as effects (e.g. Use Any Item) rather than added to the spellbook.
        public let isPassive: Bool
    }

    /// Spells stored by a cast Spell Sequencer (opcode 256) or contingency (opcode 232).
    public struct StoredSpells: Identifiable, Sendable, Equatable {
        public let id: Int
        /// The spell that created it, e.g. "Spell Sequencer".
        public let source: String
        public let spells: [String]
        /// The stored spells' resrefs, parallel to `spells`.
        public let spellRefs: [String]
        /// For contingencies: when it fires.
        public let condition: String?
    }

    public struct EffectRow: Identifiable, Sendable, Equatable {
        public let id: Int
        public let opcode: UInt32
        public let name: String
        public let parameter1: Int32
        public let parameter2: Int32
        public let timing: String
        /// The timing mode's number, for sorting in the game's order rather than by name.
        public let timingValue: UInt32
        public let duration: UInt32
        public let resource: String
        public let source: String
    }

    public let inventory: [InventoryRow]
    public let knownSpells: [KnownSpell]
    public let memorization: [MemorizationLevel]
    public let storedSpells: [StoredSpells]
    public let highLevelAbilities: [TakenHighLevelAbility]
    public let effects: [EffectRow]
    public let biography: String?

    public init(character: GAMCharacter, text: GameText?, overrides: TOH? = nil) {
        guard let cre = character.creature.cre else {
            inventory = []; knownSpells = []; memorization = []; storedSpells = []; highLevelAbilities = []; effects = []; biography = nil
            return
        }
        let names = NameCache(text: text)

        // Inventory: every labelled slot (empty ones too) and any other slot that holds an item,
        // then any item no slot refers to.
        let layout = text?.inventoryLayout ?? .standard
        let itemSlotCount = max(cre.itemSlots.count - 2, 0) // the last two words are selected weapon/ability
        var rows: [InventoryRow] = []
        var referenced = Set<Int>()
        let roles = text.map { cre.weaponRoles(text: $0) } ?? [:]
        func row(id: Int, slot: String, group: InventoryLayout.Group, item: CREItem) -> InventoryRow {
            let identified = item.flags & 0x1 != 0
            return InventoryRow(
                id: id, slot: slot, group: group, resref: item.resource.name,
                name: names.item(item.resource, identified: identified),
                charges: [item.charges1, item.charges2, item.charges3].filter { $0 > 0 }.map(Int.init),
                identified: identified, stolen: item.flags & 0x4 != 0, undroppable: item.flags & 0x8 != 0,
                weaponRole: roles[id])
        }
        for index in 0 ..< itemSlotCount {
            let itemIndex = Int(cre.itemSlots[index])
            let slot = layout.slot(index)
            guard itemIndex != 0xFFFF, cre.items.indices.contains(itemIndex) else {
                if layout.slots[index] != nil {
                    rows.append(InventoryRow(id: index, slot: slot.label, group: slot.group, resref: "", name: "",
                                             charges: [], identified: false, stolen: false, undroppable: false))
                }
                continue
            }
            referenced.insert(itemIndex)
            rows.append(row(id: index, slot: slot.label, group: slot.group, item: cre.items[itemIndex]))
        }
        for (i, item) in cre.items.enumerated() where !referenced.contains(i) {
            rows.append(row(id: 1000 + i, slot: String(localized: "Not in a slot", bundle: .module), group: .other, item: item))
        }
        inventory = rows

        knownSpells = cre.knownSpells.enumerated().map { i, s in
            KnownSpell(id: i, resref: s.resource.name, name: names.spell(s.resource),
                       type: SpellType(s.type), level: Int(s.level) + 1)
        }

        let spontaneousType = Self.spontaneousSpellType(classID: cre.header.classID, text: text)
        let wisdomSlots = text?.wisdomBonusSlots(wisdom: Int(cre.header.wisdom)) ?? []
        let bonuses = text.map { cre.slotBonuses(text: $0) }
        memorization = cre.memorizationInfo.compactMap { info in
            let first = Int(info.firstMemorizedIndex)
            let end = min(first + Int(info.memorizedCount), cre.memorizedSpells.count)
            let spells = first < end ? cre.memorizedSpells[first ..< end].map {
                MemorizedSpell(resref: $0.resource.name, name: names.spell($0.resource), castable: $0.flags & 0x1 != 0)
            } : []
            guard info.memorizable > 0 || !spells.isEmpty else { return nil }
            let type = SpellType(info.type)
            let isSpontaneous = type == spontaneousType
            let base = Int(max(info.memorizable, info.memorizableAfterEffects))
            let wisdom = Self.wisdomSlots(wisdomSlots, info: info, isSpontaneous: isSpontaneous)
            // Spontaneous casters too (no Wisdom): the save keeps one copy per stored slot, and the
            // game adds the item's extra casts, ready, when it loads (ToB fixture, Ring of Acuity:
            // 6 level-2 copies stored, 8 casts in game).
            let bonus: SlotBonuses? = type == .wizard ? bonuses?.wizard : type == .priest ? bonuses?.priest : nil
            let level = Int(info.level)
            return MemorizationLevel(type: type, level: level + 1,
                                     slots: Int(info.memorizable), slotsAfterEffects: Int(info.memorizableAfterEffects),
                                     wisdomSlots: wisdom,
                                     itemSlots: base > 0 && level < 9 ? bonus?.added[level] ?? 0 : 0,
                                     isDoubled: base > 0 && bonus?.doubled.contains(level) == true,
                                     totalSlots: bonus?.total(level: level, base: base, wisdom: wisdom) ?? base + wisdom,
                                     spells: spells, isSpontaneous: isSpontaneous)
        }

        // Stored spells: one sequencer effect holds up to three; contingencies are grouped by
        // the spell that created them.
        var stored: [StoredSpells] = []
        var contingencies: [String: (index: Int, spells: [String], refs: [String], condition: String)] = [:]
        for (i, effect) in cre.effects.enumerated() {
            let resources = [effect.resource, effect.resource2, effect.resource3].compactMap { $0 }.filter { !$0.isEmpty }
            switch effect.opcode {
            case 256:
                let source = effect.parentResource.map { names.spell($0) } ?? String(localized: "Spell Sequencer", bundle: .module)
                stored.append(StoredSpells(id: i, source: source, spells: resources.map { names.spell($0) },
                                           spellRefs: resources.map(\.name), condition: nil))
            case 232:
                let key = effect.parentResource?.name ?? "contingency \(i)"
                var entry = contingencies[key] ?? (i, [], [], Self.conditionName(effect.parameter2))
                entry.spells += resources.map { names.spell($0) }
                entry.refs += resources.map(\.name)
                contingencies[key] = entry
            default:
                break
            }
        }
        for entry in contingencies.values {
            let source = cre.effects[entry.index].parentResource.map { names.spell($0) }
                ?? String(localized: "contingency \(entry.index)", bundle: .module)
            stored.append(StoredSpells(id: entry.index, source: source, spells: entry.spells, spellRefs: entry.refs,
                                       condition: entry.condition))
        }
        storedSpells = stored.sorted { $0.id < $1.id }

        // HLAs taken: the game records each pick as an opcode 313 effect naming the ability.
        let table = text?.highLevelAbilityTable(classID: cre.header.classID, kit: cre.header.kit) ?? []
        let known = Set(cre.knownSpells.map { $0.resource.name.uppercased() })
        let picks = cre.highLevelAbilityPicks
        let position = Dictionary(table.enumerated().map { ($0.element.resref, $0.offset) }, uniquingKeysWith: { a, _ in a })
        highLevelAbilities = picks.keys.sorted { (position[$0] ?? .max, $0) < (position[$1] ?? .max, $1) }.map { resref in
            let isPassive = table.first { $0.resref == resref }?.isPassive ?? !known.contains(resref)
            return TakenHighLevelAbility(resref: resref, name: names.spell(ResRef(resref)), count: picks[resref]!, isPassive: isPassive)
        }

        effects = cre.effects.enumerated().map { i, e in
            EffectRow(id: i, opcode: e.opcode, name: GameText.opcodeName(e.opcode, game: text?.game),
                      parameter1: Int32(bitPattern: e.parameter1), parameter2: Int32(bitPattern: e.parameter2),
                      timing: Self.timingName(e.timing), timingValue: e.timing, duration: e.duration,
                      resource: !e.resource.isEmpty ? e.resource.name : (e.variableName ?? ""),
                      source: e.parentResource.map { $0.isEmpty ? "" : names.spell($0) } ?? "")
        }

        let bioRef = cre.header.strref(74)
        biography = text?.biography(bioRef, overrides: overrides) ?? overrides?.string(bioRef)
    }

    // MARK: Labels

    /// Which spell type this class casts spontaneously: sorcerers wizard spells, shamans priest
    /// spells. Uses the CLASS symbol when game data is loaded, else the BG/IWD class IDs.
    /// The Wisdom bonus for a memorization row: prepared priest levels the character can already
    /// cast (base slots > 0) get `MXSPLWIS.2DA`'s extra slots.
    public static func wisdomSlots(_ bonus: [Int], info: MemorizationInfo, isSpontaneous: Bool) -> Int {
        guard info.type == 0, !isSpontaneous, info.memorizable > 0, bonus.indices.contains(Int(info.level)) else { return 0 }
        return bonus[Int(info.level)]
    }

    public static func spontaneousSpellType(classID: UInt8, text: GameText?) -> SpellType? {
        let symbol = text?.symbol("CLASS", Int(classID)) ?? (text == nil ? [19: "SORCERER", 21: "SHAMAN"][Int(classID)] : nil)
        switch symbol {
        case "SORCERER": return .wizard
        case "SHAMAN": return .priest
        default: return nil
        }
    }

    /// Opcode 232 conditions (IESDP opcode #232).
    static func conditionName(_ value: UInt32) -> String {
        let names = [
            String(localized: "Hit by anyone", bundle: .module),
            String(localized: "Sees an enemy", bundle: .module),
            String(localized: "HP below 50%", bundle: .module),
            String(localized: "HP below 25%", bundle: .module),
            String(localized: "HP below 10%", bundle: .module),
            String(localized: "Helpless", bundle: .module),
            String(localized: "Poisoned", bundle: .module),
            String(localized: "Attacked", bundle: .module),
            String(localized: "Someone within 4", bundle: .module),
            String(localized: "Someone within 10", bundle: .module),
            String(localized: "After a delay", bundle: .module),
            String(localized: "Takes damage", bundle: .module),
            String(localized: "Kills someone", bundle: .module),
            String(localized: "At a time of day", bundle: .module),
            String(localized: "Someone within range", bundle: .module),
            String(localized: "State check", bundle: .module),
            String(localized: "Dies", bundle: .module),
            String(localized: "Someone dies", bundle: .module),
            String(localized: "Turned", bundle: .module),
            String(localized: "HP below a value", bundle: .module),
            String(localized: "HP below a percentage", bundle: .module),
            String(localized: "Spell state", bundle: .module),
        ]
        return value < names.count ? names[Int(value)] : String(localized: "Condition \(String(value))", bundle: .module)
    }

    /// Effect timing modes (IESDP EFF V2 0x1C).
    /// The timing modes the IESDP lists, for choosing one.
    public static let timingValues: [UInt32] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 4096]

    public static func timingName(_ value: UInt32) -> String {
        switch value {
        case 0: String(localized: "Duration", bundle: .module)
        case 1: String(localized: "Permanent until death", bundle: .module)
        case 2: String(localized: "While equipped", bundle: .module)
        case 3: String(localized: "Delayed, then duration", bundle: .module)
        case 4: String(localized: "Delayed, then permanent", bundle: .module)
        case 5: String(localized: "Delayed, while equipped", bundle: .module)
        case 6: String(localized: "After duration", bundle: .module)
        case 7: String(localized: "Permanent after duration", bundle: .module)
        case 8: String(localized: "Equipped after duration", bundle: .module)
        case 9: String(localized: "Permanent", bundle: .module)
        case 10: String(localized: "Duration (ticks)", bundle: .module)
        case 4096: String(localized: "Absolute duration", bundle: .module)
        default: String(localized: "Timing \(String(value))", bundle: .module)
        }
    }
}

/// Looks up item and spell names once each.
private final class NameCache {
    let text: GameText?
    private var items: [String: String] = [:]
    private var spells: [String: String] = [:]

    init(text: GameText?) { self.text = text }

    func item(_ ref: ResRef, identified: Bool) -> String {
        let key = "\(ref.name.uppercased())#\(identified)"
        if let cached = items[key] { return cached }
        let tlk = text?.tlk
        let name = (try? text?.resources.item(ref.name)).flatMap { itm in tlk.flatMap { try? itm?.name(in: $0, identified: identified) } }
        let result = (name ?? nil).flatMap { $0.isEmpty ? nil : $0 } ?? ref.name
        items[key] = result
        return result
    }

    func spell(_ ref: ResRef) -> String {
        let key = ref.name.uppercased()
        if let cached = spells[key] { return cached }
        let tlk = text?.tlk
        let name = (try? text?.resources.spell(ref.name)).flatMap { spl in tlk.flatMap { try? spl?.name(in: $0) } }
        let result = (name ?? nil).flatMap { $0.isEmpty ? nil : $0 } ?? ref.name
        spells[key] = result
        return result
    }
}
