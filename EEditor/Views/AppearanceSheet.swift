import EEditorCore
import SwiftUI

/// Colours, animation, portraits and biography of a character, previewed as the inventory
/// screen would draw them. Done applies them all; Cancel changes nothing.
struct AppearanceSheet: View {
    let document: SaveDocumentModel
    let settings: AppSettings
    let member: Int
    let name: String
    @State private var draft: SaveDocumentModel.Appearance
    @State private var tab = Tab.colors
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable {
        case colors = "Colours", animation = "Animation", portrait = "Portrait", biography = "Biography", voice = "Voice", world = "In World"

        var title: String {
            switch self {
            case .colors: String(localized: "Colours")
            case .animation: String(localized: "Animation")
            case .portrait: String(localized: "Portrait")
            case .biography: String(localized: "Biography")
            case .voice: String(localized: "Voice")
            case .world: String(localized: "In World")
            }
        }
    }

    init(document: SaveDocumentModel, settings: AppSettings, member: Int, name: String, tab: Tab = .colors) {
        _tab = State(initialValue: tab)
        self.document = document
        self.settings = settings
        self.member = member
        self.name = name
        _draft = State(initialValue: document.appearance(member) ?? .init(colors: Array(repeating: 0, count: 7), animationID: 0,
                                                                          smallPortrait: "", largePortrait: "", biography: 0,
                                                                          ownBiography: nil, voice: ""))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                // Scrolls if the window is ever shorter than its contents.
                ScrollView { preview }.frame(width: 210)
                VStack(alignment: .leading, spacing: 10) {
                    DottedTabBar(tabs: Tab.allCases, title: \.title, selection: $tab, isEdited: isEdited)
                        .frame(maxWidth: .infinity)
                    Group {
                        switch tab {
                        case .colors: ColorsTab(document: document, colors: $draft.colors)
                        case .animation: AnimationTab(document: document, animationID: $draft.animationID)
                        case .portrait: PortraitTab(document: document, settings: settings, small: $draft.smallPortrait,
                                                    large: $draft.largePortrait)
                        case .biography: BiographyTab(document: document, biography: $draft.biography, own: $draft.ownBiography)
                        case .voice: VoiceTab(document: document, voice: $draft.voice, saved: savedAppearance?.voice ?? "")
                        case .world: WorldSpriteView(document: document, member: member, appearance: draft, name: name)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(16)
            Divider()
            HStack {
                Button("Revert to Saved") { if let saved = savedAppearance { draft = saved } }
                    .disabled(savedAppearance == nil || savedAppearance == draft)
                Button("Export…") { if let image = document.paperDollPreview(member, draft) { PaperDollImage.export(image, name: name) } }
                    .disabled(document.paperDollPreview(member, draft) == nil)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    document.setAppearance(draft, member: member)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
            .fixedSize(horizontal: false, vertical: true)
        }
        // No taller than the main window can be (its minimum is 520), so the sheet always fits.
        .frame(width: 760, height: 470)
    }

    private var savedAppearance: SaveDocumentModel.Appearance? { document.savedAppearance(member) }

    /// A tab whose values (as being edited) differ from the save's.
    private func isEdited(_ tab: Tab) -> Bool {
        guard let saved = savedAppearance else { return false }
        switch tab {
        case .colors: return draft.colors != saved.colors
        case .animation: return draft.animationID != saved.animationID
        case .portrait: return draft.smallPortrait != saved.smallPortrait || draft.largePortrait != saved.largePortrait
        case .biography: return draft.biography != saved.biography || draft.ownBiography != saved.ownBiography
        case .voice: return draft.voice != saved.voice
        case .world: return false
        }
    }

    @ViewBuilder private var preview: some View {
        VStack(spacing: 8) {
            // A fixed height, the figure standing on its bottom edge, so browsing animations of
            // other heights doesn't move what's below.
            Group {
                if let image = document.paperDollPreview(member, draft), let cg = ImageCache.cgImage(image) {
                    Image(decorative: cg, scale: 1)
                        .interpolation(.none)
                        .frame(width: CGFloat(image.width), height: CGFloat(image.height))
                } else {
                    Text("This animation has no inventory image.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .frame(width: 200, height: 170, alignment: .bottom)
            .clipped()
            Text(document.animationChoices.first { $0.id == draft.animationID }?.name ?? String(localized: "Animation 0x\(String(format: "%04X", draft.animationID))"))
                .font(.caption).foregroundStyle(.secondary)
            PaperDollShowOptions(kinds: document.paperDollLayerKinds(member, draft),
                                 options: document.paperDollOptionsBinding(member))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Seven colour rows, each a swatch that opens the game's gradients.
private struct ColorsTab: View {
    let document: SaveDocumentModel
    @Binding var colors: [UInt8]
    @State private var choosing: CharacterColor?

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            ForEach(CharacterColor.allCases, id: \.self) { color in
                GridRow {
                    Text(color.name).foregroundStyle(.secondary)
                    Button { choosing = color } label: { GradientSwatch(document: document, color: Int(colors[color.rawValue])) }
                        .buttonStyle(.plain)
                        .popover(isPresented: Binding(get: { choosing == color }, set: { if !$0 { choosing = nil } })) {
                            GradientGrid(document: document, selected: Int(colors[color.rawValue])) {
                                colors[color.rawValue] = UInt8($0)
                                choosing = nil
                            }
                        }
                    Text("\(colors[color.rawValue])").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        Text("Items and spells that set colours (e.g. some helmets) override these in game.")
            .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
    }
}

private struct GradientSwatch: View {
    let document: SaveDocumentModel
    let color: Int
    var width: CGFloat = 120

    var body: some View {
        Group {
            if let cg = document.gradient(color) {
                Image(decorative: cg, scale: 1).resizable().interpolation(.none)
            } else {
                Color.gray
            }
        }
        .frame(width: width, height: 16)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.separator))
    }
}

private struct GradientGrid: View {
    let document: SaveDocumentModel
    let selected: Int
    let choose: (Int) -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(64), spacing: 6), count: 6), spacing: 6) {
                ForEach(0 ..< document.gradientCount, id: \.self) { index in
                    Button { choose(index) } label: {
                        VStack(spacing: 2) {
                            GradientSwatch(document: document, color: index, width: 64)
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor, lineWidth: index == selected ? 2 : 0))
                            Text("\(index)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
        }
        .frame(width: 450, height: 360)
    }
}

/// The game's animations, searchable; those with an inventory image first in usefulness.
private struct AnimationTab: View {
    let document: SaveDocumentModel
    @Binding var animationID: UInt32
    @State private var search = ""
    @State private var onlyWithImage = true

    private var choices: [SaveDocumentModel.AnimationChoice] {
        document.animationChoices.filter { choice in
            (!onlyWithImage || choice.hasPaperDoll)
                && (search.isEmpty || choice.name.localizedCaseInsensitiveContains(search)
                    || String(format: "%04X", choice.id).localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Search animations", text: $search).textFieldStyle(.roundedBorder)
                Toggle("With an inventory image", isOn: $onlyWithImage).toggleStyle(.checkbox).fixedSize()
            }
            List(choices, selection: Binding(get: { animationID }, set: { if let id = $0 { animationID = id } })) { choice in
                HStack {
                    Text(String(format: "%04X", choice.id)).monospacedDigit().foregroundStyle(.secondary)
                    Text(choice.name)
                    if !choice.hasPaperDoll { Text("no inventory image").font(.caption).foregroundStyle(.tertiary) }
                }
                .tag(choice.id)
            }
            Text("The animation is how the character looks in the world too. A male or female animation also sets the character's sex. Monsters' animations have no equipment layers, and some can't use every action.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The large and medium portrait names, picked from the game's portraits and your own.
private struct PortraitTab: View {
    let document: SaveDocumentModel
    let settings: AppSettings
    @Binding var small: String
    @Binding var large: String
    /// Listed once per showing (it reads the portraits folder).
    @State private var choices: [SaveDocumentModel.PortraitChoice] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                CharacterPortrait(ref: ResRef(large), fallback: nil, images: document.images)
                    .frame(width: 54, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Large") { resref($large) }
                    LabeledContent("Small") { resref($small) }
                }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                    ForEach(choices) { choice in
                        Button {
                            large = choice.large
                            small = choice.small
                        } label: {
                            VStack(spacing: 2) {
                                CharacterPortrait(ref: ResRef(choice.small), fallback: nil, images: document.images)
                                    .frame(width: 54, height: 84)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: large == choice.large ? 2 : 0))
                                Text(choice.large).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("Your own portraits go in the game's Documents folder, under portraits: one BMP for both sizes, or a pair ending in L (large) and M (medium).")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { choices = document.portraitChoices(settings: settings) }
    }

    private func resref(_ value: Binding<String>) -> some View {
        TextField("", text: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = String($0.uppercased().prefix(8)) }))
            .textFieldStyle(.roundedBorder)
            .frame(width: 100)
    }
}

/// The biography: a game string (found by searching the game's text) or your own text, kept in
/// the save's own strings.
private struct BiographyTab: View {
    let document: SaveDocumentModel
    @Binding var biography: StrRef
    @Binding var own: String?
    @State private var search = ""
    @State private var results: [(strref: StrRef, text: String)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Biography", selection: Binding(get: { own != nil }, set: { writing in
                own = writing ? (own ?? document.biographyText(biography) ?? "") : nil
            })) {
                Text("Game text").tag(false)
                Text("Your own").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(own == nil && !document.canEditSaveStrings)
            if own == nil, let file = document.unreadableSaveFile {
                Text("\(file) couldn't be read, so a biography of your own can't be kept in this save.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let text = own {
                TextEditor(text: Binding(get: { text }, set: { own = $0 }))
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                Text("Kept in the save's own strings, as the game keeps a biography written at character creation.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    Text(document.biographyText(biography) ?? (SaveDocumentModel.isOwnString(biography)
                        ? String(localized: "Neither the save's own strings nor the game's text have this biography (0x\(String(format: "%X", biography))).")
                        : String(localized: "No biography.")))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 130)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                TextField("Search the game's text for another biography", text: $search).textFieldStyle(.roundedBorder)
                List(results, id: \.strref) { result in
                    Button { biography = result.strref } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(result.strref)").monospacedDigit().foregroundStyle(.secondary)
                            Text(result.text).lineLimit(2)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .task(id: search) {
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            let found = await document.searchGameText(search)
            guard !Task.isCancelled else { return }
            results = found
        }
    }
}

/// The voice set, by the game's names; the character's sounds follow it.
private struct VoiceTab: View {
    let document: SaveDocumentModel
    @Binding var voice: String
    let saved: String

    var body: some View {
        let choices = document.voiceChoices
        if choices.isEmpty {
            ContentUnavailableView("No voice sets", systemImage: "speaker.slash",
                                   description: Text("This game's characters have fixed voices."))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                List(selection: Binding(get: { voice.isEmpty ? nil : voice }, set: { if let stem = $0 { voice = stem } })) {
                    ForEach(listed(choices)) { choice in
                        HStack {
                            Text(choice.name)
                            if choice.stem == saved { Text("saved").font(.caption).foregroundStyle(.tertiary) }
                            Spacer()
                            Text(choice.stem).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        .tag(choice.stem)
                    }
                }
                Text(saved.isEmpty
                     ? "No voice set chosen: the character speaks with its own sounds (as joinable NPCs do). Choosing one replaces them."
                     : "The voice set and the sounds it gives, as character creation sets them. Samples can't be played here (the files are Ogg Vorbis).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The choices, with the saved voice kept in the list even when its files are gone.
    private func listed(_ choices: [VoiceSet]) -> [VoiceSet] {
        guard !saved.isEmpty, !choices.contains(where: { $0.stem == saved }) else { return choices }
        return [VoiceSet(stem: saved, name: saved)] + choices
    }
}
