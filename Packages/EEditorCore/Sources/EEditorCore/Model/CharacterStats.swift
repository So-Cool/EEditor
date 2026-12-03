/// The Overview's values as the game shows them: what's saved, plus game-table bonuses
/// (Strength, Dexterity, Constitution, weapon proficiency) and the creature's effects and worn
/// items (`statModifiers`). Saves store the class's own values: max HP without the Constitution
/// bonus (an IWD:EE level 1 fighter with CON 18 stores 10, the d10's maximum), THAC0 and saves
/// from the class tables.
public struct StatBreakdown: Sendable, Equatable {
    public let saved: Int
    public let value: Int
    /// As shown: "18/00" for exceptional strength, else the number.
    public let shown: String
    /// What makes it up, one line each: "70 saved", "+ 28 Constitution (7 levels × 4)", …
    public let lines: [String]
    /// Set where EEditor can't work it out exactly, saying why.
    public let footnote: String?

    /// Whether anything changes the saved value or is worth listing.
    public var hasChanges: Bool { lines.count > 1 }
    public var isApproximate: Bool { footnote != nil }
}

/// A bonus from a game table, in the stat's own terms (a +1 to-hit bonus is −1 THAC0).
struct TableBonus {
    let label: String
    let amount: Int

    var description: String {
        amount < 0 ? String(localized: "− \(-amount) \(label)", bundle: .module) : String(localized: "+ \(amount) \(label)", bundle: .module)
    }
}

extension CRE {
    /// The Overview's stats in game. `stars` gives a proficiency's stars in effect (STATS.IDS
    /// value), which for a dual-class character depends on whether the original class is back.
    public func overviewStats(text: GameText, modifiers: [CharacterStat: [StatModifier]],
                              stars: (Int) -> Int) -> [CharacterStat: StatBreakdown] {
        var result: [CharacterStat: StatBreakdown] = [:]
        func compute(_ stat: CharacterStat, base: [TableBonus] = [], bonuses: [TableBonus] = [], notes: [String] = [],
                     footnote: String? = nil, effectsOf: CharacterStat? = nil) -> StatBreakdown {
            let saved = stat.saved(header)
            // `base` bonuses (Constitution HP) first; then the stat's own effects (the best set:
            // armour sets the base AC; then adds and percentages: a potion's 90% THAC0 scales the
            // saved THAC0, not the weapon's bonuses); then the other table bonuses and to-hit
            // bonuses (opcode 278); per-type AC and notes last, listed but not counted.
            let all = StatModifier.ordered(modifiers[effectsOf ?? stat] ?? [], lowerIsBetter: stat.lowerIsBetter)
            let counted = all.filter { $0.qualifier == nil }
            let own = counted.filter { $0.opcode != 278 }, toHit = counted.filter { $0.opcode == 278 }
            var value = saved + base.reduce(0) { $0 + $1.amount }
            value = StatModifier.apply(own, to: value, lowerIsBetter: stat.lowerIsBetter)
            value += bonuses.reduce(0) { $0 + $1.amount }
            value = StatModifier.apply(toHit, to: value)
            var lines = [String(localized: "\(saved) saved", bundle: .module)]
            lines += base.map(\.description)
            lines += own.map(\.description)
            lines += bonuses.map(\.description)
            lines += toHit.map(\.description)
            lines += all.filter { $0.qualifier != nil }.map(\.description)
            lines += notes
            return StatBreakdown(saved: saved, value: value, shown: "\(value)", lines: lines, footnote: footnote)
        }

        for stat: CharacterStat in [.dexterity, .constitution, .intelligence, .wisdom, .charisma] {
            result[stat] = compute(stat)
        }
        result[.strength] = strength(modifiers: modifiers)
        let strength = result[.strength]!.value
        let strengthBonus = strength == 18 ? strengthBonusInGame(modifiers: modifiers) : 0
        let dexterity = result[.dexterity]!.value
        let constitution = result[.constitution]!.value

        let hp = constitutionHP(text: text, constitution: constitution)
        result[.maxHP] = compute(.maxHP, base: hp.bonus.map { [$0] } ?? [], footnote: hp.footnote)
        // Current HP is saved without the Constitution bonus too (items and effects are in it).
        if let bonus = hp.bonus, let maxHP = result[.maxHP]?.value {
            let saved = Int(header.currentHP), value = min(saved + bonus.amount, maxHP)
            var lines = [String(localized: "\(saved) saved", bundle: .module), bonus.description]
            if value < saved + bonus.amount { lines.append(String(localized: "at most \(maxHP), the maximum", bundle: .module)) }
            result[.currentHP] = StatBreakdown(saved: saved, value: value, shown: "\(value)", lines: lines, footnote: hp.footnote)
        }

        var acBonuses: [TableBonus] = []
        if let ac = (try? text.resources.twoDA("DEXMOD"))?.int(row: "\(dexterity)", column: "AC"), ac != 0 {
            acBonuses.append(TableBonus(label: String(localized: "Dexterity", bundle: .module), amount: ac))
        }
        result[.armorClass] = compute(.armorClass, bonuses: acBonuses)

        let thac0 = thac0Bonuses(text: text, strength: strength, strengthBonus: strengthBonus, dexterity: dexterity, stars: stars)
        result[.thac0] = compute(.thac0, bonuses: thac0.bonuses, notes: thac0.notes, footnote: thac0.footnote)
        if offHandSlot(text: text) != nil {
            let offHand = thac0Bonuses(text: text, strength: strength, strengthBonus: strengthBonus, dexterity: dexterity,
                                       stars: stars, offHand: true)
            result[.thac0OffHand] = compute(.thac0OffHand, bonuses: offHand.bonuses, notes: offHand.notes,
                                            footnote: offHand.footnote, effectsOf: .thac0)
        }

        let saves: [(CharacterStat, String)] = [(.saveDeath, "DEATH"), (.saveWands, "WANDS"), (.savePolymorph, "POLY"),
                                                 (.saveBreath, "BREATH"), (.saveSpell, "SPELL")]
        let race = text.symbol("RACE", Int(header.race))?.uppercased() ?? ""
        let saveTable = ["DWARF", "GNOME", "HALFLING"].contains(race) ? try? text.resources.twoDA("SAVECNDH") : nil
        for (stat, row) in saves {
            let bonus = saveTable?.int(row: row, column: "\(constitution)") ?? 0
            result[stat] = compute(stat, bonuses: bonus == 0 ? [] : [TableBonus(label: String(localized: "Constitution (\(race.capitalized))", bundle: .module), amount: -bonus)])
        }
        return result
    }

    /// Strength with exceptional strength ("18/00" for 18/100) and the effects on both.
    private func strength(modifiers: [CharacterStat: [StatModifier]]) -> StatBreakdown {
        let saved = Int(header.strength), savedBonus = Int(header.strengthBonus)
        let value = StatModifier.apply(modifiers[.strength] ?? [], to: saved)
        let bonus = value == 18 ? strengthBonusInGame(modifiers: modifiers) : 0
        let lines = [String(localized: "\(Self.strengthText(saved, savedBonus)) saved", bundle: .module)] + StatModifier.ordered(modifiers[.strength] ?? []).map(\.description)
            + StatModifier.ordered(modifiers[.strengthBonus] ?? []).map { String(localized: "exceptional \($0.description)", bundle: .module) }
        return StatBreakdown(saved: saved, value: value, shown: Self.strengthText(value, bonus), lines: lines, footnote: nil)
    }

    private func strengthBonusInGame(modifiers: [CharacterStat: [StatModifier]]) -> Int {
        min(max(StatModifier.apply(modifiers[.strengthBonus] ?? [], to: Int(header.strengthBonus)), 0), 100)
    }

    /// "18/78", "18/00" for 18/100, else the number.
    public static func strengthText(_ strength: Int, _ bonus: Int) -> String {
        strength == 18 && bonus > 0 ? "18/" + (bonus >= 100 ? "00" : String(format: "%02d", bonus)) : "\(strength)"
    }

    /// `HPCONBON.2DA` per level while the class's HP table (`HPCLASS.2DA`) still rolls dice:
    /// the WARRIOR column for warriors (HP tables HPWAR and HPBARB), else OTHER. A multiclass
    /// warrior gets the WARRIOR column for every class (Jaheira, fighter 6 / druid 6, CON 17:
    /// (3 × 6 + 3 × 6) / 2 = 18, as the game shows).
    private func constitutionHP(text: GameText, constitution: Int) -> (bonus: TableBonus?, footnote: String?) {
        guard let conTable = try? text.resources.twoDA("HPCONBON"), let hpClass = try? text.resources.twoDA("HPCLASS"),
              let classSymbol = text.symbol("CLASS", Int(header.classID))?.uppercased() else { return (nil, nil) }
        let parts = classSymbol.split(separator: "_").map(String.init)
        let kit = text.proficiencyColumn(classID: Int(header.classID), kit: header.kit)
        func diceLevels(_ name: String, level: Int) -> (count: Int, warrior: Bool) {
            guard let tableName = hpClass.value(row: name, column: "TABLE")?.uppercased(),
                  let table = try? text.resources.twoDA(tableName) else { return (0, false) }
            let rolling = (1 ... max(level, 1)).filter { level > 0 && (table.int(row: "\($0)", column: "ROLLS") ?? 0) > 0 }.count
            return (rolling, ["HPWAR", "HPBARB"].contains(tableName))
        }
        let levels = header.levels.map(Int.init)
        if parts.count == 1 {
            let name = kit.flatMap { hpClass.value(row: $0, column: "TABLE") != nil ? $0 : nil } ?? classSymbol
            let dice = diceLevels(name, level: levels.first ?? 0)
            let each = conTable.int(row: "\(constitution)", column: dice.warrior ? "WARRIOR" : "OTHER") ?? 0
            guard each != 0, dice.count > 0 else { return (nil, nil) }
            let label = dice.count == 1 ? String(localized: "Constitution (\(dice.count) level × \(each))", bundle: .module)
                : String(localized: "Constitution (\(dice.count) levels × \(each))", bundle: .module)
            return (TableBonus(label: label, amount: each * dice.count), nil)
        }
        // Dual-class: the original class's levels, then the new class's past them (the levels up to
        // the original's give no HP). Sorian, Kensai 13 → thief 39, CON 23: Kensai levels 1–9
        // roll dice, 9 × 6 = 54; thief dice stop at 10.
        if case let .dualClass(newClass, oldClass, oldLevel) = ExperienceShare(header: header, classSymbol: classSymbol),
           let oldIndex = parts.firstIndex(of: oldClass.uppercased()), let newIndex = parts.firstIndex(of: newClass.uppercased()),
           newIndex < levels.count {
            let oldName = kit.flatMap { hpClass.value(row: $0, column: "TABLE") != nil ? $0 : nil } ?? parts[oldIndex]
            let old = diceLevels(oldName, level: oldLevel)
            let new = diceLevels(parts[newIndex], level: levels[newIndex])
            let newCount = max(new.count - min(oldLevel, new.count), 0)
            let oldEach = conTable.int(row: "\(constitution)", column: old.warrior ? "WARRIOR" : "OTHER") ?? 0
            let newEach = conTable.int(row: "\(constitution)", column: new.warrior ? "WARRIOR" : "OTHER") ?? 0
            let bonus = old.count * oldEach + newCount * newEach
            guard bonus != 0 else { return (nil, nil) }
            func levelsText(_ count: Int, _ name: String, _ each: Int) -> String {
                count == 1 ? String(localized: "\(count) \(name) level × \(each)", bundle: .module)
                    : String(localized: "\(count) \(name) levels × \(each)", bundle: .module)
            }
            let oldLevels = levelsText(old.count, oldClass, oldEach)
            let label = newCount > 0
                ? String(localized: "Constitution (\(oldLevels), \(levelsText(newCount, newClass, newEach)))", bundle: .module)
                : String(localized: "Constitution (\(oldLevels))", bundle: .module)
            return (TableBonus(label: label, amount: bonus), nil)
        }
        // Multiclass: each class's levels, the total shared between the classes.
        let dice = parts.indices.filter { $0 < levels.count }.map { diceLevels(parts[$0], level: levels[$0]) }
        let column = dice.contains(where: \.warrior) ? "WARRIOR" : "OTHER"
        let each = conTable.int(row: "\(constitution)", column: column) ?? 0
        let count = dice.reduce(0) { $0 + $1.count }
        let bonus = each * count / parts.count
        guard bonus != 0 else { return (nil, nil) }
        let label = String(localized: "Constitution (\(count) levels × \(each) / \(parts.count) classes)", bundle: .module)
        // Checked in game with equal levels only.
        let equal = Set(dice.map(\.count)).count == 1
        return (TableBonus(label: label, amount: bonus),
                equal ? nil : String(localized: "With different levels in each class, the game's split of the Constitution bonus may differ.", bundle: .module))
    }

    /// Strength's to-hit bonus (`STRMOD.2DA`, plus `STRMODEX.2DA` at 18/xx), and the selected
    /// weapon's: its proficiency (`WSPECIAL.2DA`) and its own to-hit bonus.
    /// With two weapons, the off-hand one (in the shield slot) instead of the selected one. Either
    /// hand's two-weapon penalty (`STYLBONU.2DA` THAC0_RIGHT and THAC0_LEFT, by stars in
    /// two-weapon style) is noted, not counted: the record screen leaves it out (Sorian, three
    /// stars: −14 off-hand, not −12).
    private func thac0Bonuses(text: GameText, strength: Int, strengthBonus: Int, dexterity: Int, stars: (Int) -> Int,
                              offHand: Bool = false) -> (bonuses: [TableBonus], notes: [String], footnote: String?) {
        var bonuses: [TableBonus] = [], notes: [String] = []
        var footnote: String?
        let offHandSlot = offHandSlot(text: text)
        let weaponSlot = offHand ? offHandSlot : selectedWeaponSlot
        let weapon = weaponSlot.flatMap { item(inSlot: $0) }.flatMap { try? text.resources.item($0.resource.name) }
        let abilityIndex = offHand ? 0 : selectedAbility
        let ability = weapon.flatMap { $0.abilities.indices.contains(abilityIndex) ? $0.abilities[abilityIndex] : $0.abilities.first }
        let isAmmunition = weaponSlot.map { $0 >= 13 } ?? false
        let isRanged = isAmmunition || ability.map { $0.attackType != 1 } ?? false
        let launcherSlot = launcherSlot(text: text)
        let launcher = launcherSlot.flatMap { item(inSlot: $0) }.flatMap { try? text.resources.item($0.resource.name) }
        if isRanged {
            if let missile = (try? text.resources.twoDA("DEXMOD"))?.int(row: "\(dexterity)", column: "MISSILE"), missile != 0 {
                bonuses.append(TableBonus(label: String(localized: "Dexterity", bundle: .module), amount: -missile))
            }
        } else {
            var toHit = (try? text.resources.twoDA("STRMOD"))?.int(row: "\(strength)", column: "TO_HIT") ?? 0
            if strength == 18, strengthBonus > 0 {
                toHit += (try? text.resources.twoDA("STRMODEX"))?.int(row: "\(strengthBonus)", column: "TO_HIT") ?? 0
            }
            if toHit != 0 { bonuses.append(TableBonus(label: String(localized: "Strength \(Self.strengthText(strength, strengthBonus))", bundle: .module), amount: -toHit)) }
        }
        func name(_ slot: Int) -> String { item(inSlot: slot).flatMap { text.itemInfo($0.resource.name)?.name } ?? String(localized: "weapon", bundle: .module) }
        // Ammunition: the launcher's proficiency, and both to-hit bonuses.
        if let weapon, let slot = weaponSlot {
            let wieldedItem = isAmmunition ? launcher : weapon
            if let wieldedItem, let wieldedSlot = isAmmunition ? launcherSlot : slot, wieldedItem.proficiency > 0 {
                let count = stars(Int(wieldedItem.proficiency))
                if let hit = (try? text.resources.twoDA("WSPECIAL"))?.int(row: "\(count)", column: "HIT"), hit != 0 {
                    bonuses.append(TableBonus(label: String(localized: "proficiency (\(String(repeating: "★", count: count)))", bundle: .module), amount: -hit))
                }
                if count == 0 { footnote = String(localized: "No stars in \(name(wieldedSlot))'s proficiency: the game's penalty for that isn't included.", bundle: .module) }
            }
            if let launcher, let launcherSlot, isAmmunition, let toHit = launcher.abilities.first?.thac0Bonus, toHit != 0 {
                bonuses.append(TableBonus(label: name(launcherSlot), amount: -Int(toHit)))
            }
            if let toHit = ability?.thac0Bonus, toHit != 0 {
                bonuses.append(TableBonus(label: name(slot), amount: -Int(toHit)))
            }
            if isAmmunition, launcher == nil { footnote = String(localized: "No launcher for this ammunition in the weapon slots.", bundle: .module) }
        }
        if offHandSlot != nil, let style = (try? text.resources.twoDA("STYLBONU")) {
            let proficiency = (try? text.resources.twoDA("WEAPPROF"))?.int(row: "2WEAPON", column: "ID") ?? 114
            let count = stars(proficiency)
            if let penalty = style.int(row: "TWOWEAPON-\(min(count, 3))", column: offHand ? "THAC0_LEFT" : "THAC0_RIGHT"), penalty != 0 {
                let starsText = count == 0 ? String(localized: "no stars", bundle: .module) : String(repeating: "★", count: count)
                let label = offHand ? String(localized: "off-hand, two-weapon style (\(starsText))", bundle: .module)
                    : String(localized: "main hand, two-weapon style (\(starsText))", bundle: .module)
                let penaltyText = TableBonus(label: label, amount: penalty).description
                notes.append(String(localized: "Not on the record screen: \(penaltyText)", bundle: .module))
            }
        }
        return (bonuses, notes, footnote)
    }
}

extension CRE {
    /// The selected weapon's ability (the word after the selected weapon); 0 for the first.
    public var selectedAbility: Int { itemSlots.count == 40 ? Int(itemSlots[39]) : 0 }

    /// The layout's equipped slots, without the shield slot while a two-handed weapon is wielded
    /// (Sorian's Crom Faeyr stays there, inactive, while he fights with Carsomyr).
    public func wornSlots(text: GameText) -> [Int] {
        let wielded = selectedWeaponSlot.map { $0 >= 13 ? launcherSlot(text: text) : $0 } ?? nil
        let weapon = wielded.flatMap { item(inSlot: $0) }.flatMap { try? text.resources.item($0.resource.name) }
        let isTwoHanded = weapon.map { $0.flags & 0x2 != 0 } == true // IESDP ITM flags bit 1
        return (0 ..< itemSlotCount).filter { slot in
            text.inventoryLayout.slots[slot]?.group == .equipped && !(isTwoHanded && slot == 2) // the shield slot
        }
    }

    /// A weapon in the shield slot, used in the off hand while the selected weapon is a one-handed
    /// melee one.
    public func offHandSlot(text: GameText) -> Int? {
        guard itemSlots.count == 40, let selected = selectedWeaponSlot, selected < 13,
              let main = item(inSlot: selected), let mainItem = try? text.resources.item(main.resource.name),
              mainItem.abilities.first?.attackType == 1, mainItem.flags & 0x2 == 0, // not two-handed (IESDP ITM flags bit 1)
              let offHand = item(inSlot: 2), let itm = try? text.resources.item(offHand.resource.name),
              itm.abilities.first?.attackType == 1 else { return nil }
        return 2
    }

    /// With ammunition selected, the weapon slot holding its launcher: the first one with a
    /// launcher of the kind the ammunition needs (ITM ability "launcher required": 1 bow, 2
    /// crossbow, 3 sling; item types 15, 27 and 18, IESDP "ITM V1").
    public func launcherSlot(text: GameText) -> Int? {
        guard let slot = selectedWeaponSlot, slot >= 13, let ammunition = item(inSlot: slot),
              let required = (try? text.resources.item(ammunition.resource.name))?.abilities.first?.launcherRequired,
              let type: UInt16 = [1: 15, 2: 27, 3: 18][required] else { return nil }
        return (9 ... 12).first { weaponSlot in
            guard let item = item(inSlot: weaponSlot), let itm = try? text.resources.item(item.resource.name) else { return false }
            return itm.itemType == type && itm.abilities.first?.attackType == 4
        }
    }
}
