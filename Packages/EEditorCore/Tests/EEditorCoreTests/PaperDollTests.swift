import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 9: the inventory screen's paper doll (checked against in-game screenshots
/// of the SoD party: Unedited Edward, Jaheira, Safana; and BG2:EE's Unedited Edward).
@Suite("Paper doll")
struct PaperDollTests {
    @Test("INI files: sections, keys, comments")
    func ini() {
        let ini = INI(bytes: Array("// CHMF fighter\n[General]\nmove_scale=9\n\n[character]\nresref_paperdoll = CHMF ; note\nresref_paperdoll=XXXX\n".utf8))
        #expect(ini.value("general", "MOVE_SCALE") == "9")
        #expect(ini.value("Character", "resref_paperdoll") == "CHMF")
        #expect(ini.value("character", "missing") == nil)
    }

    @Test("Every character animation's INI has a paper doll", arguments: [Fixture.sodFullParty, .bg2eeSoAHighLevelAbilities, .iwdeePremadeParty])
    func animations(_ fixture: Fixture) throws {
        guard fixture.game.isInstalled else { return }
        let text = try CharacterDetailsTests.text(for: fixture)
        let ids = [0x6000, 0x6100, 0x6111, 0x6210, 0x6303, 0x6313, 0x6500]
        for id in ids {
            let info = try #require(text.paperDollInfo(animationID: UInt32(id)), "\(String(id, radix: 16))")
            #expect(text.resources.contains("\(info.specificPrefix)1INV", .bam) || text.resources.contains("\(info.prefix)1INV", .bam))
        }
        // Halfling thieves draw no helmet; the human male fighter's equipment is the large size.
        #expect(text.paperDollInfo(animationID: 0x6313)?.showsHelmet == false)
        #expect(text.paperDollInfo(animationID: 0x6100)?.weaponSize == "L")
    }

    @Test("The SoD party's layers, as the game draws them", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func layers() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        func layers(_ member: Int) throws -> [String] {
            try #require(SkillTests.cre(.sodFullParty, member).paperDollLayers(text: text)).map(\.resref)
        }
        // Plate (4A), shield, Kondar, Helm of Balduran.
        #expect(try layers(0) == ["CHMF4INV", "WPLD4INV", "WPLS0INV", "WPLJ7INV"])
        // Jaheira: bullets selected, so her sling; elf female, the medium size.
        #expect(try layers(3) == ["CEFF4INV", "WPMD3INV", "WPMSLINV", "WPMJ8INV"])
        // Safana: arrows selected, so her bow.
        #expect(try layers(4) == ["CHFT2INV", "WPNBSINV"])
        let image = try #require(try SkillTests.cre(.sodFullParty, 0).paperDoll(text: text))
        #expect(image.width > 60 && image.height > 120)
        // Hiding layers leaves fewer opaque pixels on the same canvas (nothing moves).
        let bare = try #require(try SkillTests.cre(.sodFullParty, 0).paperDoll(text: text, options: PaperDollOptions(shown: [.weapon])))
        func opaque(_ i: RGBAImage) -> Int { stride(from: 3, to: i.pixels.count, by: 4).filter { i.pixels[$0] > 0 }.count }
        #expect(opaque(bare) < opaque(image))
        #expect(bare.width == image.width && bare.height == image.height)
        // The armour toggle: plate (level 4) off draws the level-1 body.
        #expect(try SkillTests.cre(.sodFullParty, 0).paperDollLayers(text: text)?.first?.unarmored == "CHMF1INV")
        // The ring: green, under the feet, on the same canvas.
        let ringed = try #require(try SkillTests.cre(.sodFullParty, 0).paperDoll(text: text, options: PaperDollOptions(ring: .selected)))
        #expect(ringed.width == image.width && ringed.height == image.height)
        #expect(stride(from: 0, to: ringed.pixels.count, by: 4).contains { ringed.pixels[$0] == 0 && ringed.pixels[$0 + 1] == 255 && ringed.pixels[$0 + 2] == 0 })
    }

    @Test("The palette rule reproduces the game's own blends", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func palette() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        let bam = try BAM(bytes: try #require(try text.resources.data("CHMF4INV", .bam)))
        // Rebuild entries 88–255 from the file's own 4–87 and compare.
        var base = bam.paletteColors
        let gradients = RGBAImage(width: 12, height: 7, pixels: (0 ..< 7).flatMap { range in
            (0 ..< 12).flatMap { shade -> [UInt8] in let c = base[4 + range * 12 + shade]; return [c[0], c[1], c[2], 255] }
        })
        base[0] = [0, 0, 0, 0]
        let rebuilt = PaperDollPalette.make(base: base, colors: [0, 1, 2, 3, 4, 5, 6], gradients: gradients)
        for index in 88 ..< 256 {
            for channel in 0 ..< 3 {
                #expect(abs(Int(rebuilt[index][channel]) - Int(bam.paletteColors[index][channel])) <= 2, "entry \(index)")
            }
        }
    }

    @Test("PNG: signature, size and checksums")
    func png() throws {
        let image = RGBAImage(width: 2, height: 1, pixels: [255, 0, 0, 255, 0, 0, 255, 128])
        let png = try PNG.encode(image)
        #expect(Array(png.prefix(8)) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        #expect(Array(png[16 ..< 24]) == [0, 0, 0, 2, 0, 0, 0, 1])
        #expect(PNG.crc32(Array("IEND".utf8)) == 0xAE42_6082)
    }

    @Test("Appearance edits change only their own bytes", arguments: Fixture.allCases)
    func appearanceBytes(_ fixture: Fixture) throws {
        let original = try fixture.read("BALDUR.gam")
        var gam = try GAM(bytes: original)
        guard gam.party.first?.creature.cre != nil else { return }
        try gam.updateCreature(partyIndex: 0) { header in
            header.colors = [1, 2, 3, 4, 5, 6, 7]
            header.animationID = 0x6500
            header.largePortrait = ResRef("TESTL")
            header.smallPortrait = ResRef("TESTM")
            header.setStrref(74, 12345)
        }
        let written = try gam.serialize()
        #expect(written.count == original.count)
        let cre = Int(gam.party[0].npc.creOffset)
        let allowed = Set([0x28 ..< 0x2C, 0x2C ..< 0x33, 0x34 ..< 0x44, 0xA4 + 74 * 4 ..< 0xA4 + 75 * 4].flatMap { $0.map { cre + $0 } })
        let differing = Set(zip(original, written).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset))
        #expect(differing.isSubset(of: allowed))
        let header = try #require(try GAM(bytes: written).party[0].creature.cre?.header)
        #expect(header.colors == [1, 2, 3, 4, 5, 6, 7] && header.animationID == 0x6500 && header.strref(74) == 12345)
        #expect(header.largePortrait.name == "TESTL" && header.smallPortrait.name == "TESTM")
    }

    @Test("Animations without armour levels: one image, their resref and INV", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func singleImage() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        #expect(text.paperDollInfo(animationID: 0x6402)?.singleImage == "CMNKINV") // the old monk, [character_old]
        #expect(text.paperDollInfo(animationID: 0x6400) == nil) // Drizzt: UDRZINV doesn't exist
    }

    @Test("An off-hand weapon is drawn with its own image", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func offHand() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        var cre = try SkillTests.cre(.sodFullParty, 0)
        try cre.setItem(try #require(cre.item(inSlot: 9)), inSlot: 2) // Kondar in the shield slot too
        #expect(cre.paperDollLayers(text: text)?.map(\.resref) == ["CHMF4INV", "WPLS0OIN", "WPLS0INV", "WPLJ7INV"])
    }

    @Test("An animation's sex, from its name", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func animationSex() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        #expect(text.animationGender(0x6313) == 2) // THIEF_FEMALE_HALFLING
        #expect(text.animationGender(0x6100) == 1) // FIGHTER_MALE_HUMAN
        #expect(text.animationGender(0x6400) == nil) // DRIZZT
    }
}

