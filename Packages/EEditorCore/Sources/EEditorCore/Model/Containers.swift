import Foundation

/// Containers (bags, cases, the SoD key ring): items of type 0x24 whose contents are a store
/// named after them. See docs/format-notes.md ("Containers and STO V1.0").
public enum Containers {
    public static func isContainer(_ item: ItemInfo) -> Bool { item.type == 0x24 }

    /// The SAV member holding a container's contents once the game (or EEditor) has changed it.
    public static func memberName(_ resref: String) -> String { "\(resref.uppercased()).sto" }

    /// A container's contents: the save's copy if it has one, else the game's. Nil if neither
    /// exists or it isn't a container store.
    public static func store(for resref: String, sav: SAV?, resources: ResourceManager?) throws -> STO? {
        if let entry = sav?.entry(named: memberName(resref)) {
            return try STO(bytes: try entry.data())
        }
        guard let bytes = try resources?.data(resref.uppercased(), .sto) else { return nil }
        let store = try STO(bytes: bytes)
        return store.isContainer ? store : nil
    }
}

extension STO {
    /// Whether an item may go in this container (replacing the entry at `replacing`, if given):
    /// its type must be one the container accepts, and there must be room.
    public func fit(_ item: ItemInfo, containerName: String, replacing: Int? = nil) -> SlotFit {
        if !acceptedTypes.isEmpty, !acceptedTypes.contains(UInt32(item.type)) {
            let names = acceptedTypes.map { SlotRules.typeName(UInt16(clamping: $0)).lowercased() + "s" }
            let list = names.count > 4 ? String(localized: "certain kinds of items", bundle: .module) : ListFormatter.localizedString(byJoining: names)
            return .refused(String(localized: "The \(containerName) only takes \(list).", bundle: .module))
        }
        if replacing == nil, capacity > 0, items.count >= Int(capacity) {
            return .refused(String(localized: "The \(containerName) is full (\(capacity) items).", bundle: .module))
        }
        return .fits
    }

    /// Replaces an entry's item, keeping its stock and supply.
    public mutating func setItem(_ item: CREItem, at index: Int) throws {
        guard items.indices.contains(index) else { throw ItemEditError.noSuchSlot(index) }
        items[index].item = item
    }

    public mutating func setStock(_ stock: UInt32, at index: Int) throws {
        guard items.indices.contains(index) else { throw ItemEditError.noSuchSlot(index) }
        items[index].stock = stock
    }

    /// Adds an item at the end: one in stock, not an endless supply.
    public mutating func addItem(_ item: CREItem, stock: UInt32 = 1) {
        items.append(STOItem(item: item, stock: stock))
    }

    public mutating func removeItem(at index: Int) throws {
        guard items.indices.contains(index) else { throw ItemEditError.noSuchSlot(index) }
        items.remove(at: index)
    }
}
