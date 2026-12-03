import EEditorCore
import SwiftUI

/// An item's flags, as shown in the action bar, the Edit menu and the context menu.
enum ItemFlag: CaseIterable, Identifiable {
    case identified, stolen, undroppable, unstealable

    var id: Self { self }

    var title: String {
        switch self {
        case .identified: String(localized: "Identified")
        case .stolen: String(localized: "Stolen")
        case .undroppable: String(localized: "Undroppable")
        case .unstealable: String(localized: "Unstealable")
        }
    }

    var keyPath: WritableKeyPath<CREItem, Bool> {
        switch self {
        case .identified: \.isIdentified
        case .stolen: \.isStolen
        case .undroppable: \.isUndroppable
        case .unstealable: \.isUnstealable
        }
    }
}

/// What can be done with the selected inventory slot. One value feeds the action bar, the
/// context menu and (as a focused value) the Edit menu, so all three always agree.
struct InventoryActions {
    /// The selected slot's label, or nil with nothing selected.
    let slotLabel: String?
    /// The selected slot holds an item.
    let hasItem: Bool
    /// The selected item's flags.
    let flags: Set<ItemFlag>
    let changeItem: () -> Void
    let clear: () -> Void
    let cut: () -> Void
    let copy: () -> Void
    let paste: () -> Void
    let setFlag: (ItemFlag, Bool) -> Void

    var hasSelection: Bool { slotLabel != nil }
}

extension FocusedValues {
    /// The visible Inventory tab's actions, for the Edit menu.
    @Entry var inventoryActions: InventoryActions?
}

/// The item entries in the Edit menu: Add or Change Item…, Clear Slot, and the flags. Return and
/// Backspace aren't menu shortcuts (they'd take those keys from text fields); the table handles
/// them itself.
struct InventoryEditCommands: View {
    @FocusedValue(\.inventoryActions) private var actions

    var body: some View {
        Divider()
        Button(actions?.hasItem == true ? "Change Item…" : "Add Item…") { actions?.changeItem() }
            .disabled(actions?.hasSelection != true)
        Button("Clear Slot") { actions?.clear() }
            .disabled(actions?.hasItem != true)
        Menu("Item Flags") {
            ForEach(ItemFlag.allCases) { flag in
                Toggle(flag.title, isOn: Binding(get: { actions?.flags.contains(flag) ?? false },
                                                 set: { actions?.setFlag(flag, $0) }))
            }
        }
        .disabled(actions?.hasItem != true)
    }
}
