import Foundation
import Testing
@testable import EEditorCore

/// Choosing what a character fights with (the CRE's selected-weapon and ability words).
@Suite("Selecting the weapon", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
struct WeaponSelectionTests {
    @Test("Weapons, launchers, ammunition and the fist, as the game records them")
    func select() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        // Jaheira: a club (weapon 1), a sling (weapon 2), bullets in the quiver; quiver 1 selected.
        var jaheira = try SkillTests.cre(.sodFullParty, 3)
        #expect(jaheira.selectedWeaponSlot == 13)
        try jaheira.selectWeapon(slot: 9, text: text)
        #expect(jaheira.selectedWeaponSlot == 9 && jaheira.itemSlots[38] == 0)
        // The sling selects the bullets it fires.
        try jaheira.selectWeapon(slot: 10, text: text)
        #expect(jaheira.selectedWeaponSlot == 13 && Int16(bitPattern: jaheira.itemSlots[38]) == -24)
        try jaheira.selectWeapon(slot: 14, text: text)
        #expect(jaheira.selectedWeaponSlot == 14)
        jaheira.selectFist()
        #expect(jaheira.selectedWeaponSlot == nil && jaheira.itemSlots[38] == 1000)
        #expect(throws: WeaponSelectionError.notAWeapon) { try jaheira.selectWeapon(slot: 9, ability: 5, text: text) }
        #expect(throws: WeaponSelectionError.notAWeaponSlot) { try jaheira.selectWeapon(slot: 3, text: text) }
        // Without the sling, the bullets can't be fired.
        try jaheira.removeItem(fromSlot: 10)
        #expect(throws: WeaponSelectionError.noLauncher) { try jaheira.selectWeapon(slot: 13, text: text) }
        // The protagonist's quiver is empty.
        var edward = try SkillTests.cre(.sodFullParty, 0)
        #expect(throws: WeaponSelectionError.emptySlot) { try edward.selectWeapon(slot: 13, text: text) }
    }

    @Test("Only the two selection words change")
    func bytes() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        let original = try Fixture.sodFullParty.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        try gam.editCreature(partyIndex: 3) { try $0.selectWeapon(slot: 9, text: text) }
        let written = try gam.serialize()
        #expect(written.count == original.count)
        let cre = gam.party[3].creature.cre!
        let words = Int(gam.party[3].npc.creOffset) + Int(cre.header.itemSlotsOffset) + 38 * 2
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(!differing.isEmpty && differing.isSubset(of: Set(words ..< words + 4)))
        #expect(try GAM(bytes: written).party[3].creature.cre?.selectedWeaponSlot == 9)
    }
}
