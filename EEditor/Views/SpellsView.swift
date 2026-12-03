import AppKit
import EEditorCore
import SwiftUI

/// Active sequencers/contingencies, the spellbook by type and level, and memorized spells, editable:
/// add/remove known spells (spell picker), memorize/forget/replace, ready/spent, casts left for spontaneous casters.
/// Takes the model as a parameter (environment objects).
struct SpellsView: View {
    let details: CharacterDetails?
    let images: ImageCache
    /// Sections folded by the user, by title.
    @Binding var folded: Set<String>
    let document: SaveDocumentModel
    let member: Int
    @State private var picker: SpellPickerRequest?
    @State private var isChoosingHLA = false
    @State private var message: String?

    var body: some View {
        if let details, !spellTypes(details).isEmpty || !details.storedSpells.isEmpty || hasHighLevelAbilities(details) {
            // A scroll view rather than a List: List highlights a whole level row when one chip's
            // context menu opens.
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !details.storedSpells.isEmpty {
                        SectionHeader(title: String(localized: "Active"), isExpanded: isExpanded("Active")).spellsHeader()
                        if isExpanded("Active").wrappedValue {
                            ForEach(details.storedSpells, id: \.rowID) { stored in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(stored.source).font(.headline)
                                    HStack(spacing: 12) {
                                        ForEach(Array(zip(stored.spellRefs, stored.spells).enumerated()), id: \.offset) { _, spell in
                                            SpellChip(resref: spell.0, name: spell.1, images: images, document: document)
                                        }
                                    }
                                    if let condition = stored.condition {
                                        Text("Triggers: \(condition)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 6)
                                Divider()
                            }
                        }
                    }
                    ForEach(spellTypes(details), id: \.rowID) { type in
                        typeSection(type, details)
                    }
                    if hasHighLevelAbilities(details) {
                        highLevelAbilitiesSection(details.highLevelAbilities)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            // A new member starts a new stack, so no row of the previous one is reused.
            .id(member)
            .overlay(alignment: .bottom) { messageBanner }
            .sheet(item: $picker) { request in
                SpellPicker(request: request, document: document, member: member, images: images) { spell in
                    report(document.addKnownSpell(spell.resref, member: member, level: request.level - 1,
                                                  type: UInt16(request.type.rawValue)))
                }
            }
            .sheet(isPresented: $isChoosingHLA) {
                HighLevelAbilityPicker(document: document, member: member, images: images)
            }
            .task(id: message) {
                guard message != nil, (try? await Task.sleep(for: .seconds(4))) != nil else { return }
                message = nil
            }
        } else {
            ContentUnavailableView("No spells", systemImage: "sparkles")
        }
    }

    /// One spell type's header and, unless folded, its levels.
    @ViewBuilder private func typeSection(_ type: CharacterDetails.SpellType, _ details: CharacterDetails) -> some View {
        SectionHeader(title: type.label, isExpanded: isExpanded(type.label)).spellsHeader()
        if isExpanded(type.label).wrappedValue {
            ForEach(levels(details, type).map { LevelKey(type: type, level: $0) }) { key in
                LevelRow(level: key.level, type: type, images: images, document: document, member: member,
                         known: details.knownSpells.filter { $0.type == type && $0.level == key.level },
                         memorization: details.memorization.first { $0.type == type && $0.level == key.level },
                         report: report) {
                    picker = SpellPickerRequest(type: type, level: key.level)
                }
                Divider()
            }
        }
    }

    /// Taken HLAs, or a class that can take them.
    private func hasHighLevelAbilities(_ details: CharacterDetails) -> Bool {
        !details.highLevelAbilities.isEmpty || document.highLevelAbilityTable(member) != nil
    }

    /// The HLAs taken: innate ones also appear under Innate; passive ones (Use Any Item) only
    /// here. Add… takes one (the class's table), − gives one pick back.
    @ViewBuilder private func highLevelAbilitiesSection(_ taken: [CharacterDetails.TakenHighLevelAbility]) -> some View {
        SectionHeader(title: String(localized: "High-Level Abilities"), isExpanded: isExpanded("High-Level Abilities"),
                      isEdited: document.isHighLevelAbilityEdited(nil, member: member)).spellsHeader()
        if isExpanded("High-Level Abilities").wrappedValue {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(taken) { hla in
                    HStack(spacing: 6) {
                        Button("Give Back One", systemImage: "minus.circle") {
                            report(document.removeHighLevelAbility(hla.resref, member: member))
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help(hla.count > 1 ? "Give back one of the \(hla.count) picks" : "Give it back")
                        SpellChip(resref: hla.resref, name: hla.name, images: images, document: document)
                        if hla.count > 1 { Text("×\(hla.count)").foregroundStyle(.secondary) }
                        EditedDot(document.isHighLevelAbilityEdited(hla.resref, member: member))
                        if hla.isPassive {
                            Text("Passive").font(.caption)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(.quaternary))
                                .help("Applied as effects rather than cast from the spellbook")
                        }
                    }
                }
                if document.highLevelAbilityTable(member) != nil {
                    Button("Add…", systemImage: "plus.circle") { isChoosingHLA = true }
                        .buttonStyle(.borderless)
                        .help("Take a high-level ability from the class's list")
                }
            }
            .padding(.vertical, 8)
            Divider()
        }
    }

    private func report(_ problem: String?) {
        guard let problem else { return }
        message = problem
        NSSound.beep()
    }

    @ViewBuilder private var messageBanner: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle")
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 12)
        }
    }

    private func isExpanded(_ section: String) -> Binding<Bool> {
        Set.expandedBinding($folded, for: section)
    }

    /// Types with spells or slots (a caster can add spells to an empty spellbook).
    private func spellTypes(_ d: CharacterDetails) -> [CharacterDetails.SpellType] {
        Set(d.knownSpells.map(\.type) + d.memorization.filter { !$0.spells.isEmpty || $0.slots > 0 }.map(\.type)).sorted()
    }

    private func levels(_ d: CharacterDetails, _ type: CharacterDetails.SpellType) -> [Int] {
        Set(d.knownSpells.filter { $0.type == type }.map(\.level)
            + d.memorization.filter { $0.type == type && (!$0.spells.isEmpty || $0.slots > 0) }.map(\.level)).sorted()
    }
}

/// What the spell picker adds: a type and level of the spellbook.
struct SpellPickerRequest: Identifiable {
    let type: CharacterDetails.SpellType
    let level: Int
    var id: String { "\(type.rawValue)-\(level)" }
}

// LazyVStack caches rows by id across the whole stack, so ids must be unique in it: a bare level
// number would make "level 1" of Priest, Wizard and Innate the same row.
private extension CharacterDetails.StoredSpells {
    var rowID: String { "stored-\(id)" }
}

private extension CharacterDetails.SpellType {
    var rowID: String { "type-\(rawValue)" }
}

private struct LevelKey: Identifiable {
    let type: CharacterDetails.SpellType
    let level: Int
    var id: String { "level-\(type.rawValue)-\(level)" }
}

private extension View {
    func spellsHeader() -> some View {
        padding(.top, 14).padding(.bottom, 4)
    }
}

/// A rounded highlight under the pointer, so it's clear which chip a click or right-click acts on.
private struct HoverHighlight: ViewModifier {
    var isEnabled = true
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 5).fill(isEnabled && isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear)))
            .contentShape(RoundedRectangle(cornerRadius: 5))
            .onHover { isHovered = $0 }
    }
}

/// A spell's icon, with its name above its resref (as in the inventory).
private struct SpellChip: View {
    let resref: String
    let name: String
    let images: ImageCache
    /// Shows the ⓘ with the game's description.
    var document: SaveDocumentModel?
    var iconSize: CGFloat = 28

    var body: some View {
        HStack(spacing: 6) {
            IconImage(kind: .spell(resref), images: images, size: iconSize)
            VStack(alignment: .leading, spacing: 1) {
                TruncatingText(name)
                Text(name != resref ? resref : " ").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let document { InfoButton(subject: .spell(resref), document: document) }
        }
    }
}

/// One line of text that shows its full content on hover when it doesn't fit.
private struct TruncatingText: View {
    let text: String
    @State private var shownWidth: CGFloat = 0
    @State private var fullWidth: CGFloat = 0

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { shownWidth = $0 }
            .background {
                // The width it would need, measured without taking part in the layout.
                Text(text).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { fullWidth = $0 }
            }
            .help(fullWidth > shownWidth + 0.5 ? text : "")
    }
}

/// Memorized-slot tiles all have this size, empty or not, whatever the spell's name.
private enum SlotTile {
    static let width: CGFloat = 210
    static let height: CGFloat = 40
}

private struct LevelRow: View {
    let level: Int
    let type: CharacterDetails.SpellType
    let images: ImageCache
    let document: SaveDocumentModel
    let member: Int
    let known: [CharacterDetails.KnownSpell]
    let memorization: CharacterDetails.MemorizationLevel?
    let report: (String?) -> Void
    let add: () -> Void

    private var creType: UInt16 { UInt16(type.rawValue) }
    /// Innate abilities: one entry per use, and the slot count follows the uses (no empty slots).
    private var isInnate: Bool { type == .innate }
    private var isSpontaneous: Bool { memorization?.isSpontaneous ?? (document.spontaneousType(member) == creType) }

    /// Index of this level's first memorized spell in the creature's list.
    private var firstIndex: Int? {
        guard let cre = document.creature(member), let row = cre.memorizationRow(level: level - 1, type: creType) else { return nil }
        return Int(cre.memorizationInfo[row].firstMemorizedIndex)
    }

    var body: some View {
        let addedKnown = document.addedKnownSpells(member: member, level: level - 1, type: creType)
        let editedEntries = document.editedMemorizedEntries(member: member, level: level - 1, type: creType)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                EditedDot(document.isSpellLevelEdited(member: member, level: level - 1, type: creType))
                Text(type == .innate ? "Abilities" : "Level \(level)").font(.headline)
                Spacer()
                if let memorization { slotsSummary(memorization) }
            }
            // Known spells, plus Add.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(known) { spell in
                    HStack(spacing: 4) {
                        EditedDot(addedKnown.contains(spell.resref))
                        SpellChip(resref: spell.resref, name: spell.name, images: images, document: document)
                    }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .modifier(HoverHighlight())
                        .contextMenu {
                            if !isSpontaneous {
                                Button(isInnate ? "Add Use" : "Memorize") {
                                    report(document.memorize(spell.resref, member: member, level: level - 1, type: creType))
                                }
                            }
                            Button(isInnate ? "Remove Ability" : "Remove from Spellbook") {
                                report(document.removeKnownSpell(spell.resref, member: member, level: level - 1, type: creType))
                            }
                        }
                }
                Button(action: add) {
                    Label(type == .innate ? "Add Ability…" : "Add Spell…", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .help(type == .innate ? "Add an innate ability (high-level abilities included)" : "Add a level \(level) spell to the spellbook")
            }
            // Memorized slots (prepared casters and innate uses).
            if let memorization, !isSpontaneous, memorization.totalSlots > 0 || !memorization.spells.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: SlotTile.width, maximum: SlotTile.width), spacing: 8, alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    ForEach(0 ..< (isInnate ? memorization.spells.count : max(memorization.totalSlots, memorization.spells.count)), id: \.self) { i in
                        if i < memorization.spells.count, let first = firstIndex {
                            memorizedChip(memorization.spells[i], index: first + i, isEdited: editedEntries.contains(i))
                        } else {
                            emptySlot
                        }
                    }
                }
                .padding(.leading, 12)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func slotsSummary(_ m: CharacterDetails.MemorizationLevel) -> some View {
        if isSpontaneous, m.slots > 0 {
            HStack(spacing: 4) {
                EditedDot(document.isCastsLeftEdited(member: member, level: level - 1, type: creType))
                Text("Casts left").foregroundStyle(.secondary)
                NumberField(title: String(localized: "Casts left"), value: Binding(get: { m.castsLeft },
                                                                set: { report(document.setCastsLeft($0, member: member, level: level - 1, type: creType)) }),
                            range: 0 ... m.totalSlots, width: 30)
                Text("of \(m.totalSlots)\(Self.slotBreakdown(m))").foregroundStyle(.secondary)
                    .help(m.totalSlots > m.slots
                          ? "Items add casts. The game adds their copies when the character rests; Heal & Refill and Casts left add them too."
                          : "")
                EditedDot(document.isSlotCountEdited(member: member, level: level, type: type))
            }
            .font(.caption)
            .controlSize(.small)
        } else if isInnate, !m.spells.isEmpty {
            Text("\(m.spells.filter(\.castable).count) of \(m.spells.count) uses ready")
                .font(.caption).foregroundStyle(.secondary)
        } else if m.totalSlots > 0 || !m.spells.isEmpty {
            HStack(spacing: 4) {
                EditedDot(document.isSlotCountEdited(member: member, level: level, type: type))
                if m.spells.count > m.totalSlots {
                    Text("\(m.spells.count) memorized · \(m.totalSlots) slots\(Self.slotBreakdown(m)): the game may drop the extra \(m.spells.count - m.totalSlots)")
                        .foregroundStyle(.orange)
                } else {
                    Text("\(m.spells.filter(\.castable).count) of \(m.spells.count) ready · \(m.totalSlots) slots\(Self.slotBreakdown(m))")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)
        }
    }

    /// Where the slots come from, when it's more than what the save stores: "(3 + 2 Wisdom + 1
    /// items)", "(5 doubled by an item)".
    static func slotBreakdown(_ m: CharacterDetails.MemorizationLevel) -> String {
        guard m.wisdomSlots != 0 || m.itemSlots != 0 || m.isDoubled else { return "" }
        var parts = "\(max(m.slots, m.slotsAfterEffects))"
        if m.wisdomSlots != 0 { parts += " + " + String(localized: "\(m.wisdomSlots) Wisdom") }
        if m.itemSlots > 0 { parts += " + " + String(localized: "\(m.itemSlots) items") }
        if m.itemSlots < 0 { parts += " − " + String(localized: "\(-m.itemSlots) items") }
        if m.isDoubled { parts += (m.wisdomSlots != 0 || m.itemSlots != 0 ? ", " : " ") + String(localized: "doubled by an item") }
        return " (\(parts))"
    }

    /// A memorized spell (or innate use) with its ready mark and a dot if it's new or its
    /// ready/spent state changed: click toggles ready/spent; the menu forgets or replaces it.
    private func memorizedChip(_ spell: CharacterDetails.MemorizedSpell, index: Int, isEdited: Bool) -> some View {
        HStack(spacing: 5) {
            EditedDot(isEdited)
            Image(systemName: spell.castable ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(spell.castable ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            SpellChip(resref: spell.resref, name: spell.name, images: images, document: document, iconSize: 24)
                .opacity(spell.castable ? 1 : 0.55)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(width: SlotTile.width, height: SlotTile.height)
        .background(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary))
        .modifier(HoverHighlight())
        .onTapGesture { report(document.setReady(!spell.castable, member: member, memorizedIndex: index)) }
        .help(spell.castable ? "Ready — click to mark spent" : "Spent — click to mark ready")
        .contextMenu {
            Button(spell.castable ? "Mark Spent" : "Mark Ready") {
                report(document.setReady(!spell.castable, member: member, memorizedIndex: index))
            }
            Button(isInnate ? "Remove Use" : "Forget") { report(document.forget(member: member, memorizedIndex: index)) }
            if !isInnate, !known.isEmpty {
                Menu("Replace with") {
                    ForEach(known) { other in
                        Button(other.name) { report(document.replaceMemorized(member: member, memorizedIndex: index, with: other.resref)) }
                    }
                }
            }
        }
    }

    /// An empty slot: memorize one of the level's known spells into it.
    private var emptySlot: some View {
        Menu {
            ForEach(known) { spell in
                Button(spell.name) { report(document.memorize(spell.resref, member: member, level: level - 1, type: creType)) }
            }
            if known.isEmpty { Text("Add a spell to the spellbook first") }
        } label: {
            // The borderless menu style left-aligns its label, so the text is an overlay.
            Color.clear.frame(width: SlotTile.width, height: SlotTile.height)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: SlotTile.width, height: SlotTile.height)
        .overlay { Text("Empty slot").foregroundStyle(.tertiary).allowsHitTesting(false) }
        .background(RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 1, dash: [3])))
        .help("Memorize a known spell here")
    }
}
