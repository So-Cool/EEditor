import Foundation

public enum HighLevelAbilityEditError: Error, Equatable, LocalizedError {
    case notTaken(String)
    case noSpell(String)
    /// The ability's spell has effects that don't last for good (SPPR723 summons for a time).
    case notPermanent(String)

    public var errorDescription: String? {
        switch self {
        case let .notTaken(resref): String(localized: "\(resref) hasn't been taken.", bundle: .module)
        case let .noSpell(resref): String(localized: "The game has no spell \(resref).", bundle: .module)
        case let .notPermanent(resref): String(localized: "\(resref) does something for a while rather than for good, so EEditor can't add it. Take it in the game.", bundle: .module)
        }
    }
}

/// Taking and giving back high-level abilities as the game records them (fixture
/// `bg2ee/soa-high-level-abilities`): every pick adds an opcode 313 effect naming the ability;
/// an innate one (`GA_`) adds the spell to the innate abilities once and one more use per pick;
/// a passive one (`AP_`, e.g. Use Any Item) stores the spell's effects, as cast on the character.
extension CRE {
    /// How many times each HLA was taken (its opcode 313 records), by resref.
    public var highLevelAbilityPicks: [String: Int] {
        var picks: [String: Int] = [:]
        for effect in effects where effect.opcode == 313 && !effect.resource.isEmpty {
            picks[effect.resource.name.uppercased(), default: 0] += 1
        }
        return picks
    }

    /// Takes the ability once more. A passive one needs its spell; its effects are those of the
    /// spell's ability for `casterLevel`, filled in as the engine fills a cast's effects.
    /// `gameTime` is in ticks: the GAM's game time × 15 (the fixtures' spell effects were applied
    /// a few ticks after 2103 × 15 and 2121 × 15).
    public mutating func addHighLevelAbility(_ hla: GameText.HighLevelAbility, spell: SPL?, casterLevel: Int,
                                             gameTime: UInt32) throws {
        let resref = ResRef(hla.resref)
        if hla.isPassive {
            guard let spell else { throw HighLevelAbilityEditError.noSpell(hla.resref) }
            try insertEffects(try passiveEffects(hla.resref, spell: spell, casterLevel: casterLevel, gameTime: gameTime))
        } else if knownSpells.contains(where: { $0.resource.matches(resref) && $0.type == Self.innateType }) {
            try memorize(resref, level: 0, type: Self.innateType)
        } else {
            try addKnownSpell(resref, level: 0, type: Self.innateType, spontaneous: false)
        }
        var record = newEffect(opcode: 313)
        record.resource = resref
        try insertEffects([record])
    }

    /// Gives back one pick: its last 313 record; for a passive ability the last set of effects
    /// it stored (as many as its spell has, else all of them); for an innate one a use, and the
    /// spell itself when no pick is left.
    public mutating func removeHighLevelAbility(_ hla: GameText.HighLevelAbility, spell: SPL?) throws {
        let resref = ResRef(hla.resref)
        guard let record = effects.lastIndex(where: { $0.opcode == 313 && $0.resource.matches(resref) }) else {
            throw HighLevelAbilityEditError.notTaken(hla.resref)
        }
        effects.remove(at: record)
        if hla.isPassive {
            let stored = effects.indices.filter { effects[$0].parentResource?.matches(resref) == true && effects[$0].opcode != 313 }
            // As many as the pick added: the spell's ability for the caster level it was taken at.
            // (No level recorded, 0: the highest ability, as before levels were recorded.)
            let level = stored.last.flatMap { effects[$0].casterLevel.map(Int.init) }.flatMap { $0 > 0 ? $0 : nil } ?? Int.max
            let kept = spell.flatMap { Self.passiveAbility($0, casterLevel: level) }?.effects.filter { $0.timing == 9 }.count
            let perPick = kept ?? stored.count
            for index in stored.suffix(perPick > 0 ? perPick : stored.count).reversed() { effects.remove(at: index) }
        } else if (highLevelAbilityPicks[hla.resref.uppercased()] ?? 0) == 0 {
            if let known = knownSpells.firstIndex(where: { $0.resource.matches(resref) && $0.type == Self.innateType }) {
                try removeKnownSpell(at: known)
            }
        } else if let row = memorizationRow(level: 0, type: Self.innateType),
                  let use = memorized(row: row).lastIndex(where: { $0.resource.matches(resref) }) {
            try forget(memorizedIndex: use)
        }
    }

    /// The spell's ability for a caster level: the last one it qualifies for, else the first.
    static func passiveAbility(_ spell: SPL, casterLevel: Int) -> SpellAbility? {
        spell.abilities.last { Int($0.levelRequired) <= casterLevel } ?? spell.abilities.first
    }

    /// A passive ability's effects as the engine stores them after casting it on the character
    /// (checked byte for byte against the fixture's Use Any Item): the permanent ones (timing 9;
    /// timing 1, such as the cast's visual, takes effect once and isn't kept), with the parent
    /// spell, its school, secondary type and flags, the caster level, when, and where (the
    /// creature's position as its other spell effects record it, else none). The engine also
    /// sets dispel/resistance bit 3 on every effect a spell applies (every fixture: 2 → 10, 3 → 11).
    func passiveEffects(_ resref: String, spell: SPL, casterLevel: Int, gameTime: UInt32) throws -> [Effect] {
        guard let ability = Self.passiveAbility(spell, casterLevel: casterLevel) else { return [] }
        guard ability.effects.allSatisfy({ [1, 9].contains($0.timing) }) else { throw HighLevelAbilityEditError.notPermanent(resref) }
        let located = effects.last { ($0.parentResourceType ?? 0) == 1 && $0.casterX != 0xFFFF_FFFF }
        return ability.effects.filter { $0.timing == 9 }.map { block in
            var effect = block.convertedToV2()
            effect.dispelResistance |= 8
            // The engine writes the name zero-padded; spell files may hold bytes after it.
            effect.resource = ResRef(block.resource.name)
            effect.parentResourceType = 1
            effect.parentResource = ResRef(resref)
            effect.parentResourceFlags = spell.flags
            effect.school = UInt32(spell.school)
            effect.secondaryType = UInt32(spell.secondaryType)
            effect.casterLevel = UInt32(clamping: casterLevel)
            effect.timeApplied = gameTime
            if let located {
                effect.casterX = located.casterX
                effect.casterY = located.casterY
                effect.targetX = located.targetX
                effect.targetY = located.targetY
            }
            return effect
        }
    }
}
