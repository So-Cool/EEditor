import Foundation

/// What each word of a CRE's item-slot block means, per game.
/// https://gibberlings3.github.io/iesdp/file_formats/ie_formats/cre_v1.htm#CREV1_0_ItemSlots
public struct InventoryLayout: Sendable, Equatable {
    public enum Group: String, Sendable, CaseIterable {
        case equipped = "Equipped"
        case weapons = "Weapons"
        case ammo = "Ammunition"
        case quick = "Quick items"
        case backpack = "Backpack"
        case other = "Other"

        public var title: String {
            switch self {
            case .equipped: String(localized: "Equipped", bundle: .module)
            case .weapons: String(localized: "Weapons", bundle: .module)
            case .ammo: String(localized: "Ammunition", bundle: .module)
            case .quick: String(localized: "Quick items", bundle: .module)
            case .backpack: String(localized: "Backpack", bundle: .module)
            case .other: String(localized: "Other", bundle: .module)
            }
        }
    }

    public struct Slot: Sendable, Equatable {
        public let index: Int
        public let label: String
        public let group: Group
    }

    /// Labelled item slots by slot-array index. The last two words of the block (selected
    /// weapon and its ability) aren't item slots and never appear here.
    public let slots: [Int: Slot]

    public func slot(_ index: Int) -> Slot {
        slots[index] ?? Slot(index: index, label: String(localized: "Slot \(index + 1)", bundle: .module), group: .other)
    }

    /// BG:EE, BG2:EE, IWD:EE: the fixed 40-word order.
    public static let standard: InventoryLayout = {
        var list: [(String, Group)] = [
            (String(localized: "Helmet", bundle: .module), .equipped), (String(localized: "Armor", bundle: .module), .equipped),
            (String(localized: "Shield", bundle: .module), .equipped), (String(localized: "Gloves", bundle: .module), .equipped),
            (String(localized: "Left ring", bundle: .module), .equipped), (String(localized: "Right ring", bundle: .module), .equipped),
            (String(localized: "Amulet", bundle: .module), .equipped), (String(localized: "Belt", bundle: .module), .equipped),
            (String(localized: "Boots", bundle: .module), .equipped),
        ]
        list += (1 ... 4).map { (String(localized: "Weapon \($0)", bundle: .module), .weapons) }
        list += (1 ... 4).map { (String(localized: "Quiver \($0)", bundle: .module), .ammo) }
        list.append((String(localized: "Cloak", bundle: .module), .equipped))
        list += (1 ... 3).map { (String(localized: "Quick item \($0)", bundle: .module), .quick) }
        list += (1 ... 16).map { (String(localized: "Inventory \($0)", bundle: .module), .backpack) }
        list.append((String(localized: "Magic weapon", bundle: .module), .weapons))
        return InventoryLayout(slots: Dictionary(uniqueKeysWithValues: list.enumerated().map { i, entry in
            (i, Slot(index: i, label: entry.0, group: entry.1))
        }))
    }()

    /// PST:EE: from `ITMSLOTS.2DA` (row = slot type, `SLOT_COUNT`, `SAVE_INDEX` into the CRE
    /// slot array). Rows without a save index (fist, ground) are skipped.
    public static func fromItemSlotsTable(_ table: TwoDA) -> InventoryLayout {
        var slots: [Int: Slot] = [:]
        var seen: [String: Int] = [:]
        guard let countColumn = table.columnIndex("SLOT_COUNT"), let indexColumn = table.columnIndex("SAVE_INDEX") else {
            return InventoryLayout(slots: [:])
        }
        // Row labels repeat (AMMO, QUICK, INVENTORY appear twice), so go by row index.
        for (r, row) in table.rows.enumerated() {
            guard let count = table.int(rowIndex: r, columnIndex: countColumn),
                  let saveIndex = table.int(rowIndex: r, columnIndex: indexColumn),
                  saveIndex >= 0, count > 0
            else { continue }
            let name = row.label.split(separator: "_").filter { $0 != "/" }.map { $0.lowercased().capitalized }
                .joined(separator: " ").replacingOccurrences(of: "  ", with: " ")
            let group = Self.pstGroup(row.label)
            for i in 0 ..< count where slots[saveIndex + i] == nil {
                let number = seen[name, default: 0] + 1
                seen[name] = number
                let multiple = count > 1 || table.rows.filter({ $0.label == row.label }).count > 1
                slots[saveIndex + i] = Slot(index: saveIndex + i, label: multiple ? "\(name) \(number)" : name, group: group)
            }
        }
        return InventoryLayout(slots: slots)
    }

    private static func pstGroup(_ row: String) -> Group {
        switch row.uppercased() {
        case "WEAPONS": .weapons
        case "AMMO": .ammo
        case "QUICK": .quick
        case "INVENTORY": .backpack
        case "SPECIAL", "FIST", "GROUND": .other
        default: .equipped
        }
    }
}
