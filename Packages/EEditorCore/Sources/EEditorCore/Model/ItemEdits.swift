import Foundation

/// Why an item edit couldn't be made.
public enum ItemEditError: Error, Equatable, LocalizedError {
    case noSuchSlot(Int)
    case slotEmpty(Int)
    /// Item indices are 16-bit.
    case tooManyItems

    public var errorDescription: String? {
        switch self {
        case let .noSuchSlot(slot): String(localized: "There's no item slot \(slot + 1).", bundle: .module)
        case let .slotEmpty(slot): String(localized: "Slot \(slot + 1) is empty.", bundle: .module)
        case .tooManyItems: String(localized: "This character can't hold any more items.", bundle: .module)
        }
    }
}

public enum WeaponSelectionError: Error, Equatable, LocalizedError {
    case notSupported, notAWeaponSlot, emptySlot, notAWeapon, noLauncher, noAmmunition

    public var errorDescription: String? {
        switch self {
        case .notSupported: String(localized: "This game's inventory doesn't record a selected weapon.", bundle: .module)
        case .notAWeaponSlot: String(localized: "Only weapon and quiver slots can be selected.", bundle: .module)
        case .emptySlot: String(localized: "The slot is empty.", bundle: .module)
        case .notAWeapon: String(localized: "That isn't a weapon.", bundle: .module)
        case .noLauncher: String(localized: "There's nothing in the weapon slots to fire it with.", bundle: .module)
        case .noAmmunition: String(localized: "There's no ammunition for it in the quiver.", bundle: .module)
        }
    }
}

extension CRE {
    /// Item slots proper: the slot block minus its last two words (selected weapon and ability).
    /// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_ItemSlots
    public var itemSlotCount: Int { max(itemSlots.count - 2, 0) }

    /// The item a slot points at, if any.
    public func item(inSlot slot: Int) -> CREItem? {
        guard (0 ..< itemSlotCount).contains(slot) else { return nil }
        let index = Int(itemSlots[slot])
        return items.indices.contains(index) ? items[index] : nil
    }

    /// Puts an item in a slot: an occupied slot's entry is replaced in place (no size change);
    /// an empty slot gets a new entry appended to the item list.
    public mutating func setItem(_ item: CREItem, inSlot slot: Int) throws {
        guard (0 ..< itemSlotCount).contains(slot) else { throw ItemEditError.noSuchSlot(slot) }
        let index = Int(itemSlots[slot])
        if items.indices.contains(index) {
            items[index] = item
        } else {
            guard items.count < Int(UInt16.max) else { throw ItemEditError.tooManyItems }
            items.append(item)
            itemSlots[slot] = UInt16(items.count - 1)
        }
    }

    /// Empties a slot. The item's entry is deleted and every slot index above it moves down one,
    /// so all other slots keep pointing at their items. If it was the selected weapon (or its
    /// selected ammunition), the selection falls back to the fist.
    public mutating func removeItem(fromSlot slot: Int) throws {
        guard (0 ..< itemSlotCount).contains(slot) else { throw ItemEditError.noSuchSlot(slot) }
        let index = Int(itemSlots[slot])
        guard items.indices.contains(index) else { throw ItemEditError.slotEmpty(slot) }
        if selectedWeaponSlot == slot { selectFist() }
        itemSlots[slot] = 0xFFFF
        // Another slot sharing the entry (not seen in real saves) keeps it.
        guard !itemSlots.prefix(itemSlotCount).contains(UInt16(index)) else { return }
        items.remove(at: index)
        for i in 0 ..< itemSlotCount where itemSlots[i] != 0xFFFF && Int(itemSlots[i]) > index {
            itemSlots[i] -= 1
        }
    }

    /// The slot the selected-weapon word refers to, in the 40-word BG/BG2/IWD layout: it counts
    /// from the first weapon slot (SLOTS.IDS 35), so 0–3 are weapon slots 1–4 and −24…−21 the
    /// quiver (ammunition for a launcher); 1000 is the fist. Nil for the fist, PST:EE and
    /// anything else.
    public var selectedWeaponSlot: Int? {
        guard itemSlots.count == 40 else { return nil }
        let selected = Int(Int16(bitPattern: itemSlots[38]))
        switch selected {
        case 0 ... 3: return 9 + selected
        case -24 ... -21: return 13 + selected + 24
        default: return nil
        }
    }

    /// After items change: keeps the selected weapon only while it still makes sense (the slot
    /// holds a weapon with that ability; selected ammunition still has a launcher), else the
    /// fist, so the engine never gets a selection the fixtures never show.
    public mutating func keepSelectionValid(text: GameText) {
        guard let slot = selectedWeaponSlot else { return }
        let valid: Bool
        if slot >= 13 {
            valid = item(inSlot: slot) != nil && launcherSlot(text: text) != nil
        } else {
            valid = weaponAbilities(slot: slot, text: text).contains { $0.index == Int(selectedAbility) && $0.type != 4 }
        }
        if !valid { selectFist() }
    }

    /// Fights unarmed: the selected-weapon word 1000 (the fist), ability 0.
    public mutating func selectFist() {
        guard itemSlots.count >= 2 else { return }
        itemSlots[itemSlots.count - 2] = 1000
        itemSlots[itemSlots.count - 1] = 0
    }

    /// The abilities of the item in a slot that are weapon attacks (ITM ability type 1 melee,
    /// 2 ranged, 4 launcher), by index.
    public func weaponAbilities(slot: Int, text: GameText) -> [(index: Int, type: UInt8)] {
        guard let item = item(inSlot: slot), let itm = try? text.resources.item(item.resource.name) else { return [] }
        return itm.abilities.enumerated().filter { [1, 2, 4].contains($0.element.attackType) }.map { ($0.offset, $0.element.attackType) }
    }

    /// Selects what the character fights with, as the game records it: a weapon slot (1–4, the
    /// word 0–3) with one of its abilities, or a quiver slot (the word −24…−21) whose ammunition
    /// has a launcher in the weapon slots. Choosing a launcher selects the first quiver slot it
    /// can fire, as the game does (characters with a bow have their arrows selected).
    public mutating func selectWeapon(slot: Int, ability: Int = 0, text: GameText) throws {
        guard itemSlots.count == 40 else { throw WeaponSelectionError.notSupported }
        switch slot {
        case 9 ... 12:
            let abilities = weaponAbilities(slot: slot, text: text)
            guard item(inSlot: slot) != nil else { throw WeaponSelectionError.emptySlot }
            guard let chosen = abilities.first(where: { $0.index == ability }) else { throw WeaponSelectionError.notAWeapon }
            if chosen.type == 4 {
                // A launcher: its ammunition is what's selected.
                for quiver in 13 ... 16 where item(inSlot: quiver) != nil {
                    var trial = self
                    trial.setSelection(Int16(quiver - 37), ability: 0)
                    if trial.launcherSlot(text: text) == slot {
                        self = trial
                        return
                    }
                }
                throw WeaponSelectionError.noAmmunition
            }
            setSelection(Int16(slot - 9), ability: UInt16(ability))
        case 13 ... 16:
            guard item(inSlot: slot) != nil else { throw WeaponSelectionError.emptySlot }
            var trial = self
            trial.setSelection(Int16(slot - 37), ability: 0)
            guard trial.launcherSlot(text: text) != nil else { throw WeaponSelectionError.noLauncher }
            self = trial
        default:
            throw WeaponSelectionError.notAWeaponSlot
        }
    }

    /// The slots with a part in a fight: the selected weapon or ammunition (with its ability),
    /// the launcher firing it, the off-hand weapon.
    public func weaponRoles(text: GameText) -> [Int: String] {
        var roles: [Int: String] = [:]
        if let selected = selectedWeaponSlot { roles[selected] = "selected \(selectedAbility)" }
        if let launcher = launcherSlot(text: text) { roles[launcher] = "launcher" }
        if let offHand = offHandSlot(text: text) { roles[offHand] = "off-hand" }
        return roles
    }

    private mutating func setSelection(_ word: Int16, ability: UInt16) {
        itemSlots[38] = UInt16(bitPattern: word)
        itemSlots[39] = ability
    }
}

extension CREItem {
    public var isIdentified: Bool { get { flags & 0x1 != 0 } set { set(0x1, newValue) } }
    public var isUnstealable: Bool { get { flags & 0x2 != 0 } set { set(0x2, newValue) } }
    public var isStolen: Bool { get { flags & 0x4 != 0 } set { set(0x4, newValue) } }
    public var isUndroppable: Bool { get { flags & 0x8 != 0 } set { set(0x8, newValue) } }

    private mutating func set(_ bit: UInt32, _ on: Bool) {
        flags = on ? flags | bit : flags & ~bit
    }
}
