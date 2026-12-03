import EEditorCore
import SwiftUI

/// Overview of one party member, with the base values from the save editable.
/// Takes the model as a parameter (environment objects in leaf views).
struct CharacterSheetView: View {
    let member: PartyMemberSummary
    let biography: String?
    /// The save's own small portrait, used if the large one isn't in the game data.
    var savePortrait: URL?
    let images: ImageCache
    let document: SaveDocumentModel
    @State private var isRenaming = false
    /// The member the name being typed is for (one sheet is reused across members).
    @State private var renamingMember: Int?
    @State private var isEditingAppearance = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @State private var draftName = ""
    @State private var renameProblem: String?
    @FocusState private var isNameFocused: Bool

    private var index: Int { member.id }

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if let problem = member.creatureProblem {
                        Label("This character's data couldn't be read: \(problem)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else {
                        // Always three columns, 3:3:2 and equally tall: an adaptive grid would reflow
                        // mid-animation when the sidebar opens and the detail pane narrows.
                        ProportionalColumns(weights: [3, 3, 2], spacing: 16) {
                            StatBox("Abilities") {
                                strengthRow
                                numberRow(String(localized: "DEX"), \.dexterity, 1 ... 25, stat: .dexterity)
                                numberRow(String(localized: "CON"), \.constitution, 1 ... 25, stat: .constitution)
                                numberRow(String(localized: "INT"), \.intelligence, 1 ... 25, stat: .intelligence)
                                numberRow(String(localized: "WIS"), \.wisdom, 1 ... 25, stat: .wisdom)
                                numberRow(String(localized: "CHA"), \.charisma, 1 ... 25, stat: .charisma)
                            }
                            StatBox("Combat") {
                                numberRow(String(localized: "Hit points"), \.currentHitPoints, -32768 ... 32767, width: 58, stat: .currentHP)
                                numberRow(String(localized: "Base max HP"), \.maxHP, 1 ... 32767, width: 58, stat: .maxHP)
                                numberRow(String(localized: "Armor class"), \.naturalAC, -20 ... 20, width: 58, stat: .armorClass)
                                numberRow(String(localized: "THAC0"), \.thac0, 0 ... 25, width: 58, stat: .thac0)
                                alignedTextRow("Attacks", "\(member.attacks)", width: 58)
                            }
                            StatBox("Saving throws") {
                                saveRow(0)
                                saveRow(1)
                                saveRow(2)
                                saveRow(3)
                                saveRow(4)
                            }
                        }
                        Text("Values as saved. Where the game changes one (Strength, Dexterity, Constitution, proficiency, items, spells), the in-game value is shown beside it; ⓘ says what makes it up.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        StatBox("Progress") {
                            textRow("Levels", member.levelBreakdown)
                            numberRow(String(localized: "Experience"), \.xp, 0 ... experienceLimit, grouped: true, width: 110)
                            ForEach(experienceNotes, id: \.text) { note in
                                GridRow {
                                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                    Text(note.text).font(.caption)
                                        .foregroundStyle(note.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                                        .fixedSize(horizontal: false, vertical: true)
                                        .gridCellColumns(2)
                                }
                            }
                        }
                        if let biography {
                            GroupBox("Biography") {
                                Text(biography)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                                    .endsEditingOnBackgroundClick()
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Boxes at their own height; the background below them reaches the bottom of the
                // viewport, so clicks there end editing too (the scroll view's doesn't get them).
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: viewport.size.height, alignment: .top)
                .endsEditingOnBackgroundClick()
            }
            .endsEditingOnBackgroundClick()
        }
        .onChange(of: member.id) { isRenaming = false }
    }

    /// Portrait, name and pickers, and the paper doll on the right. The detail pane's minimum
    /// width (`ContentView`) leaves room for all three; a long name truncates.
    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            portrait
            nameColumn
            Spacer(minLength: 8)
            dollColumn(alignment: .trailing)
        }
        .sheet(isPresented: $isEditingAppearance) {
            AppearanceSheet(document: document, settings: settings, member: index, name: member.name)
        }
    }

    private var portrait: some View {
        CharacterPortrait(ref: member.largePortrait, fallback: savePortrait, images: images)
            .frame(width: 110, height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private var nameColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            nameRow
            Text("\(member.raceName) \(member.className), level \(member.levels)")
                .font(.title3)
            if member.creatureProblem == nil, document.header(index) != nil {
                HStack(spacing: 8) {
                    picker(String(localized: "Alignment"), \.alignment, options: document.alignmentOptions)
                    genderPicker
                }
                .padding(.top, 4)
            } else {
                Text("\(member.alignmentName) · \(member.genderName)")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func dollColumn(alignment: HorizontalAlignment) -> some View {
        if member.creatureProblem == nil, document.header(index) != nil {
            VStack(alignment: alignment, spacing: 6) {
                // A fixed area, the figure standing on its bottom edge: another animation (or
                // discarding a change of animation) doesn't move the rest of the page.
                Group {
                    if let doll = document.paperDoll(index) {
                        PaperDollImage(image: doll, name: member.name)
                    }
                }
                .frame(width: 200, height: 170, alignment: Alignment(horizontal: alignment, vertical: .bottom))
                HStack(spacing: 6) {
                    Button { isEditingAppearance = true } label: {
                        HStack(spacing: 4) {
                            Text("Appearance…")
                            EditedDot(document.isAppearanceEdited(index))
                        }
                    }
                    Button("Open in Window", systemImage: "macwindow") { openWindow(id: "paperdoll") }
                        .labelStyle(.iconOnly)
                        .help("Show the paper doll in its own window")
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: Name

    /// The name with a pencil; while renaming, a field with ✓ and ✕. Return accepts, Escape
    /// rejects, clicking elsewhere accepts.
    @ViewBuilder private var nameRow: some View {
        if isRenaming {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    TextField("Name", text: $draftName)
                        .font(.title.bold())
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 340)
                        .focused($isNameFocused)
                        .onSubmit(acceptName)
                        .onExitCommand(perform: cancelRename)
                        .onChange(of: draftName) { _, new in draftName = Self.fitting(new) }
                        .onChange(of: isNameFocused) { _, focused in if !focused, isRenaming { acceptName() } }
                    Button("Accept", systemImage: "checkmark", action: acceptName)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Rename (Return)")
                    Button("Cancel", systemImage: "xmark", action: cancelRename)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Keep the old name (Escape)")
                }
                if let renameProblem {
                    Text(renameProblem).font(.caption).foregroundStyle(.red)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                Text(member.name).font(.largeTitle.bold()).lineLimit(1).truncationMode(.tail)
                Button("Rename", systemImage: "pencil") {
                    draftName = member.name
                    renameProblem = nil
                    renamingMember = index
                    isRenaming = true
                    isNameFocused = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .font(.title2)
                .disabled(!document.canRename(index))
                .help(document.renamesThroughText(index)
                      ? "Rename: the game's text for this name is replaced in this save only (every use of the name, e.g. on the portrait and in the record). Dialogue that spells the name out keeps the old one."
                      : document.canRename(index) ? "Rename" : "This character has no name to rename.")
                EditedDot(document.isNameEdited(index))
            }
        }
    }

    private func acceptName() {
        guard isRenaming else { return }
        // Another member is shown by now: the name typed was for someone else.
        guard renamingMember == index else { isRenaming = false; return }
        let name = draftName.trimmingCharacters(in: .whitespaces)
        if name != member.name, let problem = document.rename(index, to: name) {
            renameProblem = problem
            isNameFocused = true
            return
        }
        isRenaming = false
    }

    private func cancelRename() {
        isRenaming = false
    }

    /// The longest prefix that fits the save's 32-byte name field.
    private static func fitting(_ name: String) -> String {
        var result = ""
        for character in name {
            guard (result + String(character)).utf8.count <= GAMNPC.maxNameBytes else { break }
            result.append(character)
        }
        return result
    }

    // MARK: Rows

    /// STR with exceptional strength (18/xx) beside it, enabled at 18.
    private var strengthRow: some View {
        GridRow {
            Text("STR").foregroundStyle(.secondary)
            HStack(spacing: 4) {
                NumberField(title: String(localized: "Strength"), value: binding(\.strength), range: 1 ... 25, width: 34)
                Text("/").foregroundStyle(.secondary)
                NumberField(title: String(localized: "Exceptional strength"), value: binding(\.strengthBonus), range: 0 ... 100, width: 40)
                    .disabled(document.value(index, \.strength) != 18)
                    .help("Exceptional strength, at 18 (100 is 18/00)")
            }
            EditedDot(document.isEdited(index, \.strength) || document.isEdited(index, \.strengthBonus))
            inGame(String(localized: "Strength"), .strength)
        }
    }

    private func numberRow<T: FixedWidthInteger>(_ label: String, _ field: WritableKeyPath<CREHeader, T>,
                                                  _ range: ClosedRange<Int>, grouped: Bool = false,
                                                  width: CGFloat = 34, stat: CharacterStat? = nil) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            NumberField(title: label, value: binding(field), range: range, grouped: grouped, width: width)
            EditedDot(document.isEdited(index, field))
            if let stat { inGame(label, stat) }
        }
    }

    /// "x in game ⓘ" when something changes the saved value.
    @ViewBuilder private func inGame(_ label: String, _ stat: CharacterStat) -> some View {
        let stats = document.overviewStats(index)
        if stat == .thac0, let main = stats[.thac0], let offHand = stats[.thac0OffHand] {
            // Two weapons: one value per hand.
            VStack(alignment: .leading, spacing: 2) {
                InGameValue(label: label, value: main.shown, lines: main.lines, footnote: main.footnote, qualifier: String(localized: "main hand"))
                InGameValue(label: label, value: offHand.shown, lines: offHand.lines, footnote: offHand.footnote, qualifier: String(localized: "off-hand"))
            }
        } else if let breakdown = stats[stat], breakdown.hasChanges {
            InGameValue(label: label, value: breakdown.shown, lines: breakdown.lines, footnote: breakdown.footnote)
        } else {
            Color.clear.frame(width: 1, height: 1)
        }
    }

    private static let saveStats: [CharacterStat] = [.saveDeath, .saveWands, .savePolymorph, .saveBreath, .saveSpell]

    private func saveRow(_ i: Int) -> some View {
        let field: WritableKeyPath<CREHeader, UInt8> = \CREHeader.savingThrows[i]
        return numberRow(PartyMemberSummary.savingThrowLabels[i], field, 0 ... 20, stat: Self.saveStats[i])
    }

    /// A read-only number lined up with the fields above it: right-aligned in a field-wide slot,
    /// with a stepper-sized gap after it.
    private func alignedTextRow(_ label: LocalizedStringKey, _ value: String, width: CGFloat) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Text(value)
                    .monospacedDigit()
                    .padding(.trailing, 5) // the text field's inner margin
                    .frame(width: width, alignment: .trailing)
                Stepper("", value: .constant(0)).labelsHidden().hidden()
            }
            Color.clear.frame(width: 6, height: 6)
        }
    }

    /// Up to the game's XP cap; a save already above it keeps its value until it's edited, but
    /// never more than 2,147,483,647: the game reads the field as signed, so 4,294,967,295 shows
    /// as −1 (checked in game).
    private var experienceLimit: Int {
        let xp = Int(document.header(index)?.xp ?? 0)
        return min(document.experienceCap(index).map { max($0, xp) } ?? Int(Int32.max), Int(Int32.max))
    }

    /// Under the Experience field: how the XP counts for multi- and dual-classes, and a warning
    /// when it's above the game's cap.
    private var experienceNotes: [(text: String, isWarning: Bool)] {
        var notes: [(text: String, isWarning: Bool)] = []
        switch document.experienceShare(index) {
        case .single: break
        case let .multiclass(classes, each):
            notes.append((String(localized: "\(NumberField.grouped(each)) per class (\(classes.joined(separator: ", ")))"), false))
        case let .dualClass(newClass, oldClass, oldLevel):
            notes.append((String(localized: "All for \(newClass); \(oldClass) stays at level \(String(oldLevel))"), false))
        }
        let xp = document.header(index)?.xp ?? 0
        if xp > UInt32(Int32.max) {
            notes.append((String(localized: "The game reads this as \(String(Int32(bitPattern: xp))); at most \(NumberField.grouped(Int(Int32.max)))"), true))
        } else if let cap = document.experienceCap(index), Int(xp) > cap {
            notes.append((String(localized: "Above the game's cap of \(NumberField.grouped(cap))"), true))
        }
        return notes
    }

    private func textRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
            Color.clear.frame(width: 6, height: 6)
        }
    }

    private func picker(_ label: String, _ field: WritableKeyPath<CREHeader, UInt8>,
                        options: [(value: Int, name: String)]) -> some View {
        let current = document.value(index, field)
        return HStack(spacing: 4) {
            Picker(label, selection: binding(field)) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
                if !options.contains(where: { $0.value == current }) {
                    Text("\(label) \(current)").tag(current)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .help(label)
            EditedDot(document.isEdited(index, field))
        }
    }

    /// Gender, which also switches the body where the game has a matching one.
    private var genderPicker: some View {
        let current = document.value(index, \.editableGender)
        let options = document.genderOptions
        return HStack(spacing: 4) {
            Picker("Gender", selection: Binding(get: { current }, set: { document.setGender(index, $0) })) {
                ForEach(options, id: \.value) { Text($0.name).tag($0.value) }
                if !options.contains(where: { $0.value == current }) {
                    Text("Gender \(current)").tag(current)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .help(document.genderChangesBody(index)
                  ? "Gender (also changes the body; portrait and voice are chosen separately)"
                  : "Gender (this character's look doesn't change with it)")
            EditedDot(document.isGenderEdited(index))
        }
    }

    private func binding<T: FixedWidthInteger>(_ field: WritableKeyPath<CREHeader, T>) -> Binding<Int> {
        Binding(get: { document.value(index, field) }, set: { document.setValue(index, field, $0) })
    }
}

/// A titled box of label / value / edited-dot rows.
struct StatBox<Rows: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let rows: Rows

    init(_ title: LocalizedStringKey, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rows = rows()
    }

    var body: some View {
        GroupBox(title) {
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
                rows
            }
            .lineLimit(1)
            .controlSize(.small)
            .padding(6)
            // Fills the height ProportionalColumns gives it, so the three boxes line up.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .endsEditingOnClick()
        }
    }
}

/// Columns sharing the width by weight (3:3:2 for the stat boxes) and all as tall as the tallest.
/// A column never gets less than its content needs; the shortfall comes from the others. When
/// the columns don't fit side by side, the later ones move to further rows, each row sharing the
/// full width by its columns' weights.
struct ProportionalColumns: Layout {
    let weights: [CGFloat]
    let spacing: CGFloat

    /// The columns' ideal widths, measured once per layout pass.
    func makeCache(subviews: Subviews) -> [CGFloat] { subviews.map { $0.sizeThatFits(.unspecified).width } }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat]) -> CGSize {
        let ideal = cache
        let width = proposal.width ?? (ideal.reduce(0, +) + spacing * CGFloat(max(subviews.count - 1, 0)))
        let heights = rows(width, ideal: ideal).map { row in
            row.map { subviews[$0.index].sizeThatFits(ProposedViewSize(width: $0.width, height: nil)).height }.max() ?? 0
        }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout [CGFloat]) {
        var y = bounds.minY
        for row in rows(bounds.width, ideal: cache) {
            let height = row.map { subviews[$0.index].sizeThatFits(ProposedViewSize(width: $0.width, height: nil)).height }.max() ?? 0
            var x = bounds.minX
            for column in row {
                subviews[column.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: column.width, height: height))
                x += column.width + spacing
            }
            y += height + spacing
        }
    }

    /// The columns in rows: as many in each as fit at their content widths, in order.
    private func rows(_ total: CGFloat, ideal: [CGFloat]) -> [[(index: Int, width: CGFloat)]] {
        var groups: [[Int]] = []
        var used: CGFloat = 0
        for index in ideal.indices {
            if let last = groups.indices.last, used + spacing + ideal[index] <= total {
                groups[last].append(index)
                used += spacing + ideal[index]
            } else {
                groups.append([index])
                used = ideal[index]
            }
        }
        return groups.map { group in
            let widths = columnWidths(total, ideal: group.map { ideal[$0] },
                                      weights: group.map { $0 < weights.count ? weights[$0] : 1 })
            return Array(zip(group, widths))
        }
    }

    private func columnWidths(_ total: CGFloat, ideal: [CGFloat], weights: [CGFloat]) -> [CGFloat] {
        let count = ideal.count
        let available = max(0, total - spacing * CGFloat(max(count - 1, 0)))
        var widths = [CGFloat](repeating: 0, count: count)
        var fixed = Set<Int>()
        // Give each column its share; any column below its content width is fixed at that width
        // and the rest is shared again among the others.
        while true {
            let free = (0 ..< count).filter { !fixed.contains($0) }
            let remaining = available - fixed.reduce(0) { $0 + ideal[$1] }
            let weightSum = free.reduce(0) { $0 + weights[$1] }
            for i in free { widths[i] = weightSum > 0 ? remaining * weights[i] / weightSum : 0 }
            let tooNarrow = free.filter { widths[$0] < ideal[$0] }
            if tooNarrow.isEmpty || free.count == tooNarrow.count {
                for i in tooNarrow { widths[i] = ideal[i] }
                break
            }
            for i in tooNarrow { fixed.insert(i); widths[i] = ideal[i] }
        }
        return widths
    }
}

/// The large portrait from game data or the portraits folder, else the save's small one.
struct CharacterPortrait: View {
    let ref: ResRef?
    let fallback: URL?
    let images: ImageCache
    @State private var image: CGImage?
    @State private var loaded = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else if loaded {
                SavePortrait(url: fallback, images: images)
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .task(id: ref) {
            image = if let ref { await images.portrait(ref) } else { nil }
            loaded = true
        }
    }
}
