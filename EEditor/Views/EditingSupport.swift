import AppKit
import SwiftUI

/// Marks a value that differs from the save. White on a selected (blue) list row.
struct EditedDot: View {
    let isEdited: Bool
    @Environment(\.backgroundProminence) private var prominence

    init(_ isEdited: Bool) { self.isEdited = isEdited }

    var body: some View {
        Circle()
            .fill(isEdited ? (prominence == .increased ? Color.white : Color.accentColor) : Color.clear)
            .frame(width: 6, height: 6)
            .help(isEdited ? "Changed (not saved yet)" : "")
            .accessibilityHidden(!isEdited)
            .accessibilityLabel("Changed")
    }
}

/// Marks an item the character can't use (the game tints such items red); the reasons on hover.
struct UnusableMark: View {
    let blockers: [String]

    var body: some View {
        Image(systemName: "nosign")
            .foregroundStyle(.red)
            .help(String(localized: "Can't use: \(blockers.joined(separator: "; "))"))
            .accessibilityLabel("Can't use")
    }
}

/// "Selected" on the weapon or ammunition the character fights with, "Launcher" on the bow or
/// sling that fires it; "Main hand" and "Off-hand" with two weapons.
struct WeaponUseMark: View {
    let use: WeaponUse

    var body: some View {
        Text(use.label)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(.tint.opacity(0.15), in: Capsule())
            .foregroundStyle(.tint)
            .fixedSize()
    }
}

/// A segmented tab bar with an edited dot beside each changed tab (the character tabs, the
/// Appearance window).
struct DottedTabBar<Tab: Hashable>: View {
    let tabs: [Tab]
    let title: (Tab) -> String
    @Binding var selection: Tab
    let isEdited: (Tab) -> Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs, id: \.self) { tab in
                Text(title(tab))
                    .padding(.horizontal, 17)
                    .padding(.vertical, 3)
                    // In the leading padding, so tabs keep their width with or without it.
                    .overlay(alignment: .leading) { EditedDot(isEdited(tab)).padding(.leading, 5) }
                    .background(RoundedRectangle(cornerRadius: 5)
                        .fill(selection == tab ? Color.primary.opacity(0.16) : .clear))
                    .contentShape(Rectangle())
                    // Switches on mouse-down, as the system segmented control does (a button
                    // waits for mouse-up, which feels slow).
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                        if selection != tab { selection = tab }
                    })
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(selection == tab ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selection = tab }
                    .accessibilityValue(isEdited(tab) ? "Changed" : "")
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(.quaternary.opacity(0.6)))
        .fixedSize()
    }
}

/// An icon button for the bars below the tables; the whole 24 × 20 area takes the click.
struct ActionBarButton: View {
    let title: String
    let symbol: String
    let help: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 24, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .disabled(!enabled)
        .help(help)
    }
}

extension View {
    /// A click on an empty part of this view finishes editing the current field (which then
    /// commits, as when tabbing away). Clicks on controls are unaffected.
    func endsEditingOnBackgroundClick() -> some View {
        background {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
        }
    }

    /// The same for a whole area, labels included (for boxes, whose own background takes the
    /// click). Controls inside still get their clicks first.
    func endsEditingOnClick() -> some View {
        contentShape(Rectangle())
            .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
    }
}
