import AppKit
import EEditorCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The character as the game map draws it: an action in one of eight directions, played at the
/// engine's 15 frames a second or stepped through, exported as a PNG (paused) or a GIF (playing).
/// Takes the model as a parameter (it's used inside sheets and windows alike).
struct WorldSpriteView: View {
    let document: SaveDocumentModel
    let member: Int
    /// The appearance being edited, or nil for the character as it is.
    var appearance: SaveDocumentModel.Appearance?
    let name: String
    @AppStorage("WorldAction") private var actionName = WorldAction.stand.rawValue
    @AppStorage("WorldDirection") private var directionValue = WorldDirection.south.rawValue
    @AppStorage("WorldLoop") private var loops = true
    @AppStorage("WorldScale") private var scale = 2
    @AppStorage("WorldGIFSolid") private var isSolid = false
    @AppStorage("WorldGIFBackground") private var backgroundHex = "3C4A50"
    @AppStorage("WorldPlayOrder") private var order = PlayOrder.forwards
    @State private var isPlaying = false
    @State private var frame = 0
    /// +1 playing towards the last frame, −1 towards the first.
    @State private var step = 1
    /// The frames shown: the previous action's stay until the next one's are drawn.
    @State private var shown: SaveDocumentModel.WorldFrames?
    @State private var isUnavailable = false

    private var direction: WorldDirection { WorldDirection(rawValue: directionValue) ?? .south }

    private func action(in actions: [WorldAction]) -> WorldAction {
        let chosen = WorldAction(rawValue: actionName) ?? .stand
        return actions.contains(chosen) ? chosen : actions.first ?? .stand
    }

    var body: some View {
        let actions = document.worldActions(member, appearance)
        let action = action(in: actions)
        Group {
            if actions.isEmpty || isUnavailable {
                ContentUnavailableView("Not available", systemImage: "figure.walk",
                                       description: Text("Only the class and race animations can be shown in the world for now."))
            } else if let shown {
                VStack(spacing: 10) {
                    stage(shown, action: action)
                    controls(shown, actions: actions, action: action)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: LoadKey(member: member, appearance: appearance, action: action, direction: direction,
                          options: document.paperDollOptions(member), generation: document.revision(of: member))) {
            guard !actions.isEmpty else { return }
            let frames = await document.worldFrames(member, appearance, action: action, direction: direction)
            guard !Task.isCancelled else { return }
            isUnavailable = frames == nil
            if let frames { shown = frames }
        }
        .onAppear { rewind() }
        .task(id: PlayKey(playing: isPlaying, loops: loops, order: order)) { await play() }
    }

    private struct LoadKey: Equatable {
        let member: Int, appearance: SaveDocumentModel.Appearance?, action: WorldAction, direction: WorldDirection
        let options: PaperDollOptions, generation: Int
    }

    private struct PlayKey: Equatable { let playing: Bool, loops: Bool, order: PlayOrder }

    enum PlayOrder: String, CaseIterable {
        case forwards = "Forwards", backwards = "Backwards", backAndForth = "Back and forth"

        var title: String {
            switch self {
            case .forwards: String(localized: "Forwards")
            case .backwards: String(localized: "Backwards")
            case .backAndForth: String(localized: "Back and forth")
            }
        }
    }

    private var frameCount: Int { shown?.images.count ?? 1 }
    private var shownFrame: Int { min(frame, frameCount - 1) }

    /// The frame drawn with the feet at a fixed point, so changing action or direction never moves them.
    private func stage(_ frames: SaveDocumentModel.WorldFrames, action: WorldAction) -> some View {
        let index = shownFrame
        let image = frames.images[index], animation = frames.animation
        let s = CGFloat(scale)
        return Canvas { context, size in
            let feet = CGPoint(x: size.width / 2, y: size.height - 30 * s)
            let rect = CGRect(x: feet.x - CGFloat(animation.originX) * s, y: feet.y - CGFloat(animation.originY) * s,
                              width: CGFloat(image.width) * s, height: CGFloat(image.height) * s)
            context.draw(Image(decorative: image, scale: 1).interpolation(.none), in: rect)
        }
        .frame(minWidth: 200, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
        .clipped()
        .background(isSolid ? AnyShapeStyle(Color(rgb: background)) : AnyShapeStyle(.quaternary.opacity(0.4)),
                    in: RoundedRectangle(cornerRadius: 6))
        .accessibilityLabel("\(name), \(action.title), facing \(direction.title)")
    }

    private func controls(_ frames: SaveDocumentModel.WorldFrames, actions: [WorldAction], action: WorldAction) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Action", selection: Binding(get: { action }, set: { actionName = $0.rawValue; rewind() })) {
                    ForEach(actions, id: \.self) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Picker("Facing", selection: Binding(get: { direction }, set: { directionValue = $0.rawValue })) {
                    ForEach(WorldDirection.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            HStack(spacing: 10) {
                Button { togglePlaying() } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill").frame(width: 16)
                }
                .help(isPlaying ? "Pause" : "Play")
                Stepper {
                    Text("Frame \(shownFrame + 1) of \(frameCount)").monospacedDigit().fixedSize()
                } onIncrement: {
                    isPlaying = false
                    frame = (shownFrame + 1) % frameCount
                } onDecrement: {
                    isPlaying = false
                    frame = (shownFrame + frameCount - 1) % frameCount
                }
                Toggle("Loop", isOn: $loops).toggleStyle(.checkbox)
                Picker("Order", selection: Binding(get: { order }, set: { order = $0; rewind() })) {
                    ForEach(PlayOrder.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Forwards (first to last), backwards (last to first), or to the last frame and back")
                Spacer()
                Button(isPlaying ? "Export GIF…" : "Export PNG…") { export(frames.animation, action: action) }
                    .help(isPlaying ? "Save the whole action as an animated GIF" : "Save this frame as a PNG")
            }
            HStack(spacing: 8) {
                Toggle("Solid GIF background", isOn: $isSolid).toggleStyle(.checkbox).fixedSize()
                HexColorField(hex: $backgroundHex).disabled(!isSolid)
                Text(isSolid ? "Shown behind the character too." : "A GIF can't hold the half-transparent shadow: it comes out black.")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                Spacer(minLength: 0)
                Picker("Size", selection: $scale) { ForEach(1 ... 4, id: \.self) { Text("\($0)×").tag($0) } }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
            }
        }
        .controlSize(.small)
    }

    /// The solid GIF background, as RGB.
    private var background: [UInt8] { HexColorField.rgb(backgroundHex) ?? [0x3C, 0x4A, 0x50] }

    /// To where the order starts: the first frame, or the last when playing backwards.
    private func rewind() {
        step = order == .backwards ? -1 : 1
        frame = order == .backwards ? Int.max : 0 // shown as the last frame
    }

    private func togglePlaying() {
        if !isPlaying {
            let last = frameCount - 1
            switch order {
            case .forwards:
                step = 1
                if !loops, shownFrame >= last { rewind() } // a one-off run ended: start over
            case .backwards:
                step = -1
                if shownFrame == 0 { rewind() } // from the last frame
            case .backAndForth:
                if step < 0, shownFrame == 0 { rewind() }
            }
        }
        isPlaying.toggle()
    }

    private func play() async {
        if order != .backAndForth { step = order == .backwards ? -1 : 1 }
        while isPlaying, !Task.isCancelled {
            guard (try? await Task.sleep(for: .seconds(1.0 / Double(WorldAnimation.framesPerSecond)))) != nil else { return }
            let next = shownFrame + step, last = frameCount - 1
            if (0 ... last).contains(next) {
                frame = next
            } else if order == .backAndForth, step > 0, last > 0 {
                step = -1 // turn at the last frame
                frame = last - 1
            } else if loops {
                switch order {
                case .forwards: frame = 0
                case .backwards: frame = last
                case .backAndForth:
                    step = 1 // back at the first: turn again
                    frame = min(1, last)
                }
            } else {
                isPlaying = false
            }
        }
    }

    /// The frames in playing order, for a GIF: backwards reversed; back and forth to the last
    /// and back towards the first, which a looping GIF doesn't repeat.
    private func playingOrder(_ frames: [RGBAImage]) -> [RGBAImage] {
        switch order {
        case .forwards: return frames
        case .backwards: return frames.reversed()
        case .backAndForth:
            guard frames.count > 2 else { return frames }
            let back = frames.reversed().dropFirst()
            return frames + (loops ? Array(back.dropLast()) : Array(back))
        }
    }

    private func export(_ animation: WorldAnimation, action: WorldAction) {
        let base = "\(name.isEmpty ? String(localized: "Character") : name) \(action.title) \(direction.title)"
        if isPlaying {
            let background = isSolid ? background : nil
            let frames = playingOrder(animation.frames)
            Self.exportGIF(background.map { rgb in frames.map { $0.flattened(onto: rgb) } } ?? frames, loops: loops, name: base)
        } else {
            PaperDollImage.export(animation.frames[min(frame, animation.frames.count - 1)], name: base)
        }
    }

    /// Saves frames as an animated GIF at the engine's frame rate (native size, transparent background).
    static func exportGIF(_ frames: [RGBAImage], loops: Bool, name: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.gif]
        panel.nameFieldStringValue = "\(name).gif"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = writeGIF(frames, loops: loops, to: url)
    }

    static func writeGIF(_ frames: [RGBAImage], loops: Bool, to url: URL) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)
        else { return false }
        var gif: [CFString: Any] = [:]
        if loops { gif[kCGImagePropertyGIFLoopCount] = 0 }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: gif] as CFDictionary)
        let delay = 1.0 / Double(WorldAnimation.framesPerSecond)
        let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay,
                                                          kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
        for frame in frames {
            guard let cg = ImageCache.cgImage(frame) else { return false }
            CGImageDestinationAddImage(destination, cg, properties)
        }
        return CGImageDestinationFinalize(destination)
    }
}

/// A colour as six hex digits (`3C4A50`, with or without `#`), with a colour well that sets them.
private struct HexColorField: View {
    @Binding var hex: String
    @State private var text = ""
    @Environment(\.isEnabled) private var isEnabled

    static func rgb(_ hex: String) -> [UInt8]? {
        let digits = hex.trimmingCharacters(in: .whitespaces).uppercased().replacingOccurrences(of: "#", with: "")
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return [UInt8(value >> 16), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    private static func hex(_ rgb: [UInt8]) -> String { rgb.map { String(format: "%02X", $0) }.joined() }

    var body: some View {
        HStack(spacing: 4) {
            TextField("Hex", text: $text, prompt: Text("RRGGBB"))
                .font(.body.monospaced())
                .frame(width: 72)
                .foregroundStyle(Self.rgb(text) == nil && isEnabled ? .red : .primary)
                .onSubmit { commit() }
                .onChange(of: text) { commit() }
            ColorPicker("Background", selection: Binding(
                get: { Color(rgb: Self.rgb(hex) ?? [0, 0, 0]) },
                set: { color in
                    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                    hex = Self.hex([c.redComponent, c.greenComponent, c.blueComponent].map { UInt8((max(0, min(1, $0)) * 255).rounded()) })
                    text = "#" + hex
                }), supportsOpacity: false)
                .labelsHidden()
        }
        .onAppear { text = "#" + hex }
    }

    private func commit() {
        if let rgb = Self.rgb(text) { hex = Self.hex(rgb) }
    }
}

extension Color {
    init(rgb: [UInt8]) {
        self.init(.sRGB, red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255)
    }
}
