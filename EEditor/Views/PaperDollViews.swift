import AppKit
import EEditorCore
import SwiftUI

/// The character as the inventory screen draws it, `scale` points per image pixel (one is crisp
/// on Retina; larger scales stay blocky, never blurred).
struct PaperDollImage: View {
    let image: RGBAImage
    let name: String
    var scale: CGFloat = 1

    var body: some View {
        if let cg = ImageCache.cgImage(image) {
            Image(decorative: cg, scale: 1)
                .resizable()
                .interpolation(.none)
                .frame(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                .accessibilityLabel("\(name) as the inventory screen shows them")
        }
    }

    /// Saves the image as drawn (native size, transparent background) as a PNG.
    static func export(_ image: RGBAImage, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(name.isEmpty ? String(localized: "Character") : name).png"
        guard panel.runModal() == .OK, let url = panel.url, let png = try? PNG.encode(image) else { return }
        try? Data(png).write(to: url)
    }
}

/// What the paper doll shows: every layer, greyed out where the character has none, and the
/// selection ring.
struct PaperDollShowOptions: View {
    let kinds: Set<PaperDollLayer.Kind>
    @Binding var options: PaperDollOptions

    private static let order: [(PaperDollLayer.Kind, String)] = [
        (.armor, String(localized: "Armour")), (.weapon, String(localized: "Weapon")), (.offHand, String(localized: "Off-hand weapon")),
        (.shield, String(localized: "Shield")), (.helmet, String(localized: "Helmet")),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Self.order, id: \.0) { kind, title in
                Toggle(title, isOn: Binding(get: { options.shown.contains(kind) },
                                            set: { if $0 { options.shown.insert(kind) } else { options.shown.remove(kind) } }))
                    .disabled(!kinds.contains(kind))
            }
            HStack(spacing: 6) {
                Toggle("Ring", isOn: Binding(get: { options.ring != nil }, set: { options.ring = $0 ? .selected : nil }))
                if options.ring != nil {
                    Picker("Ring", selection: Binding(get: { options.ring ?? .selected }, set: { options.ring = $0 })) {
                        ForEach(PaperDollOptions.Ring.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Text("The game draws no cloaks, boots, gloves, belts, rings or amulets on the paper doll.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
    }
}

/// A window with the selected character's paper doll, following the selection and every edit.
struct PaperDollWindow: View {
    @Environment(SaveDocumentModel.self) private var document
    @AppStorage("PaperDollWindowScale") private var scale = 2
    @AppStorage("PaperDollWindowInWorld") private var inWorld = false

    var body: some View {
        @Bindable var document = document
        VStack(spacing: 10) {
            Picker("View", selection: $inWorld) {
                Text("Inventory").tag(false)
                Text("In World").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(.top, 10)
            if inWorld, let member = document.selectedMember {
                WorldSpriteView(document: document, member: member, name: document.party.first { $0.id == member }?.name ?? "")
                    .padding(.horizontal, 12)
                Divider()
                PaperDollShowOptions(kinds: document.paperDollLayerKinds(member), options: document.paperDollOptionsBinding(member))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], 12)
            } else if !inWorld, let member = document.selectedMember, let image = document.paperDoll(member) {
                let name = document.party.first { $0.id == member }?.name ?? ""
                ScrollView([.horizontal, .vertical]) {
                    PaperDollImage(image: image, name: name, scale: CGFloat(scale))
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                HStack(alignment: .top) {
                    PaperDollShowOptions(kinds: document.paperDollLayerKinds(member), options: document.paperDollOptionsBinding(member))
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Picker("Size", selection: $scale) { ForEach(1 ... 4, id: \.self) { Text("\($0)×").tag($0) } }
                            .pickerStyle(.segmented)
                            .fixedSize()
                        Button("Export…") { PaperDollImage.export(image, name: name) }
                            .controlSize(.small)
                    }
                }
                .padding([.horizontal, .bottom], 12)
            } else {
                ContentUnavailableView("No paper doll", systemImage: "figure.stand",
                                       description: Text("Select a party member whose animation has an inventory image."))
            }
        }
        // ⌘Z here undoes the document's edits: this window's own undo manager holds nothing, so
        // the Edit menu's Undo is off and lets the shortcut through (a field here with typing
        // to undo keeps the menu's).
        .background {
            Button("Undo") { document.undoManager?.undo() }.keyboardShortcut("z")
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            Button("Redo") { document.undoManager?.redo() }.keyboardShortcut("z", modifiers: [.command, .shift])
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .frame(minWidth: inWorld ? 520 : 300, minHeight: inWorld ? 520 : 360)
        .onAppear { document.isPaperDollWindowOpen = true }
        .onDisappear { document.isPaperDollWindowOpen = false }
    }
}

extension SaveDocumentModel {
    /// A character's show options as a binding, for the tick boxes.
    func paperDollOptionsBinding(_ member: Int) -> Binding<PaperDollOptions> {
        Binding(get: { self.paperDollOptions(member) }, set: { self.setPaperDollOptions($0, member: member) })
    }
}
