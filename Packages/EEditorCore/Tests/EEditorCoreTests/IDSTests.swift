import Testing
@testable import EEditorCore

@Suite("IDS")
struct IDSTests {
    @Test("Header variants are skipped", arguments: ["IDS V1.0\r\n", "15\r\n", "\r\n", ""])
    func headerVariants(_ header: String) {
        let ids = IDS(text: header + "1 MAGE\r\n2   FIGHTER  \r\n0x11 LAWFUL_GOOD\r\n")
        #expect(ids.entries.count == 3)
        #expect(ids.symbol(for: 2) == "FIGHTER")
        #expect(ids.symbol(for: 0x11) == "LAWFUL_GOOD")
        #expect(ids.value(for: "mage") == 1)
        #expect(ids.symbol(for: 99) == nil)
    }

    @Test func firstOccurrenceWinsAndSignaturesKeepSpaces() {
        let ids = IDS(text: "1 A\n1 B\n0x4000 Attacked(O:Attacker*)\n7\n")
        #expect(ids.symbol(for: 1) == "A")
        #expect(ids.symbol(for: 0x4000) == "Attacked(O:Attacker*)")
        #expect(ids.entries.count == 3)
    }

    @Test func decryptsEncryptedFiles() {
        let plain = Array("IDS V1.0\n3 CLERIC\n".utf8)
        let encrypted: [UInt8] = [0xFF, 0xFF] + plain.enumerated().map { $0.element ^ TwoDA.xorKey[$0.offset % 64] }
        #expect(IDS(bytes: encrypted).symbol(for: 3) == "CLERIC")
    }

    static func checkRealIDS(_ game: Game) throws {
        let rm = try ResourceManager(installRoot: try #require(game.installURL))
        for (file, value, symbol) in [("CLASS", 2, "FIGHTER"), ("GENDER", 1, "MALE"), ("ALIGNMEN", 0x11, "LAWFUL_GOOD")] {
            let ids = IDS(bytes: try #require(try rm.data(file, .ids), "\(file).IDS missing"))
            #expect(ids.symbol(for: value) == symbol, "\(game) \(file)")
        }
        let race = IDS(bytes: try #require(try rm.data("RACE", .ids)))
        #expect(race.symbol(for: 1) == "HUMAN")
        // Every IDS file in the game reads without trouble.
        var empty: [String] = []
        for name in rm.names(of: .ids) where IDS(bytes: try #require(try rm.data(name, .ids))).entries.isEmpty {
            empty.append(name)
        }
        #expect(empty.count < 5, "\(game): empty IDS files \(empty)")
    }

    @Test(.enabled(if: Game.bgee.isInstalled, Game.bgee.skipReason))
    func realBGEE() throws { try Self.checkRealIDS(.bgee) }

    @Test(.enabled(if: Game.bg2ee.isInstalled, Game.bg2ee.skipReason))
    func realBG2EE() throws { try Self.checkRealIDS(.bg2ee) }

    @Test(.enabled(if: Game.iwdee.isInstalled, Game.iwdee.skipReason))
    func realIWDEE() throws { try Self.checkRealIDS(.iwdee) }

    @Test(.enabled(if: Game.pstee.isInstalled, Game.pstee.skipReason))
    func realPSTEE() throws { try Self.checkRealIDS(.pstee) }
}
