import EEditorCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SaveDocumentModel.self) private var document
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var minimumKeeper = SidebarMinimumKeeper()
    @State private var closeGuard = WindowCloseGuard()

    var body: some View {
        @Bindable var document = document
        splitView
        .disabled(document.isBusy)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { document.windowWidth = $0 }
        .navigationTitle(document.save?.name ?? document.currentGame?.displayName ?? "EEditor")
        .navigationSubtitle(document.save != nil ? (document.game?.displayName ?? "") : "")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button("Back to Saves", systemImage: "chevron.left") {
                    document.requestBackToSaves(settings: settings)
                }
                .disabled(!document.canGoBackToSaves)
                .help("Back to the list of \(document.currentGame?.shortName ?? "") saves")
            }
            ToolbarItem(placement: .navigation) {
                // Models passed in, not read from the environment: toolbar items that overflow
                // into the » menu are hosted separately and can lose environment objects.
                GameToolbarButton(settings: settings, document: document)
            }
            ToolbarItem(placement: .navigation) {
                Button("Open Save…", systemImage: "folder") { document.isChoosingSave = true }
            }
            ToolbarItem(placement: .navigation) {
                Button("Discard Changes", systemImage: "xmark") { document.isConfirmingDiscard = true }
                    .disabled(!document.hasUnsavedChanges || document.isSaving)
                    .help("Discard your changes")
            }
            ToolbarItem(placement: .navigation) {
                Button("Save as Copy", systemImage: "checkmark") { document.saveCopy(settings: settings) }
                    .disabled(!document.hasUnsavedChanges || document.isSaving)
                    .help(document.copyName.map { String(localized: "Save as “\($0)” (the original stays as it is)") }
                          ?? String(localized: "Save as a copy"))
            }
        }
        .fileImporter(isPresented: $document.isChoosingSave, allowedContentTypes: [.folder, .item]) { result in
            if case let .success(url) = result { open(url) }
        }
        // A save folder dropped on the Dock icon, chosen with Open With, or passed to `open -a EEditor`.
        .onOpenURL { url in
            if url.isFileURL { open(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            open(url)
            return true
        }
        .modifier(SettingsChanges(settings: settings, document: document))
        .modifier(WindowHooks(settings: settings, document: document))
        .confirmationDialog(unsavedTitle, isPresented: unsavedBinding, titleVisibility: .visible) {
            Button("Save Changes") { document.saveAndContinue(settings: settings) }
            Button("Don't Save", role: .destructive) { document.discardAndContinue(settings: settings) }
            Button("Keep Editing", role: .cancel) { document.keepEditing() }
        } message: {
            Text(unsavedMessage)
        }
        .confirmationDialog("Discard your changes to “\(document.save?.name ?? String(localized: "this save"))”?",
                            isPresented: $document.isConfirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { document.discardChanges() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Everything goes back to what's in the save. This can't be undone.")
        }
        .alert("Couldn't save", isPresented: saveErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(document.saveError ?? "")\n\nThe original save wasn't changed, and your edits are still here.")
        }
        .overlay(alignment: .bottom) { savedMessage }
        .sheet(isPresented: undetectedBinding) {
            UndetectedGameSheet()
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            PartySidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            // The minimum width belongs to this column, not the window: a window minimum also
            // applies to this column alone while the sidebar opens, and when the two don't fit the
            // split view resizes in one jump instead of animating.
            detail
                // 680: the Overview's header (portrait, name and pickers, paper doll) in one row.
                .frame(minWidth: 680, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(WindowReader { window in
            minimumKeeper.install(on: window)
            closeGuard.install(on: window)
            closeGuard.shouldClose = { [document] in document.requestCloseWindow() }
            document.closeWindow = { [weak window] in window?.close() }
            window.isDocumentEdited = document.hasUnsavedChanges
        })
        // The dot in the close button.
        .onChange(of: document.hasUnsavedChanges) { _, edited in
            closeGuard.window?.isDocumentEdited = edited
        }
        // With the sidebar hidden only the pane's 680 pt minimum is left: hold the window at
        // 900 pt once the close animation is over (see SidebarMinimumKeeper).
        .onChange(of: columnVisibility) { _, visibility in
            guard visibility == .detailOnly else { return }
            Task {
                try? await Task.sleep(for: .seconds(0.4))
                if columnVisibility == .detailOnly { minimumKeeper.hold() }
            }
        }
        // Opening a save brings the party sidebar back.
        .onChange(of: document.save != nil) { _, isOpen in
            if isOpen, columnVisibility == .detailOnly {
                withAnimation { columnVisibility = .all }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        @Bindable var document = document
        switch document.state {
        case .empty:
            EmptyStateView()
        case .browsing:
            SaveBrowserView()
        case .loading:
            ProgressView("Opening save…")
        case let .failed(message):
            ContentUnavailableView("Couldn't open the save", systemImage: "exclamationmark.triangle", description: Text(message))
        case .loaded:
            switch document.selection {
            case let .member(id):
                if let member = document.party.first(where: { $0.id == id }) {
                    CharacterView(member: member, details: document.details[id])
                }
            case .journal:
                JournalView(rows: document.saveDetails?.journal ?? [], folded: $document.foldedJournalChapters, document: document)
            case .variables:
                VariablesView(rows: document.saveDetails?.variables ?? [], document: document)
            case nil:
                ContentUnavailableView("Select a party member", systemImage: "person.3")
            }
        }
    }

    private var unsavedTitle: String {
        String(localized: "“\(document.save?.name ?? String(localized: "This save"))” has unsaved changes")
    }

    private var unsavedMessage: String {
        let copy = document.copyName.map { String(localized: "Saving creates “\($0)”; the original stays as it is.") } ?? ""
        return String(localized: "\(copy) Don't Save discards the edits.")
    }

    private var saveErrorBinding: Binding<Bool> {
        Binding(get: { document.saveError != nil }, set: { if !$0 { document.saveError = nil } })
    }

    /// "Saved as …" for a few seconds after saving.
    @ViewBuilder private var savedMessage: some View {
        if let name = document.lastSavedName {
            HStack(spacing: 10) {
                Label("Saved as “\(name)”", systemImage: "checkmark.circle.fill")
                if let folder = document.save?.folder {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
                        .buttonStyle(.link)
                }
            }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: name) {
                    // Cancelled when a newer message replaces this one: leave that one alone.
                    guard (try? await Task.sleep(for: .seconds(6))) != nil else { return }
                    withAnimation { document.clearSavedMessage() }
                }
        }
    }

    private var unsavedBinding: Binding<Bool> {
        Binding(get: { document.pendingAction != nil }, set: { if !$0 { document.keepEditing() } })
    }

    private var undetectedBinding: Binding<Bool> {
        Binding(get: { document.saveNeedingGame != nil }, set: { if !$0 { document.cancelUndetectedSave() } })
    }

    private func open(_ url: URL) {
        document.requestOpen(url, settings: settings)
    }
}

/// Holds the window at its sidebar-shown minimum (about 900 pt) while the sidebar is hidden, as a
/// real minimum size (so the resize cursor shows it), and releases it the moment the sidebar
/// starts to open. A minimum left in
/// place while it opens binds the content pane, and the window widens instead of animating. The
/// release has to come before the split view lays out the opening: the `columnVisibility`
/// binding updates too late for the system sidebar button, but the split view item's
/// `isCollapsed` changes first, so a prior KVO notification on it is in time.
///
/// SwiftUI writes its own minimum (the pane's 680 pt) back whenever the window resizes, so while
/// holding, the keeper watches the window's minimum and restores the sidebar-shown one.
@MainActor final class SidebarMinimumKeeper {
    static let windowMinimum: CGFloat = 900
    private weak var window: NSWindow?
    private var observation: NSKeyValueObservation?
    private var minimumObservation: NSKeyValueObservation?
    private var isHolding = false
    /// The window's minimum with the sidebar shown (SwiftUI's: sidebar, divider and pane),
    /// recorded as the sidebar starts to close.
    private var shownMinimum: CGFloat = windowMinimum

    func install(on window: NSWindow) {
        // Retried on later updates until the split view exists.
        guard window !== self.window || observation == nil else { return }
        self.window = window
        let split = window.contentView.flatMap(Self.splitView(in:))
        guard let controller = split?.delegate as? NSSplitViewController,
              let sidebar = controller.splitViewItems.first else { return }
        observation = sidebar.observe(\.isCollapsed, options: [.prior]) { [weak self] item, change in
            guard change.isPrior else { return }
            let isCollapsed = item.isCollapsed
            MainActor.assumeIsolated {
                if isCollapsed {
                    self?.release() // about to expand
                } else if let window = self?.window {
                    self?.shownMinimum = max(window.contentMinSize.width, Self.windowMinimum) // about to collapse
                }
            }
        }
        minimumObservation = window.observe(\.contentMinSize) { [weak self] window, _ in
            MainActor.assumeIsolated {
                guard let self, self.isHolding, window.contentMinSize.width < self.shownMinimum else { return }
                window.contentMinSize.width = self.shownMinimum
            }
        }
    }

    /// After the sidebar has finished closing.
    func hold() {
        guard let window else { return }
        isHolding = true
        window.contentMinSize.width = max(window.contentMinSize.width, shownMinimum)
    }

    /// SwiftUI sets the minimum for the sidebar-shown layout itself once it's open.
    func release() {
        isHolding = false
        window?.contentMinSize.width = 0
    }

    /// The split view behind `NavigationSplitView`; its delegate is the split view controller.
    private static func splitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for subview in view.subviews {
            if let split = splitView(in: subview) { return split }
        }
        return nil
    }
}

/// Hands the hosting window to `onWindow` (on every update; the receivers ignore repeats).
private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = view.window { onWindow(window) }
        }
    }
}

/// Sits in front of the window's own (SwiftUI's) delegate to ask before closing with unsaved
/// edits, and forwards everything else unchanged.
@MainActor final class WindowCloseGuard: NSObject, NSWindowDelegate {
    private(set) weak var window: NSWindow?
    /// False keeps the window open (the unsaved-changes dialog then decides).
    var shouldClose: (() -> Bool)?
    // Read by the Objective-C forwarding overrides, which AppKit calls on the main thread.
    nonisolated(unsafe) private weak var original: NSWindowDelegate?

    func install(on window: NSWindow) {
        self.window = window
        guard window.delegate !== self else { return }
        original = window.delegate
        window.delegate = self // the window holds its delegate weakly; ContentView keeps this
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard original?.windowShouldClose?(sender) ?? true else { return false }
        return shouldClose?() ?? true
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }
}

/// Asked once when a save's game can't be detected and no game is being browsed.
private struct UndetectedGameSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(SaveDocumentModel.self) private var document

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Which game is this save from?").font(.headline)
            Text("EEditor couldn't tell from the save itself.").foregroundStyle(.secondary)
            ForEach(GameID.allCases) { game in
                Button {
                    Task { await document.choose(game, forUndetectedSaveWith: settings) }
                } label: {
                    Label {
                        Text(game.displayName)
                    } icon: {
                        GameIcon(install: settings.install(for: game), size: 24)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { document.cancelUndetectedSave() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}


/// Shows the effect of a change in Settings: another install, save folder or text language.
private struct SettingsChanges: ViewModifier {
    let settings: AppSettings
    let document: SaveDocumentModel

    func body(content: Content) -> some View {
        content
            .onChange(of: settings.installPaths) {
                Task { await document.refresh(settings: settings) }
            }
            .onChange(of: settings.documentsFolders) {
                Task {
                    await document.refreshSaveList(settings: settings)
                    await document.refresh(settings: settings) // its Baldur.lua may name another language
                }
            }
            .onChange(of: settings.textLanguages) {
                Task { await document.refresh(settings: settings) }
            }
    }
}

/// The window's undo manager for the document's edits, and a fresh save list whenever EEditor
/// comes to the front (the game may have saved meanwhile).
private struct WindowHooks: ViewModifier {
    let settings: AppSettings
    let document: SaveDocumentModel
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content
            .onAppear { document.undoManager = undoManager }
            .onChange(of: undoManager) { document.undoManager = undoManager }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await document.refreshSaveList(settings: settings) }
            }
    }
}
