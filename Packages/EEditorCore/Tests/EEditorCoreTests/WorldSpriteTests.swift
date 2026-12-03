import Foundation
import Testing
@testable import EEditorCore

/// Phase 3 milestone 9: the character as the game map draws it (checked against in-game
/// screenshots of the SoD protagonist facing S, SE, W and NW, and a recording of an attack).
@Suite("In-world animation")
struct WorldSpriteTests {
    @Test("Actions' files and cycles, by weapon")
    func suffixes() {
        #expect(WorldAction.stand.suffix(weapon: 0, ranged: nil)! == ("G1", "G1", 63))
        #expect(WorldAction.ready.suffix(weapon: 1, ranged: nil)! == ("G1", "G1", 27))
        #expect(WorldAction.attackSlash.suffix(weapon: 0, ranged: nil)!.body == "A1")
        #expect(WorldAction.attackSlash.suffix(weapon: 1, ranged: nil)!.body == "A2")
        #expect(WorldAction.attackJab.suffix(weapon: 2, ranged: nil)!.body == "A9")
        #expect(WorldAction.shoot.suffix(weapon: 0, ranged: nil) == nil)
        #expect(WorldAction.shoot.suffix(weapon: 0, ranged: 1)!.body == "SX")
        #expect(WorldAction.cast.suffix(weapon: 0, ranged: nil)! == ("CA", "CA", 9))
    }

    @Test("Directions: the east side is the west side's files mirrored")
    func directions() {
        #expect(WorldDirection.west.storedCycle == 4 && !WorldDirection.west.isMirrored)
        #expect(WorldDirection.east.storedCycle == 4 && WorldDirection.east.isMirrored)
        #expect(WorldDirection.southEast.storedCycle == 2)
        #expect(WorldDirection.north.storedCycle == 8)
    }

    @Test("The SoD party's files", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func parts() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        func parts(_ member: Int, _ action: WorldAction) throws -> [String] {
            try SkillTests.cre(.sodFullParty, member).worldParts(text: text, action: action, options: PaperDollOptions())?.map(\.resref) ?? []
        }
        // Plate, Kondar, shield, Helm of Balduran; BG:EE's split G1 files hold the stand cycles in G17.
        #expect(try parts(0, .stand) == ["CHMF4G17", "WQLS0G1", "WQLD4G1", "WQLJ7G1"])
        #expect(try parts(0, .walk).first == "CHMF4G11")
        #expect(try parts(0, .attackSlash) == ["CHMF4A1", "WQLS0A1", "WQLD4A1", "WQLJ7A1"])
        #expect(try parts(0, .shoot).isEmpty)
        // A two-handed sword: the two-handed attacks, no shield.
        #expect(try parts(2, .attackSlash) == ["CHMF4A2", "WQLS2A2", "WQLJ7A2"])
        // Safana, arrows selected: she shoots her bow and doesn't swing it.
        #expect(try parts(4, .shoot) == ["CHFT2SA", "WQNBSSA"])
        #expect(try parts(4, .attackSlash).isEmpty)
        #expect(try !SkillTests.cre(.sodFullParty, 4).worldActions(text: text).contains(.attackSlash))
    }

    @Test("Frames share one canvas; east mirrors west", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func frames() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        let cre = try SkillTests.cre(.sodFullParty, 0)
        let west = try #require(cre.worldAnimation(text: text, action: .attackSlash, direction: .west))
        let east = try #require(cre.worldAnimation(text: text, action: .attackSlash, direction: .east))
        #expect(west.frames.count == 14 && east.frames.count == 14)
        #expect(Set(west.frames.map { "\($0.width)x\($0.height)" }).count == 1)
        func opaque(_ i: RGBAImage) -> Int { stride(from: 3, to: i.pixels.count, by: 4).filter { i.pixels[$0] > 0 }.count }
        for (w, e) in zip(west.frames, east.frames) { #expect(opaque(w) == opaque(e)) }
        // The west frame flipped about the feet is the east one.
        let w = west.frames[5].mirrored(), e = east.frames[5]
        let dx = (w.width - west.originX) - east.originX, dy = west.originY - east.originY
        var same = true
        for y in 0 ..< e.height { for x in 0 ..< e.width {
            let sx = x + dx, sy = y + dy
            let a = (0 ..< w.width).contains(sx) && (0 ..< w.height).contains(sy) ? w.pixel(x: sx, y: sy) : [0, 0, 0, 0]
            if a != e.pixel(x: x, y: y) { same = false }
        } }
        #expect(same)
        // The ring is drawn under the feet when asked for.
        let ringed = try #require(cre.worldAnimation(text: text, action: .stand, direction: .south, options: PaperDollOptions(ring: .selected)))
        let ring = ringed.frames[0]
        #expect(stride(from: 0, to: ring.pixels.count, by: 4).contains { ring.pixels[$0] == 0 && ring.pixels[$0 + 1] == 255 && ring.pixels[$0 + 2] == 0 })
    }

    @Test("Type 5000 (\"low\") animations: the dwarf cleric", .enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func lowAnimation() throws {
        let text = try CharacterDetailsTests.text(for: .bg2eeSoAHighLevelAbilities)
        var cre = try SkillTests.cre(.bg2eeSoAHighLevelAbilities, 0)
        cre.header.animationID = 0x5012
        #expect(cre.worldActions(text: text).contains(.walk))
        #expect(try #require(cre.worldParts(text: text, action: .stand, options: PaperDollOptions())).first?.resref.hasPrefix("CDF") == true)
    }

    @Test("Two weapons: the off-hand's own files, and nothing there when hidden", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func offHand() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        var cre = try SkillTests.cre(.sodFullParty, 0)
        try cre.setItem(try #require(cre.item(inSlot: 9)), inSlot: 2) // Kondar in the shield slot too
        #expect(cre.worldParts(text: text, action: .attackSlash, options: PaperDollOptions())?.map(\.resref)
            == ["CHMF4A7", "WQLS0A7", "WQLS0OA7", "WQLJ7A7"])
        var options = PaperDollOptions()
        options.shown.remove(.offHand)
        // Not its main-hand image in the shield's place.
        #expect(cre.worldParts(text: text, action: .attackSlash, options: options)?.map(\.resref) == ["CHMF4A7", "WQLS0A7", "WQLJ7A7"])
    }

    @Test("A body in every frame, though BG:EE splits some cycles over two files", .enabled(if: Game.sod.isInstalled, Game.sod.skipReason))
    func splitCycles() throws {
        let text = try CharacterDetailsTests.text(for: .sodFullParty)
        let cre = try SkillTests.cre(.sodFullParty, 0)
        #expect(CRE.splitSiblings("CHMF4G14") == ["CHMF4G1"] + (1 ... 9).map { "CHMF4G1\($0)" })
        #expect(CRE.splitSiblings("CHMF4A1") == ["CHMF4A1"])
        func opaque(_ i: RGBAImage) -> Int { stride(from: 3, to: i.pixels.count, by: 4).filter { i.pixels[$0] > 0 }.count }
        for action in cre.worldActions(text: text) {
            for direction in WorldDirection.allCases {
                // The body alone (no equipment), so a missing body leaves nearly nothing.
                let animation = try #require(cre.worldAnimation(text: text, action: action, direction: direction, options: PaperDollOptions(shown: [])))
                for (index, frame) in animation.frames.enumerated() {
                    #expect(opaque(frame) > 300, "\(action) \(direction.title) frame \(index)")
                }
            }
        }
    }

    @Test("Flattening onto a colour blends the shadow")
    func flatten() {
        let image = RGBAImage(width: 2, height: 1, pixels: [0, 0, 0, 128, 255, 0, 0, 0])
        #expect(image.flattened(onto: [200, 100, 50]).pixels == [100, 50, 25, 255, 200, 100, 50, 255])
    }

    @Test("Every party member of each game can stand and walk", arguments: [Fixture.sodFullParty, .bg2eeSoAHighLevelAbilities, .iwdeePremadeParty])
    func games(_ fixture: Fixture) throws {
        guard fixture.game.isInstalled else { return }
        let text = try CharacterDetailsTests.text(for: fixture)
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        for member in gam.party.indices {
            let cre = try SkillTests.cre(fixture, member)
            let actions = cre.worldActions(text: text)
            #expect(actions.contains(.stand) && actions.contains(.walk), "\(fixture) member \(member): \(actions)")
            let walk = try #require(cre.worldAnimation(text: text, action: .walk, direction: .south))
            #expect(walk.frames.count >= 8)
        }
    }
}
