import EEditorCore
import SwiftUI

/// Edits one effect's fields on a copy; Done applies it, Cancel leaves the effect as it was.
/// Fields EEditor doesn't show keep their bytes. What the parameters mean depends on the opcode,
/// so the opcode links to its IESDP page.
struct EffectEditor: View {
    let request: EffectEditRequest
    let game: GameID?
    let done: (Effect) -> Void
    @State private var effect: Effect
    @State private var isChoosingOpcode = false
    @Environment(\.dismiss) private var dismiss

    init(request: EffectEditRequest, game: GameID?, done: @escaping (Effect) -> Void) {
        self.request = request
        self.game = game
        self.done = done
        _effect = State(initialValue: request.effect)
    }

    /// IESDP EFF target types.
    private static let targets = [
        String(localized: "None"), String(localized: "Self"), String(localized: "Preset target"), String(localized: "Party"),
        String(localized: "Everyone"), String(localized: "Everyone except party"), String(localized: "Caster group"),
        String(localized: "Target group"), String(localized: "Everyone except self"), String(localized: "Original caster"),
    ]

    private var isV2: Bool { effect.version == .v2 }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Opcode") {
                        HStack(spacing: 6) {
                            NumberField(title: String(localized: "Opcode"), value: unsigned(\.opcode, max: 0xFFFF), range: 0 ... 0xFFFF, width: 60)
                            Button(GameText.opcodeName(effect.opcode, game: game)) { isChoosingOpcode = true }
                                .popover(isPresented: $isChoosingOpcode, arrowEdge: .bottom) {
                                    OpcodeList(game: game) { effect.opcode = $0; isChoosingOpcode = false }
                                }
                            if let url = GameText.opcodeURL(effect.opcode, game: game) {
                                Link(destination: url) { Image(systemName: "questionmark.circle") }
                                    .help("What this opcode's parameters mean (IESDP)")
                            }
                        }
                    }
                    Picker("Target", selection: unsigned(\.target, max: 0xFF)) {
                        ForEach(Self.targets.indices, id: \.self) { Text(Self.targets[$0]).tag($0) }
                        if Int(effect.target) >= Self.targets.count { Text("Target \(effect.target)").tag(Int(effect.target)) }
                    }
                    Picker("Timing", selection: unsigned(\.timing, max: 0xFFFF)) {
                        ForEach(CharacterDetails.timingValues, id: \.self) { Text(CharacterDetails.timingName($0)).tag(Int($0)) }
                        if !CharacterDetails.timingValues.contains(effect.timing) {
                            Text(CharacterDetails.timingName(effect.timing)).tag(Int(effect.timing))
                        }
                    }
                    numberRow("Duration", unsigned(\.duration), 0 ... Int(UInt32.max), note: "seconds (ticks for timing 10)")
                    numberRow("Power", unsigned(\.power, max: 0xFF), 0 ... 10)
                    LabeledContent("Probability") {
                        HStack(spacing: 4) {
                            NumberField(title: String(localized: "Probability from"), value: unsigned(\.probability2, max: 100), range: 0 ... 100, width: 44)
                            Text("–")
                            NumberField(title: String(localized: "Probability to"), value: unsigned(\.probability1, max: 100), range: 0 ... 100, width: 44)
                            Text("%").foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Parameters") {
                    numberRow("Parameter 1", signed(\.parameter1), Int(Int32.min) ... Int(Int32.max))
                    numberRow("Parameter 2", signed(\.parameter2), Int(Int32.min) ... Int(Int32.max))
                    if isV2 {
                        numberRow("Parameter 3", signed(\.parameter3), Int(Int32.min) ... Int(Int32.max))
                        numberRow("Parameter 4", signed(\.parameter4), Int(Int32.min) ... Int(Int32.max))
                    }
                    resourceRow("Resource", Binding(get: { effect.resource }, set: { effect.resource = $0 }))
                    if isV2 {
                        resourceRow("Resource 2", Binding(get: { effect.resource2 ?? ResRef("") }, set: { effect.resource2 = $0 }))
                        resourceRow("Resource 3", Binding(get: { effect.resource3 ?? ResRef("") }, set: { effect.resource3 = $0 }))
                        LabeledContent("Variable name") {
                            TextField("Variable name", text: Binding(get: { effect.variableName ?? "" },
                                                                     set: { effect.variableName = String($0.prefix(32)) }),
                                      prompt: Text("none"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 260)
                        }
                    }
                }
                Section("Saving throw and dice") {
                    numberRow("Saving throw type", unsigned(\.savingThrowType), 0 ... Int(UInt32.max), note: "bits: 1 spell, 2 breath, 4 death, 8 wands, 16 polymorph")
                    numberRow("Save bonus", Binding(get: { Int(effect.saveBonus) }, set: { effect.saveBonus = Int32(clamping: $0) }),
                              -20 ... 20)
                    numberRow("Dice thrown", unsigned(\.diceThrown), 0 ... 255)
                    numberRow("Dice sides", unsigned(\.diceSides), 0 ... 255)
                    numberRow("Dispel/resistance", unsigned(\.dispelResistance, max: 0xFF), 0 ... 255,
                              note: "1 dispellable, 2 bypasses magic resistance")
                    numberRow("Special", unsigned(\.special), 0 ... Int(UInt32.max))
                    if isV2 {
                        numberRow("Caster level", unsigned(\.casterLevel), 0 ... 255)
                    }
                }
                if isV2, let parent = effect.parentResource, !parent.isEmpty {
                    Section {
                        LabeledContent("From", value: parent.name)
                    } footer: {
                        Text("The spell or item that applied it.").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(request.index == nil ? "Add" : "Done") {
                    done(effect)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 520, height: 620)
    }

    private func numberRow(_ label: LocalizedStringResource, _ value: Binding<Int>, _ range: ClosedRange<Int>,
                           note: LocalizedStringResource? = nil) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                NumberField(title: String(localized: label), value: value, range: range, width: 110)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
        } label: {
            Text(label)
        }
    }

    private func resourceRow(_ label: LocalizedStringResource, _ value: Binding<ResRef>) -> some View {
        LabeledContent {
            TextField(String(localized: label), text: Binding(get: { value.wrappedValue.name },
                                           set: { value.wrappedValue = ResRef(String($0.uppercased().prefix(8))) }),
                      prompt: Text("none"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 110)
        } label: {
            Text(label)
        }
    }

    private func unsigned(_ field: WritableKeyPath<Effect, UInt32>, max: UInt32 = .max) -> Binding<Int> {
        Binding(get: { Int(effect[keyPath: field]) }, set: { effect[keyPath: field] = UInt32(min(Swift.max($0, 0), Int(max))) })
    }

    private func unsigned(_ field: WritableKeyPath<Effect, UInt32?>) -> Binding<Int> {
        Binding(get: { Int(effect[keyPath: field] ?? 0) }, set: { effect[keyPath: field] = UInt32(clamping: $0) })
    }

    private func signed(_ field: WritableKeyPath<Effect, UInt32>) -> Binding<Int> {
        Binding(get: { Int(Int32(bitPattern: effect[keyPath: field])) },
                set: { effect[keyPath: field] = UInt32(bitPattern: Int32(clamping: $0)) })
    }

    private func signed(_ field: WritableKeyPath<Effect, UInt32?>) -> Binding<Int> {
        Binding(get: { Int(Int32(bitPattern: effect[keyPath: field] ?? 0)) },
                set: { effect[keyPath: field] = UInt32(bitPattern: Int32(clamping: $0)) })
    }
}

/// The game's opcodes by number and name, searchable.
private struct OpcodeList: View {
    let game: GameID?
    let choose: (UInt32) -> Void
    @State private var search = ""

    private var opcodes: [(opcode: UInt32, name: String)] {
        let all = GameText.opcodes(game: game)
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(query) || "\($0.opcode)" == query }
    }

    var body: some View {
        VStack(spacing: 8) {
            TextField("Search by name or number", text: $search)
                .textFieldStyle(.roundedBorder)
            List(opcodes, id: \.opcode) { entry in
                Button { choose(entry.opcode) } label: {
                    HStack {
                        Text("\(entry.opcode)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        Text(entry.name)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
        }
        .padding(10)
        .frame(width: 380, height: 420)
    }
}
