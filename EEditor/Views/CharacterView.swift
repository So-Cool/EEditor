import EEditorCore
import SwiftUI

/// One party member: overview, inventory, spells and effects tabs.
struct CharacterView: View {
    let member: PartyMemberSummary
    let details: CharacterDetails?
    @Environment(SaveDocumentModel.self) private var document

    var body: some View {
        @Bindable var document = document
        // The tab bar sits above the content, not over it, so its material doesn't take on the
        // colour of whatever scrolls beneath (the Spells list is darker than the tables).
        VStack(spacing: 0) {
            CharacterTabBar(selection: $document.characterTab) { document.isTabEdited($0, member: member.id) }
                .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
            content
        }
    }

    /// Tabs already shown for this member stay built (hidden), so switching back to one doesn't
    /// rebuild its fields and tables from scratch (~2× faster). A hidden tab's AppKit views stay
    /// in the window, so switching ends editing and clears the focus, and its popovers close.
    @State private var builtTabs: (member: Int, tabs: Set<CharacterTab>) = (-1, [])

    private var content: some View {
        let built = builtTabs.member == member.id ? builtTabs.tabs : []
        return ZStack {
            ForEach(CharacterTab.allCases) { tab in
                if tab == document.characterTab || built.contains(tab) {
                    let isShown = tab == document.characterTab
                    tabContent(tab)
                        .opacity(isShown ? 1 : 0)
                        .allowsHitTesting(isShown)
                        .accessibilityHidden(!isShown)
                        .environment(\.isCharacterTabShown, isShown)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onChange(of: TabKey(member: member.id, tab: document.characterTab), initial: true) { _, shown in
            if builtTabs.member != shown.member { builtTabs = (shown.member, []) }
            builtTabs.tabs.insert(shown.tab)
            // Typing or arrow keys mustn't go to a field or table in a tab that's now hidden.
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
    }

    @ViewBuilder private func tabContent(_ tab: CharacterTab) -> some View {
        @Bindable var document = document
        Group {
            switch tab {
            case .overview:
                CharacterSheetView(member: member, biography: details?.biography,
                                   savePortrait: document.savePortrait(member.id), images: document.images,
                                   document: document)
            case .inventory: InventoryView(rows: details?.inventory ?? [], images: document.images,
                                           document: document, member: member.id)
            case .spells: SpellsView(details: details, images: document.images, folded: $document.foldedSpellSections,
                                     document: document, member: member.id)
            case .skills: SkillsView(member: member.id, document: document)
            case .effects: EffectsView(rows: details?.effects ?? [], changes: document.effectChanges(member.id),
                                       document: document, member: member.id)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

extension EnvironmentValues {
    /// False inside a character tab that's built but hidden.
    @Entry var isCharacterTabShown = true
}

private struct TabKey: Equatable {
    let member: Int
    let tab: CharacterTab
}

/// The tab switcher, drawn like a segmented control so each tab can carry an edit dot (the
/// system segmented control only shows text and template images).
private struct CharacterTabBar: View {
    @Binding var selection: CharacterTab
    let isEdited: (CharacterTab) -> Bool

    var body: some View {
        DottedTabBar(tabs: CharacterTab.allCases, title: \.title, selection: $selection, isEdited: isEdited)
    }
}

/// The sections of the character detail, also reachable from the View menu (⌘1–⌘4).
enum CharacterTab: String, CaseIterable, Identifiable {
    case overview, inventory, spells, skills, effects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .inventory: String(localized: "Inventory")
        case .spells: String(localized: "Spells")
        case .skills: String(localized: "Skills")
        case .effects: String(localized: "Effects")
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .overview: "1"
        case .inventory: "2"
        case .spells: "3"
        case .skills: "4"
        case .effects: "5"
        }
    }
}
