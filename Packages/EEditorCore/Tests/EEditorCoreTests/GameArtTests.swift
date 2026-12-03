import Testing
@testable import EEditorCore

@Suite("Icons and portraits on real data")
struct GameArtTests {
    static func checkIcons(_ game: Game, id: GameID) throws {
        let text = try GameText(install: GameInstall(game: id, root: try #require(game.installURL)))
        var decoded = 0, missing = 0
        var failures: [String] = []
        var sizes: [String] = []
        for name in text.resources.names(of: .itm) {
            guard let itm = try? text.resources.item(name), !itm.inventoryIcon.isEmpty else { continue }
            do {
                guard let image = try text.itemIcon(itm.inventoryIcon) else { missing += 1; continue }
                decoded += 1
                if image.width < 8 || image.height < 8 || image.width > 128 || image.height > 128 {
                    sizes.append("\(name): \(image.width)×\(image.height)")
                }
            } catch {
                failures.append("\(name) → \(itm.inventoryIcon): \(error)")
            }
        }
        var spellIcons = 0
        for name in text.resources.names(of: .spl) {
            guard let spl = try? text.resources.spell(name), !spl.spellbookIcon.isEmpty else { continue }
            do {
                if try text.spellIcon(spl.spellbookIcon) != nil { spellIcons += 1 }
            } catch {
                failures.append("\(name).SPL → \(spl.spellbookIcon): \(error)")
            }
        }
        #expect(failures.isEmpty, "\(failures.count) failed, e.g. \(failures.prefix(5))")
        #expect(decoded > 300)
        #expect(spellIcons > 50)
        #expect(sizes.count * 50 < decoded, "unusual sizes: \(sizes.prefix(5))")
        print("\(id): \(decoded) item icons decoded, \(missing) missing; \(spellIcons) spell icons; odd sizes \(sizes.count)")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func iconsBGEE() throws { try Self.checkIcons(.bgee, id: .bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func iconsBG2EE() throws { try Self.checkIcons(.bg2ee, id: .bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func iconsIWDEE() throws { try Self.checkIcons(.iwdee, id: .iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func iconsPSTEE() throws { try Self.checkIcons(.pstee, id: .pstee) }

    @Test("Party portraits resolve", .enabled(if: Game.allCases.allSatisfy(\.isInstalled), "needs all four EEDITOR_*_DIR variables"),
          arguments: Fixture.allCases)
    func partyPortraits(_ fixture: Fixture) throws {
        let text = try CharacterDetailsTests.text(for: fixture)
        let gam = try GAM(bytes: fixture.read("BALDUR.gam"))
        var found = 0
        for member in gam.party {
            let cre = try #require(member.creature.cre)
            if try text.portrait(cre.header.largePortrait) != nil { found += 1 }
        }
        // Custom protagonist portraits may live outside the game data, so not every one resolves.
        #expect(found >= gam.party.count - 1, "\(fixture): \(found) of \(gam.party.count)")
    }
}
