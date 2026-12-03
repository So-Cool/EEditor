/// Spell slots the game adds at runtime from slot-modifier effects: opcode 42 (wizard) and 62
/// (priest), from equipped items and effects on the creature. Saves store only the base slots.
/// https://gibberlings3.github.io/iesdp/opcodes/bgee.htm#op42 and #op62
///
/// Parameter 1 is the amount, parameter 2 a level bitmask (bits 0–8 = levels 1–9). Parameter 2 = 0
/// doubles levels 1…p1; bit 9 doubles level p1 only. Checked in game on the SoD prologue save:
/// Honorary Ring of Sune (+1 priest slot at levels 1–4) and Evermemory (doubles wizard level 1).
public struct SlotBonuses: Sendable, Equatable {
    /// Added slots per level (index 0 = level 1).
    public private(set) var added = [Int](repeating: 0, count: 9)
    /// Doubled levels (0-based).
    public private(set) var doubled: Set<Int> = []

    public init() {}

    public mutating func apply(parameter1: UInt32, parameter2: UInt32) {
        let amount = Int(Int32(bitPattern: parameter1))
        if parameter2 == 0 {
            for level in 0 ..< min(max(amount, 0), 9) { doubled.insert(level) }
        } else if parameter2 & 0x200 != 0 {
            if (1 ... 9).contains(amount) { doubled.insert(amount - 1) }
        } else {
            for level in 0 ..< 9 where parameter2 & (1 << level) != 0 { added[level] += amount }
        }
    }

    /// The slots the game gives a level with `base` stored slots plus `wisdom` (priests): bonuses
    /// apply only to levels with at least one slot, added first, then doubled.
    public func total(level: Int, base: Int, wisdom: Int = 0) -> Int {
        guard base > 0, added.indices.contains(level) else { return base + wisdom }
        let sum = max(base + wisdom + added[level], 0)
        return doubled.contains(level) ? sum * 2 : sum
    }
}

extension CRE {
    /// Wizard (opcode 42) and priest (opcode 62) slot bonuses from the creature's effects and the
    /// equipping effects of what it wears (the layout's equipped slots and the selected weapon).
    public func slotBonuses(text: GameText) -> (wizard: SlotBonuses, priest: SlotBonuses) {
        var wizard = SlotBonuses(), priest = SlotBonuses()
        func apply(_ effect: Effect) {
            switch effect.opcode {
            case 42: wizard.apply(parameter1: effect.parameter1, parameter2: effect.parameter2)
            case 62: priest.apply(parameter1: effect.parameter1, parameter2: effect.parameter2)
            default: break
            }
        }
        effects.forEach(apply)
        wornItemEffects(text: text).forEach(apply)
        return (wizard, priest)
    }

    /// The equipping effects of what the creature wears: the layout's equipped slots and the
    /// selected weapon (and its launcher, for ammunition).
    public func wornItemEffects(text: GameText) -> [Effect] {
        var worn = wornSlots(text: text)
        if let weapon = selectedWeaponSlot { worn.append(weapon) }
        if let launcher = launcherSlot(text: text) { worn.append(launcher) }
        return worn.flatMap { slot -> [Effect] in
            guard let item = item(inSlot: slot), let itm = try? text.resources.item(item.resource.name) else { return [] }
            return itm.equippingEffects
        }
    }
}
