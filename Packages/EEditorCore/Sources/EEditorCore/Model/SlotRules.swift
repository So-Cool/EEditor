import Foundation

/// Whether an item may go in an item slot.
public enum SlotFit: Equatable, Sendable {
    case fits
    case refused(String)

    public var fits: Bool { self == .fits }
}

/// Which item types each slot takes, so EEditor never puts an item where the game wouldn't.
/// BG:EE, BG2:EE and IWD:EE share the 40-word slot order (`InventoryLayout.standard`); the
/// table was checked against every item equipped in the fixture saves and each game's items
/// (docs/format-notes.md). PST:EE's slots aren't mapped yet: there, only the backpack takes
/// anything, and an occupied slot takes an item of the same type.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/itm_v1.htm#Header_ItemType
public enum SlotRules {
    static let headgear: Set<UInt16> = [0x07, 0x48] // helmets; hats and ioun stones
    static let armor: Set<UInt16> = [0x02] // robes included
    static let shields: Set<UInt16> = [0x0C] // bucklers included
    static let ammunition: Set<UInt16> = [0x05, 0x0E, 0x1F] // arrows, bullets, bolts
    static let launchers: Set<UInt16> = [0x0F, 0x12, 0x1B] // bows, slings, crossbows
    static let weapons: Set<UInt16> = Set(0x0F ... 0x1E)
    static let quickTypes: Set<UInt16> = [0x09, 0x0B, 0x23] // potions, scrolls, wands

    public static func check(_ item: ItemInfo, slot: Int, layout: InventoryLayout, game: GameID,
                             occupantType: UInt16? = nil) -> SlotFit {
        guard game != .pstee else {
            if layout.slot(slot).group == .backpack || occupantType == item.type { return .fits }
            return .refused(occupantType == nil
                ? String(localized: "Empty equipment slots can't be filled in Planescape: Torment yet.", bundle: .module)
                : String(localized: "In Planescape: Torment this slot only takes another \(typeName(occupantType!).lowercased()) for now.",
                         bundle: .module))
        }
        // The refusal's text only when refusing: the item picker checks every item in the game.
        func only(_ types: Set<UInt16>, _ what: @autoclosure () -> String) -> SlotFit {
            guard !types.contains(item.type) else { return .fits }
            let label = layout.slot(slot).label
            return .refused(String(localized: "The \(label.lowercased()) slot only takes \(what()).", bundle: .module))
        }
        switch slot {
        case 0: return only(headgear, String(localized: "headgear", bundle: .module))
        case 1: return only(armor, String(localized: "armor and robes", bundle: .module))
        case 2:
            // Shields, or a one-handed melee weapon for the off hand.
            if shields.contains(item.type) { return .fits }
            if weapons.contains(item.type), !launchers.contains(item.type), item.type != 0x1C, !item.isTwoHanded { return .fits }
            return .refused(String(localized: "The shield slot only takes shields and one-handed weapons.", bundle: .module))
        case 3: return only([0x06], String(localized: "bracers and gauntlets", bundle: .module))
        case 4, 5: return only([0x0A], String(localized: "rings", bundle: .module))
        case 6: return only([0x01], String(localized: "amulets", bundle: .module))
        case 7: return only([0x03], String(localized: "belts", bundle: .module))
        case 8: return only([0x04], String(localized: "boots", bundle: .module))
        case 9 ... 12: return only(weapons, String(localized: "weapons", bundle: .module))
        case 13 ... 16: return only(ammunition, String(localized: "arrows, bolts and bullets", bundle: .module))
        case 17: return only([0x20], String(localized: "cloaks", bundle: .module))
        case 18 ... 20:
            return item.hasItemSlotAbility || quickTypes.contains(item.type)
                ? .fits
                : .refused(String(localized: "Quick slots only take items you can use, such as potions, scrolls and wands.", bundle: .module))
        case 21 ... 36: return .fits
        case 37: return .refused(String(localized: "The game fills the magic weapon slot itself.", bundle: .module))
        default: return .refused(String(localized: "That isn't an item slot.", bundle: .module))
        }
    }

    /// IESDP item type names, for the picker.
    public static func typeName(_ type: UInt16) -> String {
        typeNames[type] ?? String(localized: "Type \(String(type))", bundle: .module)
    }

    static let typeNames: [UInt16: String] = [
        0x00: String(localized: "Miscellaneous", bundle: .module), 0x01: String(localized: "Amulet", bundle: .module),
        0x02: String(localized: "Armor", bundle: .module), 0x03: String(localized: "Belt", bundle: .module),
        0x04: String(localized: "Boots", bundle: .module), 0x05: String(localized: "Arrow", bundle: .module),
        0x06: String(localized: "Bracers", bundle: .module), 0x07: String(localized: "Headgear", bundle: .module),
        0x08: String(localized: "Key", bundle: .module), 0x09: String(localized: "Potion", bundle: .module),
        0x0A: String(localized: "Ring", bundle: .module), 0x0B: String(localized: "Scroll", bundle: .module),
        0x0C: String(localized: "Shield", bundle: .module), 0x0D: String(localized: "Food", bundle: .module),
        0x0E: String(localized: "Bullet", bundle: .module), 0x0F: String(localized: "Bow", bundle: .module),
        0x10: String(localized: "Dagger", bundle: .module), 0x11: String(localized: "Mace", bundle: .module),
        0x12: String(localized: "Sling", bundle: .module), 0x13: String(localized: "Small sword", bundle: .module),
        0x14: String(localized: "Large sword", bundle: .module), 0x15: String(localized: "Hammer", bundle: .module),
        0x16: String(localized: "Morning star", bundle: .module), 0x17: String(localized: "Flail", bundle: .module),
        0x18: String(localized: "Dart", bundle: .module), 0x19: String(localized: "Axe", bundle: .module),
        0x1A: String(localized: "Quarterstaff", bundle: .module), 0x1B: String(localized: "Crossbow", bundle: .module),
        0x1C: String(localized: "Hand-to-hand weapon", bundle: .module), 0x1D: String(localized: "Spear", bundle: .module),
        0x1E: String(localized: "Halberd", bundle: .module), 0x1F: String(localized: "Bolt", bundle: .module),
        0x20: String(localized: "Cloak", bundle: .module), 0x21: String(localized: "Gold", bundle: .module),
        0x22: String(localized: "Gem", bundle: .module), 0x23: String(localized: "Wand", bundle: .module),
        0x24: String(localized: "Container", bundle: .module), 0x25: String(localized: "Book", bundle: .module),
        0x26: String(localized: "Familiar", bundle: .module), 0x27: String(localized: "Tattoo", bundle: .module),
        0x28: String(localized: "Lens", bundle: .module), 0x29: String(localized: "Buckler", bundle: .module),
        0x2A: String(localized: "Candle", bundle: .module), 0x2C: String(localized: "Club", bundle: .module),
        0x2F: String(localized: "Large shield", bundle: .module), 0x31: String(localized: "Medium shield", bundle: .module),
        0x33: String(localized: "Note", bundle: .module), 0x35: String(localized: "Small shield", bundle: .module),
        0x37: String(localized: "Telescope", bundle: .module), 0x38: String(localized: "Drink", bundle: .module),
        0x39: String(localized: "Great sword", bundle: .module), 0x3A: String(localized: "Container", bundle: .module),
        0x3B: String(localized: "Fur", bundle: .module), 0x48: String(localized: "Hat", bundle: .module),
    ]
}
