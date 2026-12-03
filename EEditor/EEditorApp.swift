import AppKit
import SwiftUI

@main
struct EEditorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings()
    @State private var document = SaveDocumentModel()

    var body: some Scene {
        Window("EEditor", id: "main") {
            ContentView()
                .environment(settings)
                .environment(document)
                .frame(minHeight: 520)
                .onAppear { appDelegate.document = document }
        }
        .commands {
            // View > Show/Hide Sidebar (⌃⌘S), the same action as the sidebar button, in a section of
            // its own above Enter Full Screen.
            SidebarCommands()
            CommandGroup(after: .sidebar) {
                PaperDollWindowCommand(document: document)
                Divider()
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Save…") { document.isChoosingSave = true }
                    .keyboardShortcut("o")
                    .disabled(document.isBusy)
                Button("Back to Saves") { document.requestBackToSaves(settings: settings) }
                    .keyboardShortcut("[")
                    .disabled(!document.canGoBackToSaves)
            }
            CommandGroup(replacing: .saveItem) {
                // Asks first; no shortcut, so edits aren't lost to a slip of the keyboard.
                Button("Discard Changes…") { document.isConfirmingDiscard = true }
                    .disabled(!document.hasUnsavedChanges || document.isSaving)
                // Never overwrites: writes a new "(edit N)" copy next to the save.
                Button("Save as Copy") { document.saveCopy(settings: settings) }
                    .keyboardShortcut("s")
                    .disabled(!document.hasUnsavedChanges || document.isSaving)
            }
            CommandGroup(after: .pasteboard) {
                InventoryEditCommands()
                Divider()
                Button("Heal & Refill Selected") { document.selectedMember.map { document.healAndRefill(member: $0) } }
                    .disabled(document.selectedMember == nil || document.isBusy)
                Button("Heal & Refill Party") { document.healAndRefillParty() }
                    .disabled(document.save == nil || document.isBusy)
            }
            CommandGroup(before: .sidebar) {
                ForEach(CharacterTab.allCases) { tab in
                    Button(tab.title) { document.characterTab = tab }
                        .keyboardShortcut(tab.shortcut)
                        .disabled(!document.isShowingCharacter)
                }
                Divider()
            }
            GameCommands(settings: settings, document: document)
        }

        // The selected character's paper doll, to watch while editing equipment or colours.
        Window("Paper Doll", id: "paperdoll") {
            PaperDollWindow()
                .environment(settings)
                .environment(document)
        }
        .defaultSize(width: 380, height: 520)

        Settings {
            SettingsView()
                .environment(settings)
        }
    }
}

/// View > Show/Hide Paper Doll: opens or closes the paper-doll window.
private struct PaperDollWindowCommand: View {
    let document: SaveDocumentModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Button(document.isPaperDollWindowOpen ? "Hide Paper Doll" : "Show Paper Doll") {
            if document.isPaperDollWindowOpen { dismissWindow(id: "paperdoll") } else { openWindow(id: "paperdoll") }
        }
        .keyboardShortcut("p", modifiers: [.command, .option])
    }
}

/// Asks before quitting with unsaved edits (the window's unsaved-changes dialog answers), and
/// ends editing on any click outside a text field.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    var document: SaveDocumentModel?
    private var clickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        clickMonitor = EndEditingOnClick.install()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let document, !document.requestQuit() else { return .terminateNow }
        return .terminateLater
    }
}

/// A click anywhere but in a text field finishes the field being edited (which then commits, as
/// when tabbing away) before the click does its own work: stars, steppers, labels, gaps between
/// boxes. SwiftUI's controls and plain text don't take the focus themselves, so without this the
/// field kept editing.
enum EndEditingOnClick {
    static func install() -> Any? {
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            let windowNumber = event.windowNumber, location = event.locationInWindow
            MainActor.assumeIsolated { endEditing(windowNumber: windowNumber, at: location) }
            return event
        }
    }

    @MainActor private static func endEditing(windowNumber: Int, at location: NSPoint) {
        guard let window = NSApp.window(withWindowNumber: windowNumber),
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let content = window.contentView else { return }
        var view = content.hitTest(location)
        while let current = view {
            if current is NSTextField || current is NSTextView { return }
            view = current.superview
        }
        window.makeFirstResponder(nil)
    }
}
