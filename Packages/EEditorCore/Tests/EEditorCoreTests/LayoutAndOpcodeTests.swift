import Testing
@testable import EEditorCore

@Suite("Inventory layouts and opcode names")
struct LayoutAndOpcodeTests {
    @Test func standardLayout() {
        let layout = InventoryLayout.standard
        #expect(layout.slots.count == 38) // 40 words minus selected weapon/ability
        #expect(layout.slot(0).label == "Helmet")
        #expect(layout.slot(9).label == "Weapon 1")
        #expect(layout.slot(17).label == "Cloak")
        #expect(layout.slot(21).label == "Inventory 1")
        #expect(layout.slot(21).group == .backpack)
        #expect(layout.slot(37).label == "Magic weapon")
        #expect(layout.slot(38).group == .other)
    }

    @Test func pstLayoutFromTable() throws {
        let table = try TwoDA(text: """
            2DA V1.0
            -1
            SLOT_TYPE SLOT_START SLOT_COUNT SLOT_ID SAVE_INDEX
            HAND 15 0 1 25 3
            EARRING_RIGHT_/_EYEBALL 16 1 1 14 6
            FIST 9 10 1 -1 -1
            QUICK 11 15 3 5 18
            INVENTORY 12 18 16 30 21
            INVENTORY 12 44 4 46 42
            """)
        let layout = InventoryLayout.fromItemSlotsTable(table)
        #expect(layout.slot(3).label == "Hand")
        #expect(layout.slot(6).label == "Earring Right Eyeball")
        #expect(layout.slot(18).label == "Quick 1")
        #expect(layout.slot(20).group == .quick)
        #expect(layout.slot(21).label == "Inventory 1")
        #expect(layout.slot(42).label == "Inventory 17")
        #expect(layout.slot(50).label == "Slot 51")
    }

    @Test func opcodeNames() {
        #expect(GameText.opcodeName(233, game: .bg2ee) == "Stat: Proficiency Modifier")
        #expect(GameText.opcodeName(256, game: .bg2ee) == "Spell: Spell Sequencer Active")
        #expect(GameText.opcodeName(232, game: .pstee) == "Spell Effect: Cast Spell on Condition")
        #expect(GameText.opcodeName(99_999, game: .bgee) == "Opcode 99999")
    }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func realPSTLayout() throws {
        let text = try GameText(install: GameInstall(game: .pstee, root: try #require(Game.pstee.installURL)))
        #expect(text.inventoryLayout != .standard)
        #expect(text.inventoryLayout.slot(3).label == "Hand")
        #expect(text.inventoryLayout.slot(1).group == .equipped)
    }
}
