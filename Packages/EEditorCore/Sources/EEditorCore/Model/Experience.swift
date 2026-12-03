/// How a character's experience counts towards its classes. Checked against `XPLEVEL.2DA` on
/// every fixture: multiclass characters share the XP field, split evenly (Jaheira,
/// fighter/druid, 64,000 = 32,000 each); a dual-class character's XP all counts for the new
/// class while the old one stays at its level (Imoen, thief → mage, 95,000 = mage 8, thief 7).
public enum ExperienceShare: Equatable, Sendable {
    case single
    /// Class names (e.g. "Fighter", "Druid") and each one's share of the XP.
    case multiclass(classes: [String], each: Int)
    case dualClass(newClass: String, oldClass: String, oldLevel: Int)

    /// CRE 0x10 "original class" flags of a dual-class character (IESDP CRE flags bits 3–8).
    static let originalClassFlags: [(flag: UInt32, symbol: String)] = [
        (0x8, "FIGHTER"), (0x10, "MAGE"), (0x20, "CLERIC"), (0x40, "THIEF"), (0x80, "DRUID"), (0x100, "RANGER"),
    ]

    public init(header: CREHeader, classSymbol: String?) {
        guard let classSymbol, classSymbol.contains("_") else { self = .single; return }
        let parts = classSymbol.uppercased().split(separator: "_").map(String.init)
        let flags = header.dword(at: 0x10)
        func name(_ symbol: String) -> String { symbol.prefix(1) + symbol.dropFirst().lowercased() }
        if let old = Self.originalClassFlags.first(where: { flags & $0.flag != 0 && parts.contains($0.symbol) }),
           let new = parts.first(where: { $0 != old.symbol }), let index = parts.firstIndex(of: old.symbol) {
            let levels = header.levels
            self = .dualClass(newClass: name(new), oldClass: name(old.symbol),
                              oldLevel: levels.indices.contains(index) ? Int(levels[index]) : 0)
        } else {
            self = .multiclass(classes: parts.map(name), each: Int(header.xp) / max(parts.count, 1))
        }
    }
}

extension GameText {
    /// The game's experience cap for a class: `XPCAP.2DA` (or the table a campaign names in
    /// `CAMPAIGN.2DA`'s `XPCAP` column), row by class symbol. The cap is on the XP field, so a
    /// multiclass character's total (IWD:EE: fighter/mage/thief 22,500,000). Nil without the table.
    public func experienceCap(classID: UInt8, campaign: String) -> Int? {
        var tableName = "XPCAP"
        if !campaign.isEmpty, let campaigns = try? resources.twoDA("CAMPAIGN"),
           let named = campaigns.value(row: campaign.uppercased(), column: "XPCAP"), named != "*" {
            tableName = named
        }
        guard let table = try? resources.twoDA(tableName), let symbol = symbol("CLASS", Int(classID)) else { return nil }
        return table.int(row: symbol.uppercased(), column: "VALUE")
    }

    public func experienceShare(_ header: CREHeader) -> ExperienceShare {
        ExperienceShare(header: header, classSymbol: symbol("CLASS", Int(header.classID)))
    }
}
