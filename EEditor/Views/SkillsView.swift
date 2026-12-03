import EEditorCore
import SwiftUI

/// Thief skills, lore, luck, morale, resistances and weapon proficiencies.
/// Takes the model as a parameter (environment objects in leaf views).
struct SkillsView: View {
    let member: Int
    let document: SaveDocumentModel

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if document.creature(member) == nil {
                        Text("This character's data couldn't be read.").foregroundStyle(.secondary)
                    } else {
                        ProportionalColumns(weights: [3, 3, 2], spacing: 16) {
                            StatBox("Thief skills") {
                                ForEach(document.thiefSkills, id: \.column) { skill in thiefSkillRow(skill) }
                            }
                            StatBox("Other") {
                                statRow("Lore", .lore, 0 ... 255, width: 50)
                                numberRow("Luck", \.luckValue, -20 ... 20, width: 50)
                                numberRow("Tracking", \.tracking, 0 ... 255, width: 50)
                                numberRow("Turn undead", \.turnUndeadLevel, 0 ... 255, width: 50)
                                numberRow("Morale", \.morale, 0 ... 20, width: 50)
                                numberRow("Morale break", \.moraleBreak, 0 ... 20, width: 50)
                                numberRow("Morale recovery", \.moraleRecoveryTime, 0 ... 65535, width: 50)
                                numberRow("Fatigue", \.fatigue, 0 ... 100, width: 50)
                                numberRow("Intoxication", \.intoxication, 0 ... 100, width: 50)
                            }
                            StatBox("Resistances (%)") {
                                statRow("Fire", .fire, 0 ... 100)
                                statRow("Cold", .cold, 0 ... 100)
                                statRow("Electricity", .electricity, 0 ... 100)
                                statRow("Acid", .acid, 0 ... 100)
                                statRow("Magic", .magic, 0 ... 100)
                                statRow("Magic fire", .magicFire, 0 ... 100)
                                statRow("Magic cold", .magicCold, 0 ... 100)
                                statRow("Slashing", .slashing, 0 ... 100)
                                statRow("Crushing", .crushing, 0 ... 100)
                                statRow("Piercing", .piercing, 0 ... 100)
                                statRow("Missile", .missile, 0 ... 100)
                            }
                        }
                        Text("Values as saved. Where the game adds to one (race, Dexterity, items, spells), the in-game value is shown beside it; ⓘ says what makes it up. The game recalculates lore when the character levels up.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        ProficienciesBox(member: member, document: document)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: viewport.size.height, alignment: .top)
                .endsEditingOnBackgroundClick()
            }
            .endsEditingOnBackgroundClick()
        }
    }

    private func thiefSkillRow(_ skill: (column: String, label: String, field: WritableKeyPath<CREHeader, UInt8>)) -> some View {
        let stored = document.value(member, skill.field)
        let bonus = document.skillBonus(skill.column, member: member) ?? SkillBonus()
        let stat = CharacterStat.allCases.first { $0.field == skill.field }
        let modifiers = stat.flatMap { document.statModifiers(member)[$0] } ?? []
        var parts = [String(localized: "\(stored) saved")]
        if bonus.race != 0 { parts.append(String(localized: "\(Self.signed(bonus.race)) race")) }
        if bonus.dexterity != 0 { parts.append(String(localized: "\(Self.signed(bonus.dexterity)) Dexterity")) }
        return GridRow {
            Text(skill.label).foregroundStyle(.secondary)
            NumberField(title: skill.label, value: binding(skill.field), range: 0 ... 255, width: 42)
            EditedDot(document.isEdited(member, skill.field))
            inGame(skill.label, StatModifier.apply(modifiers, to: stored + bonus.total), shown: bonus.total != 0 || !modifiers.isEmpty,
                   breakdown: parts + StatModifier.ordered(modifiers).map(\.description), approximate: modifiers.contains(where: \.isApproximate))
        }
    }

    /// "95 in game ⓘ", when something changes the saved value.
    @ViewBuilder private func inGame(_ label: String, _ value: Int, shown: Bool, breakdown: [String], approximate: Bool) -> some View {
        if shown {
            InGameValue(label: label, value: "\(value)", lines: breakdown,
                        footnote: approximate ? String(localized: "The game scales permanent thief-skill bonuses from effects (THIEFSCL.2DA); EEditor adds them unscaled.") : nil)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    /// A stat row whose effects (items, spells, innate abilities) are shown as the in-game value.
    private func statRow(_ label: LocalizedStringResource, _ stat: CharacterStat, _ range: ClosedRange<Int>, width: CGFloat = 42) -> some View {
        let label = String(localized: label)
        let field = stat.field ?? \.lore // every Skills tab stat has a one-byte field
        let modifiers = document.statModifiers(member)[stat] ?? []
        let stored = document.value(member, field)
        return GridRow {
            Text(label).foregroundStyle(.secondary)
            NumberField(title: label, value: binding(field), range: range, width: width)
            EditedDot(document.isEdited(member, field))
            inGame(label, StatModifier.apply(modifiers, to: stored), shown: !modifiers.isEmpty,
                   breakdown: [String(localized: "\(stored) saved")] + StatModifier.ordered(modifiers).map(\.description), approximate: false)
        }
    }

    private static func signed(_ value: Int) -> String { value < 0 ? "− \(-value)" : "+ \(value)" }

    private func numberRow<T: FixedWidthInteger>(_ label: LocalizedStringResource, _ field: WritableKeyPath<CREHeader, T>,
                                                  _ range: ClosedRange<Int>, width: CGFloat = 42) -> some View {
        let label = String(localized: label)
        return GridRow {
            Text(label).foregroundStyle(.secondary)
            NumberField(title: label, value: binding(field), range: range, width: width)
            EditedDot(document.isEdited(member, field))
        }
    }

    private func binding<T: FixedWidthInteger>(_ field: WritableKeyPath<CREHeader, T>) -> Binding<Int> {
        Binding(get: { document.value(member, field) }, set: { document.setValue(member, field, $0) })
    }
}

/// One row per proficiency the game lists, with stars; dual-class characters get a column for
/// each class.
private struct ProficienciesBox: View {
    let member: Int
    let document: SaveDocumentModel

    var body: some View {
        let stars = document.proficiencies(member)
        let layout = document.proficiencyLayout(member)
        GroupBox {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                if let dual = layout.dualClass {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        Text(dual.new).font(.caption).foregroundStyle(.secondary)
                        Text(layout.isOriginalActive ? "\(dual.original) (original)" : "\(dual.original) (original, inactive)")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("In game").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(document.weaponProficiencies) { proficiency in
                    let current = stars[proficiency.id] ?? ProficiencyStars(active: 0)
                    GridRow {
                        HStack(spacing: 4) {
                            Text(proficiency.name).foregroundStyle(.secondary)
                            EditedDot(document.isProficiencyEdited(proficiency.id, member: member))
                        }
                        StarPicker(value: current.active, maximum: layout.maximum(proficiency)) {
                            document.setProficiency(proficiency.id, ProficiencyStars(active: $0, original: current.original), member: member)
                        }
                        if layout.dualClass != nil {
                            StarPicker(value: current.original, maximum: layout.maximum(proficiency, original: true)) {
                                document.setProficiency(proficiency.id, ProficiencyStars(active: current.active, original: $0), member: member)
                            }
                            let effective = current.effective(isOriginalActive: layout.isOriginalActive)
                            Text(effective == 0 ? "–" : String(repeating: "★", count: effective))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .controlSize(.small)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .endsEditingOnClick()
        } label: {
            HStack(spacing: 4) {
                Text("Weapon proficiencies")
                if let dual = layout.dualClass {
                    NoteButton(title: String(localized: "Dual-class proficiencies"), lines: [
                        String(localized: "\(dual.new): the stars of the new class."),
                        String(localized: "\(dual.original): the stars kept from the original class."),
                        String(localized: "Until the original class is regained, only the \(dual.new) stars count."),
                        String(localized: "Once it's regained, the higher of the two counts, and \(dual.new) may go up to the \(dual.original) maximum."),
                    ])
                    .controlSize(.small)
                }
            }
        }
    }
}

/// Five stars: click one to set that many, click the last filled one to go one lower. The
/// class's maximum (WEAPPROF) is shown; more is allowed (the game accepts it) but marked.
private struct StarPicker: View {
    let value: Int
    let maximum: Int?
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1 ... 5, id: \.self) { n in
                Image(systemName: n <= value ? "star.fill" : "star")
                    .foregroundStyle(n <= value ? (isAboveMaximum(n) ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint)) : AnyShapeStyle(.tertiary))
                    .contentShape(Rectangle())
                    .onTapGesture { set(n == value ? n - 1 : n) }
            }
            if value > 5 { Text("+\(value - 5)").font(.caption).foregroundStyle(.orange) }
            Text(maximum.map { String(localized: "max \($0)") } ?? "").font(.caption).foregroundStyle(.tertiary)
                .frame(width: 40, alignment: .leading)
        }
        .help(maximum.map { value > $0 ? String(localized: "Above the class's maximum of \($0)") : String(localized: "Class maximum: \($0)") } ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(value) stars")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(min(value + 1, 7))
            case .decrement: set(max(value - 1, 0))
            @unknown default: break
            }
        }
    }

    private func isAboveMaximum(_ n: Int) -> Bool { maximum.map { n > $0 } ?? false }
}
