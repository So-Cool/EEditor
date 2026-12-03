import AppKit
import EEditorCore
import SwiftUI

/// A small ⓘ that shows what the game says about an item or spell:
/// its icon, name, resref and the game's description.
/// Takes the model as a parameter
/// (it sits in Table and List cells, consistently with other environment objects).
struct InfoButton: View {
    enum Subject: Equatable {
        case item(String, identified: Bool)
        case spell(String)
    }

    let subject: Subject
    let document: SaveDocumentModel
    @State private var presenter = InfoPresenter()
    @Environment(\.isCharacterTabShown) private var isShown

    var body: some View {
        Button { presenter.toggle { InfoPopover(subject: subject, document: document) } } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help("What the game says about it")
        .accessibilityLabel("What the game says about it")
        .background(AnchorReader(presenter: presenter))
        .onDisappear { presenter.close() }
        // Hiding a character tab doesn't count as disappearing.
        .onChange(of: isShown) { if !isShown { presenter.close() } }
    }
}

/// "95 in game ⓘ" beside a saved value; the ⓘ lists what makes it up. "≈" when there's a footnote
/// (something EEditor can't work out exactly).
struct InGameValue: View {
    let label: String
    let value: String
    let lines: [String]
    var footnote: String?
    /// "main hand", "off-hand": which of several values this is.
    var qualifier: String?

    var body: some View {
        let shown = "\(footnote != nil ? "≈ " : "")\(value)"
        HStack(spacing: 4) {
            // With a qualifier ("main hand"), it says which instead of "in game", to stay as narrow
            // as the other rows (the Combat box shares a row with the others at narrow widths).
            Text(qualifier.map { "\(shown) \($0)" } ?? String(localized: "\(shown) in game"))
                .font(.caption)
                .foregroundStyle(.secondary)
            NoteButton(title: String(localized: "\(label): \(shown) in game") + (qualifier.map { ", \($0)" } ?? ""), lines: lines, footnote: footnote)
                .controlSize(.mini)
        }
        .fixedSize() // never truncated; the stat boxes make room or wrap
    }
}

/// An ⓘ that explains something EEditor works out (an in-game value, what a button does), in the
/// same popover as `InfoButton`.
struct NoteButton: View {
    let title: String
    let lines: [String]
    var footnote: String?
    @State private var presenter = InfoPresenter()
    @Environment(\.isCharacterTabShown) private var isShown

    var body: some View {
        Button { presenter.toggle { NotePopover(title: title, lines: lines, footnote: footnote) } } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel("About \(title)")
        .background(AnchorReader(presenter: presenter))
        .onDisappear { presenter.close() }
        // Hiding a character tab doesn't count as disappearing.
        .onChange(of: isShown) { if !isShown { presenter.close() } }
    }
}

private struct NotePopover: View {
    let title: String
    let lines: [String]
    let footnote: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(lines.indices, id: \.self) { Text(lines[$0]) }
            }
            if let footnote {
                Text(footnote).font(.caption).foregroundStyle(.secondary)
            }
        }
        .textSelection(.enabled)
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .lineLimit(nil)
    }
}

/// Shows the popover with AppKit, closed only by us: a click outside it (the ⓘ included) or Esc
/// closes it, and that click is consumed, so what's under it isn't selected or focused too.
/// (SwiftUI's own popover closes itself on such clicks, and fighting that left the ⓘ ignoring
/// its next click.)
@MainActor
private final class InfoPresenter {
    weak var anchor: NSView?
    private var popover: NSPopover?
    private var monitor: Any?
    /// A consumed mouse-down's mouse-up, consumed too, so no button is left mid-press.
    private var pendingUp: NSEvent.EventType?

    private static let ups: [NSEvent.EventType: NSEvent.EventType] = [
        .leftMouseDown: .leftMouseUp, .rightMouseDown: .rightMouseUp, .otherMouseDown: .otherMouseUp,
    ]

    func toggle<Content: View>(_ content: () -> Content) {
        if popover != nil { close(); return }
        guard let anchor, anchor.window != nil else { return }
        let host = NSHostingController(rootView: content())
        host.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.contentViewController = host
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxX)
        self.popover = popover
        installMonitor()
    }

    func close() {
        popover?.close()
        popover = nil
        if pendingUp == nil { removeMonitor() }
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                           .leftMouseUp, .rightMouseUp, .otherMouseUp, .keyDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let type = event.type
            let window = event.window.map(ObjectIdentifier.init)
            let isEscape = type == .keyDown && event.keyCode == 53
            let consume = MainActor.assumeIsolated { self?.consumes(type, in: window, isEscape: isEscape) ?? false }
            return consume ? nil : event
        }
    }

    private func consumes(_ type: NSEvent.EventType, in window: ObjectIdentifier?, isEscape: Bool) -> Bool {
        if type == .keyDown {
            guard isEscape, popover != nil else { return false }
            close()
            return true
        }
        if let up = Self.ups[type] {
            guard let popover, let own = popover.contentViewController?.view.window, window != ObjectIdentifier(own)
            else { return false }
            pendingUp = up
            close()
            return true
        }
        guard type == pendingUp else { return false }
        pendingUp = nil
        if popover == nil { removeMonitor() }
        return true
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// Reports the AppKit view behind the ⓘ, for the popover to point at.
private struct AnchorReader: NSViewRepresentable {
    let presenter: InfoPresenter

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        presenter.anchor = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct InfoPopover: View {
    let subject: InfoButton.Subject
    let document: SaveDocumentModel
    @State private var textHeight: CGFloat = 0

    private var resref: String {
        switch subject {
        case let .item(resref, _), let .spell(resref): resref
        }
    }

    private var name: String {
        switch subject {
        case let .item(resref, _): document.itemInfo(resref)?.name ?? resref
        case let .spell(resref): document.spellInfo(resref)?.name ?? resref
        }
    }

    private var description: String? {
        switch subject {
        case let .item(resref, identified): document.itemDescription(resref, identified: identified)
        case let .spell(resref): document.spellDescription(resref)
        }
    }

    private var icon: IconImage.Kind {
        switch subject {
        case let .item(resref, _): .item(resref)
        case let .spell(resref): .spell(resref)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconImage(kind: icon, images: document.images, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline)
                    Text(resref).font(.caption).foregroundStyle(.secondary)
                }
            }
            if case let .item(resref, _) = subject, let restrictions = document.itemRestrictions(resref) {
                Divider()
                if let member = document.selectedMember, let usability = document.itemUsability(resref, member: member) {
                    UsabilityVerdict(name: document.party[member].name, usability: usability)
                }
                UsabilityGrid(restrictions: restrictions)
            }
            Divider()
            if let description {
                // As tall as the text, up to a limit; longer texts (weapon stats, spell tables)
                // scroll, so the popover always fits on screen.
                ScrollView {
                    Text(description)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
                }
                .frame(height: min(max(textHeight, 16), 360))
            } else {
                Text("The game has no description for this.").foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        // Table cells (the inventory) limit text to one line, and a popover inherits that.
        .lineLimit(nil)
    }
}

/// Who can use an item, from its flags: per group, whichever is shorter of "only …" and "not …".
private struct UsabilityGrid: View {
    let restrictions: ItemRestrictions

    private var rows: [(label: String, text: String)] {
        let groups: [(String, ItemRestrictions.Group)] = [
            (String(localized: "Classes"), restrictions.classes), (String(localized: "Kits"), restrictions.kits),
            (String(localized: "Races"), restrictions.races), (String(localized: "Alignments"), restrictions.alignments),
            (String(localized: "Factions"), restrictions.factions), (String(localized: "Characters"), restrictions.characters),
        ]
        var rows: [(label: String, text: String)] = groups.compactMap { label, group in
            guard !group.excluded.isEmpty else { return nil }
            if group.allowed.isEmpty { return (label, String(localized: "None can use it")) }
            return group.isShorterAsAllowed
                ? (label, String(localized: "Only \(group.allowed.joined(separator: ", "))"))
                : (label, String(localized: "Not \(group.excluded.joined(separator: ", "))"))
        }
        if !restrictions.special.isEmpty { rows.append((String(localized: "Also"), restrictions.special.joined(separator: ", "))) }
        if !restrictions.requirements.isEmpty { rows.append((String(localized: "Requires"), restrictions.requirements.joined(separator: ", "))) }
        return rows
    }

    var body: some View {
        if restrictions.isEmpty {
            Text("Anyone can use it.").font(.callout).foregroundStyle(.secondary)
        } else {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                ForEach(rows, id: \.label) { row in
                    GridRow {
                        Text(row.label).foregroundStyle(.secondary)
                        Text(row.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.callout)
        }
    }
}

/// Whether the selected character can use the item, with the reasons; restrictions lifted by Use
/// Any Item are listed as such.
private struct UsabilityVerdict: View {
    let name: String
    let usability: ItemUsability

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if usability.canUse {
                Label(usability.lifted.isEmpty ? "\(name) can use this" : "\(name) can use this (Use Any Item)",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("\(name) can't use this", systemImage: "nosign").foregroundStyle(.red)
                ForEach(usability.blockers, id: \.self) { Text("• " + $0) }
                    .padding(.leading, 22)
            }
            if !usability.lifted.isEmpty {
                Text("Lifted by Use Any Item: \(usability.lifted.joined(separator: ", "))")
                    .foregroundStyle(.secondary)
                    .padding(.leading, 22)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.callout)
        .labelStyle(VerdictLabelStyle())
    }
}

private struct VerdictLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon.frame(width: 16)
            configuration.title.fontWeight(.medium)
        }
    }
}
