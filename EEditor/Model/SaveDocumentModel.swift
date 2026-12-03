import AppKit
import EEditorCore
import Foundation
import Observation

/// What the sidebar can show.
enum SidebarItem: Hashable {
    case member(Int)
    case journal
    case variables
}

/// Which saves the browser shows: all of them, or one save folder.
enum SaveCategory: Hashable {
    case all
    case kind(SaveGroup.Kind)

    func includes(_ kind: SaveGroup.Kind) -> Bool {
        self == .all || self == .kind(kind)
    }
}

/// The game you're working in, its save list, the open save and its edits. Saving never
/// overwrites a save: it writes a new "(edit N)" copy next to it (`SaveWriter`).
@MainActor @Observable
final class SaveDocumentModel {
    enum State {
        case empty
        /// Showing `currentGame`'s saves.
        case browsing
        case loading
        case loaded
        case failed(String)
    }

    /// Something that would close the open save, waiting for the unsaved-changes dialog.
    enum PendingAction: Equatable {
        case switchGame(GameID)
        case open(URL)
        case backToSaves
        case quit
        case closeWindow
    }

    private(set) var state: State = .empty
    /// The game chosen in the toolbar, or detected from the open save.
    private(set) var currentGame: GameID?
    private(set) var saveGroups: [SaveGroup] = []
    /// The category chosen in the browsing sidebar, remembered per game.
    private var browseFilters: [GameID: SaveCategory] = [:]
    /// The window's and sidebar's widths, for a save-list column count that doesn't change when
    /// the sidebar is shown or hidden.
    var windowWidth: CGFloat = 0
    var sidebarWidth: CGFloat = 250
    /// Save list groups folded by the user, per game; kept across Back to Saves.
    private var foldedSaveGroupsByGame: [GameID: Set<SaveGroup.Kind>] = [:]
    /// Spell sections ("Wizard", "Active"…) and journal chapters folded by the user, kept while
    /// switching character.
    var foldedSpellSections: Set<String> = []
    var foldedJournalChapters: Set<Int> = []
    /// Why there's no save list (no documents folder found or set).
    private(set) var browsingProblem: String?

    private(set) var save: SaveGame? {
        didSet { editGeneration &+= 1 }
    }
    /// Which game the open save belongs to.
    private(set) var game: GameID?
    private(set) var party: [PartyMemberSummary] = []
    /// Per party member, by `PartyMemberSummary.id`.
    private(set) var details: [Int: CharacterDetails] = [:] {
        didSet { editGeneration &+= 1 }
    }

    /// Drops what's worked out about members (usability, stats, weapons): the ones whose
    /// creature changed, or all of them (new save or game text).
    private func forgetMembers(_ members: Set<Int>? = nil) {
        guard let members else {
            itemUsers = [:]; statModifierCache = [:]; overviewStatsCache = [:]; weaponUseCache = [:]; weaponRolesCache = [:]
            allMembersRevision &+= 1
            return
        }
        for m in members {
            itemUsers[m] = nil; statModifierCache[m] = nil; overviewStatsCache[m] = nil; weaponUseCache[m] = nil; weaponRolesCache[m] = nil
            memberRevisions[m, default: 0] &+= 1
        }
    }

    /// Changes when a member's creature (or the game text) changes, and not with other edits: a
    /// key for drawings of the member that unrelated edits (gold, another member) don't redo.
    func revision(of member: Int) -> Int { memberRevisions[member, default: 0] &+ allMembersRevision &* 65_536 }
    private var memberRevisions: [Int: Int] = [:]
    private var allMembersRevision = 0
    @ObservationIgnored private var itemUsers: [Int: ItemUser] = [:]
    @ObservationIgnored private var statModifierCache: [Int: [CharacterStat: [StatModifier]]] = [:]
    @ObservationIgnored private var overviewStatsCache: [Int: [CharacterStat: StatBreakdown]] = [:]
    @ObservationIgnored private var weaponUseCache: [Int: [Int: WeaponUse]] = [:]
    @ObservationIgnored private var weaponProficiencyLists: [GameID: [WeaponProficiency]] = [:]
    private(set) var saveDetails: SaveDetails?
    /// Why names aren't shown (no install configured, or it failed to load).
    private(set) var gameDataProblem: String?
    var selection: SidebarItem?
    /// The character detail section shown (shared by the tab control and the View menu).
    var characterTab: CharacterTab = .overview
    /// Whether the paper-doll window is open (for the View menu).
    var isPaperDollWindowOpen = false
    var isChoosingSave = false
    /// Icons and portraits for the open save's game.
    let images = ImageCache()

    /// The open save's GAM with the user's edits; written by "Save as Copy".
    private(set) var editedGAM: GAM? {
        didSet {
            editGeneration &+= 1
            let count = max(editedGAM?.party.count ?? 0, oldValue?.party.count ?? 0)
            forgetMembers(Set((0 ..< count).filter { editedGAM?.party[safe: $0] != oldValue?.party[safe: $0] }))
            if editedGAM != oldValue { registerUndo { $0.editedGAM = oldValue } }
        }
    }
    /// Bumped whenever the save, its edits or the derived details change. Views that read
    /// `isTabEdited` depend on it, so its cache can be returned without reading the save.
    private(set) var editGeneration = 0
    @ObservationIgnored private var tabEditedCache: (generation: Int, values: [Int: [CharacterTab: Bool]]) = (-1, [:])
    /// Set while the unsaved-changes dialog is up.
    var pendingAction: PendingAction?
    /// The copy just written, for the "Saved as" message.
    private(set) var lastSavedName: String?
    /// Why the last save failed, for an alert.
    var saveError: String?
    /// Closes the window once the close guard is resolved (set by the window's view).
    var closeWindow: (() -> Void)?
    /// Set while "Discard your changes?" is up (from the toolbar or the File menu).
    var isConfirmingDiscard = false
    /// The open save's game text, for rebuilding a party member's summary after an edit.
    private var text: GameText?
    /// Every item in each game, for the item picker (loaded on first use).
    @ObservationIgnored private var itemCatalogs: [GameID: [ItemInfo]] = [:]
    /// Every spell in each game, for the spell picker (loaded on first use).
    @ObservationIgnored private var spellCatalogs: [GameID: [SpellInfo]] = [:]
    private var spellInfoCache: [String: SpellInfo] = [:]
    private var itemInfoCache: [String: ItemInfo] = [:]
    /// The open save's `BALDUR.SAV` (nil if it has none or it couldn't be read).
    private var savedSAV: SAV?
    /// `BALDUR.SAV` or its `DEFAULT.TOH` when the save has it but it couldn't be read: edits that
    /// would rewrite it (containers, the save's own strings) are refused, as the copy would lose
    /// what couldn't be read.
    private(set) var unreadableSaveFile: String?
    /// While a copy is being written: saving again and editing are off.
    private(set) var isSaving = false
    /// While a save opens or is saved: editing is off, so nothing typed meanwhile is lost.
    var isBusy: Bool {
        if isSaving { return true }
        if case .loading = state { return true }
        return false
    }
    /// Whether the save's own strings (renamed NPCs, your own biographies) can be edited.
    var canEditSaveStrings: Bool { unreadableSaveFile == nil }
    /// Container contents by container resref as saved (loaded on first use; unobserved) and the
    /// ones edited (only containers changed by an edit).
    @ObservationIgnored private var savedStores: [String: STO] = [:]
    /// See `savedSlotTotals`; cleared whenever the save or its game data changes.
    @ObservationIgnored private var savedSlotTotalsCache: [Int: [String: Int]] = [:]
    private(set) var editedStores: [String: STO] = [:] {
        didSet {
            editGeneration &+= 1
            if editedStores != oldValue { registerUndo { $0.editedStores = oldValue } }
        }
    }
    /// A save whose game couldn't be detected, waiting for the user to say which game it is.
    private(set) var saveNeedingGame: SaveGame?

    /// The save's own strings (`DEFAULT.TOH`), as saved and with edits (own biographies).
    private var savedOverrides = TOH()
    private var overrides = TOH() {
        didSet {
            editGeneration &+= 1
            if overrides != oldValue { registerUndo { $0.overrides = oldValue } }
        }
    }

    // MARK: Undo

    /// The window's undo manager (set by the window's view): every edit can be undone (⌘Z) and
    /// redone, one step per user action, across characters. Opening, saving and discarding
    /// start afresh.
    @ObservationIgnored weak var undoManager: UndoManager?
    /// Above zero while values are set that aren't edits (loading a save or a container).
    @ObservationIgnored private var undoPaused = 0

    /// Records how to put a value back. Undoing sets it again, which records the redo.
    private func registerUndo(_ restore: @escaping @MainActor @Sendable (SaveDocumentModel) -> Void) {
        guard undoPaused == 0, save != nil, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            // AppKit undoes on the main thread.
            MainActor.assumeIsolated {
                restore(model)
                model.rebuildAll()
            }
        }
        undoManager.setActionName(String(localized: "Edit"))
    }

    /// Sets values that aren't edits (nothing to undo).
    private func withoutUndo(_ body: () -> Void) {
        undoPaused += 1
        defer { undoPaused -= 1 }
        body()
    }

    /// A fresh start: the save was opened, saved or its edits discarded.
    private func clearUndo() {
        undoManager?.removeAllActions(withTarget: self)
    }
    @ObservationIgnored private var refreshToken = 0
    /// Game text by install and language, so switching back is instant.
    private var textCache: [TextKey: GameText] = [:]
    /// The text each game's item and spell catalogs were read from: they're dropped when it
    /// changes (another install or language).
    private var catalogTextKeys: [GameID: TextKey] = [:]

    private struct TextKey: Hashable {
        let root: URL
        let language: String
    }

    // MARK: Guarded actions

    /// Choose the game to work in. Asks first if the open save has unsaved changes.
    func requestSwitch(to game: GameID, settings: AppSettings) {
        // Choosing the game already open keeps the save open (Back to Saves leaves it).
        if game == currentGame, save != nil { return }
        perform(.switchGame(game), settings: settings)
    }

    /// Open another save. Asks first if the open save has unsaved changes.
    func requestOpen(_ url: URL, settings: AppSettings) {
        perform(.open(url), settings: settings)
    }

    /// Close the open save and return to its game's save list. Asks first if there are unsaved
    /// changes.
    func requestBackToSaves(settings: AppSettings) {
        perform(.backToSaves, settings: settings)
    }

    /// Whether a character is shown, so the View menu's section commands apply.
    var isShowingCharacter: Bool {
        if case .member = selection, save != nil { return true }
        return false
    }

    /// The category of saves shown for the current game.
    var browseFilter: SaveCategory {
        get { currentGame.flatMap { browseFilters[$0] } ?? .all }
        set { if let currentGame { browseFilters[currentGame] = newValue } }
    }

    /// The save list groups folded in the current game.
    var foldedSaveGroups: Set<SaveGroup.Kind> {
        get { currentGame.flatMap { foldedSaveGroupsByGame[$0] } ?? [] }
        set { if let currentGame { foldedSaveGroupsByGame[currentGame] = newValue } }
    }

    /// Whether there's a save list to go back to.
    var canGoBackToSaves: Bool { save != nil && currentGame != nil }

    /// Edits not yet written: the edited GAM differs from the one on disk, so setting a value
    /// back by hand clears it.
    /// Worked out once per edit: menus, toolbar and window ask on every redraw.
    var hasUnsavedChanges: Bool {
        if unsavedCache.generation == editGeneration { return unsavedCache.value }
        let value: Bool
        if let save, let editedGAM {
            value = editedGAM != save.gam || editedStores.contains { savedStores[$0.key] != $0.value } || overrides != savedOverrides
        } else {
            value = false
        }
        unsavedCache = (editGeneration, value)
        return value
    }
    @ObservationIgnored private var unsavedCache: (generation: Int, value: Bool) = (-1, false)

    /// The folder name "Save as Copy" will create.
    var copyName: String? {
        save.map { SaveGame.parseFolderName(SaveWriter.copyFolderName(for: $0.folder)).name }
    }

    // MARK: Editing

    var gold: UInt32 {
        get { editedGAM?.header.gold ?? 0 }
        set { editedGAM?.header.gold = newValue }
    }

    /// 1–20 as the game shows it; stored ×10. Unchanged values aren't rewritten, so a stored
    /// value that isn't a multiple of 10 survives until it's actually edited.
    var reputation: Int {
        get { Int(editedGAM?.header.partyReputation ?? 0) / 10 }
        set {
            let clamped = min(max(newValue, 1), 20)
            guard clamped != reputation else { return }
            editedGAM?.setReputation(UInt32(clamped * 10))
        }
    }

    /// Puts every edited value back to what's in the save on disk.
    func discardChanges() {
        endEditing()
        withoutUndo {
            editedGAM = save?.gam
            editedStores = [:]
            overrides = savedOverrides
        }
        clearUndo()
        rebuildParty()
        if let gam = editedGAM {
            for (i, character) in gam.party.enumerated() {
                details[i] = CharacterDetails(character: character, text: text, overrides: overrides)
            }
            saveDetails = SaveDetails(gam: gam, text: text, overrides: overrides)
        }
    }

    // MARK: Editing party members

    /// The nine alignments with the game's names (empty without game data).
    var alignmentOptions: [(value: Int, name: String)] { text?.alignments ?? [] }

    /// Male and female, named by the game's GENDER.IDS.
    var genderOptions: [(value: Int, name: String)] {
        [1, 2].map { ($0, text?.genderName($0) ?? ($0 == 1 ? String(localized: "Male") : String(localized: "Female"))) }
    }

    /// A party member's header with the edits.
    func header(_ member: Int) -> CREHeader? {
        editedGAM?.party[safe: member]?.creature.cre?.header
    }

    /// A party member's header as saved.
    func savedHeader(_ member: Int) -> CREHeader? {
        save?.gam.party[safe: member]?.creature.cre?.header
    }

    /// A header field as an Int, for number fields and pickers.
    func value<T: FixedWidthInteger>(_ member: Int, _ field: WritableKeyPath<CREHeader, T>) -> Int {
        header(member).map { Int($0[keyPath: field]) } ?? 0
    }

    /// Sets a header field, clamped to what it can store. Unchanged values aren't written.
    func setValue<T: FixedWidthInteger>(_ member: Int, _ field: WritableKeyPath<CREHeader, T>, _ value: Int) {
        guard var gam = editedGAM, let current = header(member), Int(current[keyPath: field]) != value else { return }
        do {
            try gam.updateCreature(partyIndex: member) { $0[keyPath: field] = T(clamping: value) }
        } catch {
            return // unparsed creatures show no editable fields
        }
        editedGAM = gam
        rebuildParty(member)
        // Abilities change derived values elsewhere (Wisdom → priest slots).
        details[member] = CharacterDetails(character: gam.party[member], text: text, overrides: overrides)
    }

    /// Whether a field differs from the saved value.
    func isEdited<T: FixedWidthInteger>(_ member: Int, _ field: WritableKeyPath<CREHeader, T>) -> Bool {
        guard let edited = header(member), let saved = savedHeader(member) else { return false }
        return edited[keyPath: field] != saved[keyPath: field]
    }

    /// Sets the gender and, when the game has a twin animation (FIGHTER_MALE_HUMAN ↔
    /// FIGHTER_FEMALE_HUMAN…), the body too: the look comes from the animation, not the gender.
    func setGender(_ member: Int, _ gender: Int) {
        guard var gam = editedGAM, let current = header(member), Int(current.editableGender) != gender else { return }
        let body = text?.animationID(Int(current.animationID), forGender: gender)
        do {
            try gam.updateCreature(partyIndex: member) { header in
                header.editableGender = UInt8(clamping: gender)
                if let body { header.animationID = UInt32(body) }
            }
        } catch {
            return
        }
        editedGAM = gam
        rebuildParty(member)
    }

    /// Whether changing a party member's gender also changes their body (BG, BG2, IWD:EE player
    /// animations; not PST:EE or other creatures).
    func genderChangesBody(_ member: Int) -> Bool {
        guard let animation = header(member)?.animationID else { return false }
        return text?.animationID(Int(animation), forGender: 2) != nil
    }

    func isGenderEdited(_ member: Int) -> Bool {
        isEdited(member, \.editableGender) || isEdited(member, \.animationID)
    }

    /// Whether a party member can be renamed: a name stored in the save (protagonist, created
    /// characters), or a joinable NPC's name strings, overridden in the save's own strings.
    func canRename(_ member: Int) -> Bool {
        guard let gam = editedGAM else { return false }
        return gam.canRename(partyIndex: member) || (canEditSaveStrings && !gam.nameStrrefs(partyIndex: member).isEmpty)
    }

    /// Whether renaming changes the save's own strings (a joinable NPC) rather than its record.
    func renamesThroughText(_ member: Int) -> Bool {
        editedGAM.map { !$0.canRename(partyIndex: member) && !$0.nameStrrefs(partyIndex: member).isEmpty } ?? false
    }

    /// Renames a party member; returns why not, if it couldn't be done.
    func rename(_ member: Int, to name: String) -> String? {
        guard var gam = editedGAM else { return nil }
        if renamesThroughText(member) {
            if let file = unreadableSaveFile { return SaveWriteError.wouldLoseData(file).localizedDescription }
            guard !name.isEmpty, !name.contains("\0") else { return CharacterEditError.nameEmpty.localizedDescription }
            var strings = overrides
            for strref in gam.nameStrrefs(partyIndex: member) {
                // Back to the game's own text: no override (unless the save had one).
                if savedOverrides.string(strref) == nil, text?.string(strref) == name {
                    strings.removeString(strref)
                } else {
                    strings.setString(name, for: strref)
                }
            }
            overrides = strings
            rebuildParty(member)
            return nil
        }
        do {
            try gam.renameCharacter(partyIndex: member, to: name)
        } catch {
            return error.localizedDescription
        }
        editedGAM = gam
        rebuildParty(member)
        return nil
    }

    func isNameEdited(_ member: Int) -> Bool {
        if editedGAM?.party[safe: member]?.npc.name != save?.gam.party[safe: member]?.npc.name { return true }
        return (editedGAM?.nameStrrefs(partyIndex: member) ?? []).contains { overrides.string($0) != savedOverrides.string($0) }
    }

    /// Whether anything about a party member differs from the save (for the sidebar dot).
    /// The sidebar dot: any of the member's tabs shows a change.
    func isMemberEdited(_ member: Int) -> Bool {
        CharacterTab.allCases.contains { isTabEdited($0, member: member) }
    }

    /// Whether a character tab shows anything changed, including values derived from edits made
    /// elsewhere (Wisdom or a ring changing spell slots).
    /// The header bytes the Skills tab edits, and the rest (the Overview's).
    private static func skillBytes(_ cre: CRE?) -> [[UInt8]]? {
        cre.map { cre in CREHeader.skillByteRanges.map { Array(cre.header.raw[$0]) } }
    }

    private static func headerOutsideSkills(_ cre: CRE?) -> [UInt8]? {
        guard var raw = cre?.header.raw else { return nil }
        for range in CREHeader.skillByteRanges where range.upperBound <= raw.count { raw.replaceSubrange(range, with: repeatElement(0, count: range.count)) }
        // The protagonist's copy of the party reputation (0x44): edited in the sidebar, not here.
        if raw.count > 0x44 { raw[0x44] = 0 }
        return raw
    }

    /// Memoized: the tab bar and the sidebar ask on every redraw, and the spell and inventory
    /// checks walk every level and slot.
    func isTabEdited(_ tab: CharacterTab, member: Int) -> Bool {
        if tabEditedCache.generation != editGeneration { tabEditedCache = (editGeneration, [:]) }
        if let cached = tabEditedCache.values[member]?[tab] { return cached }
        let edited = computeIsTabEdited(tab, member: member)
        tabEditedCache.values[member, default: [:]][tab] = edited
        return edited
    }

    private func computeIsTabEdited(_ tab: CharacterTab, member: Int) -> Bool {
        guard let edited = editedGAM?.party[safe: member], let saved = save?.gam.party[safe: member] else { return false }
        let (now, before) = (edited.creature.cre, saved.creature.cre)
        switch tab {
        case .overview:
            // Names and biographies kept in the save's own strings count too.
            return edited.npc != saved.npc || Self.headerOutsideSkills(now) != Self.headerOutsideSkills(before)
                || isNameEdited(member) || isAppearanceEdited(member)
        case .skills:
            return Self.skillBytes(now) != Self.skillBytes(before)
                || now?.effects.filter { $0.opcode == 233 } != before?.effects.filter { $0.opcode == 233 }
        case .inventory:
            // The same rule as the slot dots: what each slot holds, not where it sits in the item
            // list (an item put back goes to the end of the list).
            let slots = max(now?.itemSlotCount ?? 0, before?.itemSlotCount ?? 0)
            if (0 ..< slots).contains(where: { isSlotEdited(member: member, slot: $0) }) { return true }
            return (now?.items ?? []).contains { isStoreEdited($0.resource.name) }
        case .spells:
            // The same rules as the level dots.
            let rows = Set((now?.memorizationInfo ?? []).map { "\($0.type)-\($0.level)" })
            if (now?.memorizationInfo ?? []).contains(where: { isSpellLevelEdited(member: member, level: Int($0.level), type: $0.type) })
                || rows.count != Set((before?.memorizationInfo ?? []).map { "\($0.type)-\($0.level)" }).count { return true }
            if isHighLevelAbilityEdited(nil, member: member) { return true }
            return (details[member]?.memorization ?? []).contains { isSlotCountEdited(member: member, level: $0.level, type: $0.type) }
        case .effects:
            return now?.effects != before?.effects
        }
    }

    /// The game's XP cap for a member's class (nil without game data).
    func experienceCap(_ member: Int) -> Int? {
        guard let header = header(member) else { return nil }
        return text?.experienceCap(classID: header.classID, campaign: editedGAM?.header.campaign ?? "")
    }

    /// How the member's XP counts towards their classes (with the XP as edited).
    func experienceShare(_ member: Int) -> ExperienceShare {
        guard let header = header(member) else { return .single }
        return text?.experienceShare(header) ?? .single
    }

    /// Party gold is a dword the engine treats as signed: one gp past 2,147,483,647 wraps to
    /// -2,147,483,648 (checked in game). Half that leaves room for what the party earns.
    static let goldLimit = 1_073_741_824

    var isGoldEdited: Bool { editedGAM?.header.gold != save?.gam.header.gold }
    var isReputationEdited: Bool { editedGAM?.header.partyReputation != save?.gam.header.partyReputation }

    // MARK: Paper doll

    /// What each character's paper doll shows (layers and the selection ring), by name:
    /// view options, remembered; everything shown and no ring by default.
    private var paperDollOptionsByName: [String: PaperDollOptions] = {
        guard let stored = UserDefaults.standard.dictionary(forKey: "PaperDollOptions") as? [String: [String]] else { return [:] }
        return stored.mapValues { values in
            let hidden = Set(values.compactMap(PaperDollLayer.Kind.init))
            return PaperDollOptions(shown: Set(PaperDollLayer.Kind.allCases).subtracting(hidden),
                                    ring: values.lazy.compactMap { $0.hasPrefix("ring:") ? PaperDollOptions.Ring(rawValue: String($0.dropFirst(5))) : nil }.first)
        }
    }() {
        didSet {
            let stored = paperDollOptionsByName.mapValues { options in
                Set(PaperDollLayer.Kind.allCases).subtracting(options.shown).map(\.rawValue) + (options.ring.map { ["ring:" + $0.rawValue] } ?? [])
            }
            UserDefaults.standard.set(stored, forKey: "PaperDollOptions")
        }
    }

    private func paperDollKey(_ member: Int) -> String {
        let name = party.first { $0.id == member }?.name ?? ""
        return name.isEmpty ? "#\(member)" : name
    }

    func paperDollOptions(_ member: Int) -> PaperDollOptions { paperDollOptionsByName[paperDollKey(member)] ?? PaperDollOptions() }

    func setPaperDollOptions(_ options: PaperDollOptions, member: Int) { paperDollOptionsByName[paperDollKey(member)] = options }

    @ObservationIgnored private var paperDollCache: [Int: (generation: Int, options: PaperDollOptions, image: RGBAImage?)] = [:]

    /// The member drawn as on the inventory screen (nil without a paper doll for its animation).
    func paperDoll(_ member: Int) -> RGBAImage? {
        _ = editGeneration // observed even when cached
        let options = paperDollOptions(member)
        if let cached = paperDollCache[member], cached.generation == editGeneration, cached.options == options { return cached.image }
        let image = text.flatMap { text in creature(member)?.paperDoll(text: text, options: options) }
        paperDollCache[member] = (editGeneration, options, image)
        return image
    }

    /// Which equipment layers the member's paper doll has (for the tick boxes).
    func paperDollLayerKinds(_ member: Int, _ appearance: Appearance? = nil) -> Set<PaperDollLayer.Kind> {
        guard let text, var cre = creature(member) else { return [] }
        if let appearance {
            cre.header.colors = appearance.colors
            cre.header.animationID = appearance.animationID
        }
        guard let layers = cre.paperDollLayers(text: text) else { return [] }
        var kinds = Set(layers.map(\.kind))
        if layers.contains(where: { $0.unarmored != nil }) { kinds.insert(.armor) }
        return kinds
    }

    // MARK: Appearance

    /// What the Appearance sheet edits (CRE header fields).
    struct Appearance: Equatable {
        var colors: [UInt8]
        var animationID: UInt32
        var smallPortrait: String
        var largePortrait: String
        var biography: StrRef
        /// The biography's text when it's one of the save's own strings (written here or at
        /// character creation); nil for a game string, or an own strref the save has no text for.
        var ownBiography: String?
        /// The voice set's stem (empty: none chosen).
        var voice: String
    }

    /// Strrefs from 0xF00000 up are the save's own strings (`DEFAULT.TOH`).
    static func isOwnString(_ strref: StrRef) -> Bool { strref >= 0xF0_0000 && strref < 0xFF00_0000 }

    private func appearance(header: CREHeader, npc: GAMNPC, strings: TOH) -> Appearance {
        let bio = header.strref(CRE.biographySlot)
        return Appearance(colors: header.colors, animationID: header.animationID, smallPortrait: header.smallPortrait.name,
                          largePortrait: header.largePortrait.name, biography: bio,
                          ownBiography: Self.isOwnString(bio) ? strings.string(bio) : nil, voice: npc.voiceSet)
    }

    func appearance(_ member: Int) -> Appearance? {
        guard let header = header(member), let npc = editedGAM?.party[safe: member]?.npc else { return nil }
        return appearance(header: header, npc: npc, strings: overrides)
    }

    func savedAppearance(_ member: Int) -> Appearance? {
        guard let header = savedCreature(member)?.header, let npc = save?.gam.party[safe: member]?.npc else { return nil }
        return appearance(header: header, npc: npc, strings: savedOverrides)
    }

    func isAppearanceEdited(_ member: Int) -> Bool {
        guard let now = appearance(member), let saved = savedAppearance(member) else { return false }
        return now != saved
    }

    /// Applies an appearance. A male or female animation also sets the sex to match, as choosing
    /// the sex on the Overview switches the body. A new voice also sets its sound strrefs; a
    /// biography of your own goes into the save's strings under the character's own strref.
    func setAppearance(_ appearance: Appearance, member: Int) {
        guard let current = self.appearance(member), current != appearance, var gam = editedGAM else { return }
        let sex = appearance.animationID != current.animationID ? text?.animationGender(Int(appearance.animationID)) : nil
        let voiceSlots = appearance.voice != current.voice ? text?.voiceSlots(appearance.voice) ?? [:] : [:]
        var strings = overrides
        var biography = appearance.biography
        if let own = appearance.ownBiography {
            // The character's own strref unless another creature shares it (one the save has no
            // text for, showing the game's default biography, is still the character's); else a
            // new one.
            let others = (gam.party.indices.filter { $0 != member }.map { gam.party[$0] } + gam.nonParty)
                .compactMap { $0.creature.cre?.header.strref(CRE.biographySlot) }
            if !Self.isOwnString(biography) || others.contains(biography) {
                biography = strings.newCustomStrref(avoiding: Set(others + [current.biography]))
            }
            strings.setString(own, for: biography)
        }
        try? gam.updateCreature(partyIndex: member) { header in
            if let sex { header.editableGender = UInt8(sex) }
            header.colors = appearance.colors
            header.animationID = appearance.animationID
            header.smallPortrait = ResRef(appearance.smallPortrait)
            header.largePortrait = ResRef(appearance.largePortrait)
            header.setStrref(CRE.biographySlot, biography)
            for (slot, strref) in voiceSlots where slot != CRE.biographySlot { header.setStrref(slot, strref) }
        }
        if appearance.voice != current.voice { gam.party[member].npc.voiceSet = appearance.voice }
        // Strings added here go again when no creature points at them, or when this character's
        // biography is no longer its own text.
        // Strings in use: biographies, and renamed NPCs' names (kept in the same strings).
        let used = Set((gam.party + gam.nonParty).compactMap { $0.creature.cre?.header.strref(CRE.biographySlot) })
            .union(gam.party.indices.flatMap { gam.nameStrrefs(partyIndex: $0) })
        for entry in strings.entries where savedOverrides.string(entry.strref) == nil
            && (!used.contains(entry.strref) || (appearance.ownBiography == nil && entry.strref == biography)) {
            strings.removeString(entry.strref)
        }
        editedGAM = gam
        overrides = strings
        rebuildParty(member)
        details[member] = CharacterDetails(character: gam.party[member], text: text, overrides: overrides)
    }

    /// The voices the game offers (none for PST:EE), with the player's own `sounds` folder.
    var voiceChoices: [VoiceSet] {
        guard let text else { return [] }
        let documents = save?.documentsFolder
        if let cached = voiceChoicesCache, cached.documents == documents, cached.game == text.game { return cached.voices }
        let voices = text.voiceSets(folders: text.soundFolders(documents: documents))
        voiceChoicesCache = (text.game, documents, voices)
        return voices
    }

    @ObservationIgnored private var voiceChoicesCache: (game: GameID, documents: URL?, voices: [VoiceSet])?

    /// The paper doll as it would look with another appearance (nothing is changed).
    func paperDollPreview(_ member: Int, _ appearance: Appearance) -> RGBAImage? {
        guard let text, var cre = creature(member) else { return nil }
        // The sheet asks several times per redraw (picture, export button): the last one is kept.
        let options = paperDollOptions(member)
        let key = PreviewKey(member: member, generation: revision(of: member), colors: appearance.colors,
                             animationID: appearance.animationID, options: options)
        if let cached = previewCache, cached.key == key { return cached.image }
        cre.header.colors = appearance.colors
        cre.header.animationID = appearance.animationID
        let image = cre.paperDoll(text: text, options: options)
        previewCache = (key, image)
        return image
    }

    private struct PreviewKey: Equatable {
        let member: Int, generation: Int, colors: [UInt8], animationID: UInt32, options: PaperDollOptions
    }
    @ObservationIgnored private var previewCache: (key: PreviewKey, image: RGBAImage?)?

    // MARK: In world

    private struct WorldKey: Hashable {
        let member: Int, generation: Int, options: PaperDollOptions, colors: [UInt8], animationID: UInt32
        let action: WorldAction?, direction: WorldDirection?
    }

    /// An action's frames, ready to draw.
    struct WorldFrames: @unchecked Sendable {
        let animation: WorldAnimation
        let images: [CGImage]
    }

    @ObservationIgnored private var worldActionCache: [WorldKey: [WorldAction]] = [:]
    @ObservationIgnored private var worldCache: [WorldKey: WorldFrames?] = [:]

    /// The member's creature, with another appearance's colours and animation if given.
    private func creature(_ member: Int, _ appearance: Appearance?) -> CRE? {
        guard var cre = creature(member) else { return nil }
        if let appearance {
            cre.header.colors = appearance.colors
            cre.header.animationID = appearance.animationID
        }
        return cre
    }

    /// The actions the member's animation has files for (empty when it can't be shown in the world).
    func worldActions(_ member: Int, _ appearance: Appearance? = nil) -> [WorldAction] {
        _ = editGeneration
        guard let text, let cre = creature(member, appearance) else { return [] }
        let key = WorldKey(member: member, generation: revision(of: member), options: PaperDollOptions(), colors: [],
                           animationID: cre.header.animationID, action: nil, direction: nil)
        if let cached = worldActionCache[key] { return cached }
        if worldActionCache.count > 32 { worldActionCache.removeAll() }
        let actions = cre.worldActions(text: text)
        worldActionCache[key] = actions
        return actions
    }

    /// An action's frames facing a direction, as the game map draws the member; drawn off the
    /// main thread the first time, then kept.
    func worldFrames(_ member: Int, _ appearance: Appearance?, action: WorldAction, direction: WorldDirection) async -> WorldFrames? {
        guard let text, let cre = creature(member, appearance) else { return nil }
        let options = paperDollOptions(member)
        let key = WorldKey(member: member, generation: revision(of: member), options: options, colors: cre.header.colors,
                           animationID: cre.header.animationID, action: action, direction: direction)
        if let cached = worldCache[key] { return cached }
        let frames = await Task.detached(priority: .userInitiated) { () -> WorldFrames? in
            guard let animation = cre.worldAnimation(text: text, action: action, direction: direction, options: options) else { return nil }
            let images = animation.frames.compactMap(ImageCache.cgImage)
            return images.count == animation.frames.count ? WorldFrames(animation: animation, images: images) : nil
        }.value
        if worldCache.count > 64 { worldCache.removeAll() }
        worldCache[key] = frames
        return frames
    }

    /// A biography's text (the save's own text first).
    func biographyText(_ strref: StrRef) -> String? {
        text?.biography(strref, overrides: overrides) ?? overrides.string(strref)
    }

    /// The game's animations (`ANIMATE.IDS`), each with whether it has an inventory image.
    struct AnimationChoice: Identifiable, Hashable {
        let id: UInt32
        let name: String
        let hasPaperDoll: Bool
    }

    @ObservationIgnored private var animationChoiceLists: [GameID: [AnimationChoice]] = [:]

    var animationChoices: [AnimationChoice] {
        guard let game, let text else { return [] }
        if let cached = animationChoiceLists[game] { return cached }
        var seen: Set<UInt32> = []
        let list = text.idsEntries("ANIMATE").compactMap { entry -> AnimationChoice? in
            let id = UInt32(truncatingIfNeeded: entry.value)
            guard seen.insert(id).inserted else { return nil }
            return AnimationChoice(id: id, name: GameText.readable(entry.symbol), hasPaperDoll: text.paperDollInfo(animationID: id) != nil)
        }
        animationChoiceLists[game] = list
        return list
    }

    /// A portrait to choose: the large and small names it sets.
    struct PortraitChoice: Identifiable, Hashable {
        var id: String { large }
        let large: String
        let small: String
    }

    /// The game's portraits (a large BMP ending in L with its medium one ending in M) and the
    /// Documents `portraits` folder's BMPs: pairs by the same letters, and a file without a size
    /// letter (`hood.bmp`) as itself for both sizes.
    func portraitChoices(settings: AppSettings) -> [PortraitChoice] {
        guard let game, let text else { return [] }
        var choices = text.portraitStems().map { PortraitChoice(large: $0 + "L", small: $0 + "M") }
        if let folder = settings.documentsFolder(for: game)?.appendingPathComponent("portraits"),
           let files = try? FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let names = Set(files.filter { $0.lowercased().hasSuffix(".bmp") }.map { String($0.dropLast(4)).uppercased() })
            for name in names.sorted() where name.count <= 8 {
                let stem = String(name.dropLast())
                switch name.last {
                case "L": choices.append(PortraitChoice(large: name, small: names.contains(stem + "M") ? stem + "M" : name))
                case "M", "S": if !names.contains(stem + "L") { choices.append(PortraitChoice(large: name, small: name)) }
                default: choices.append(PortraitChoice(large: name, small: name))
                }
            }
        }
        var seen: Set<String> = []
        return choices.filter { seen.insert($0.large).inserted }
    }

    /// One colour's 12-shade gradient as a 12×1 image (nil without game data).
    func gradient(_ color: Int) -> CGImage? {
        guard let gradients = text?.colorGradients(), color < gradients.height else { return nil }
        let row = Array(gradients.pixels[color * gradients.width * 4 ..< (color + 1) * gradients.width * 4])
        return ImageCache.cgImage(RGBAImage(width: gradients.width, height: 1, pixels: row))
    }

    /// How many colour gradients the game has.
    var gradientCount: Int { text?.colorGradients()?.height ?? 0 }

    // MARK: Variables and journal

    /// Applies a GLOBAL variable or journal edit; returns why not, if it can't be made.
    @discardableResult
    private func editSave(_ change: (inout GAM) throws -> Void) -> String? {
        guard var gam = editedGAM else { return nil }
        do { try change(&gam) } catch { return error.localizedDescription }
        editedGAM = gam
        saveDetails = SaveDetails(gam: gam, text: text, overrides: overrides)
        return nil
    }

    func setVariable(_ name: String, _ value: Int) {
        guard editedGAM?.globalIndex(name).flatMap({ editedGAM?.globals[$0].intValue }) != Int32(clamping: value) else { return }
        editSave { try $0.setGlobal(name, Int32(clamping: value)) }
    }

    func addVariable(_ name: String, _ value: Int) -> String? {
        editSave { try $0.addGlobal(name, Int32(clamping: value)) }
    }

    func removeVariables(_ names: Set<String>) {
        editSave { gam in names.forEach { gam.removeGlobal($0) } }
    }

    /// Which variables are new or changed, how many saved ones are gone, and whether anything
    /// differs: worked out once per edit (a late-game save has thousands of variables, and the
    /// table asks for every row on each redraw).
    private struct VariableChanges {
        var edited: Set<String> = []
        var removed = 0
        var any = false
    }

    @ObservationIgnored private var variableChangesCache: (generation: Int, value: VariableChanges) = (-1, VariableChanges())

    private var variableChanges: VariableChanges {
        _ = editGeneration // observed even when cached
        if variableChangesCache.generation == editGeneration { return variableChangesCache.value }
        var changes = VariableChanges()
        let edited = editedGAM?.globals ?? [], saved = save?.gam.globals ?? []
        let savedValues = Dictionary(saved.map { ($0.name.uppercased(), $0.intValue) }, uniquingKeysWith: { a, _ in a })
        let editedNames = Set(edited.map { $0.name.uppercased() })
        for variable in edited where savedValues[variable.name.uppercased()] != variable.intValue {
            changes.edited.insert(variable.name.uppercased())
        }
        changes.removed = savedValues.keys.filter { !editedNames.contains($0) }.count
        changes.any = !changes.edited.isEmpty || changes.removed > 0 || edited != saved
        variableChangesCache = (editGeneration, changes)
        return changes
    }

    /// New, or a value other than the saved one.
    func isVariableEdited(_ name: String) -> Bool { variableChanges.edited.contains(name.uppercased()) }

    /// Saved variables no longer there.
    var removedVariableCount: Int { variableChanges.removed }

    var areVariablesEdited: Bool { variableChanges.any }

    /// The chapters the game's journal shows, from its UI code (`UI.MENU` and the patch BIF's
    /// `chapterText`/`incrChapter`): BG2:EE names chapters 1–11 (`chapterStrrefs`; 0 is only for
    /// Black Pits); BG:EE (with SoD) and IWD:EE name chapter n with string 16202 + n below 8 and
    /// 70004 + n from 8, which in BG:EE are "Prologue"…"Chapter Thirteen" and in IWD:EE stop at
    /// "Chapter Seven". PST:EE has none ("no chapters in planescape": every entry shows).
    var journalChapters: ClosedRange<Int>? {
        switch game {
        case .bg2ee: 1 ... 11
        case .bgee: 0 ... 13
        case .iwdee: 0 ... 7
        case .pstee: nil
        case nil: 0 ... 255
        }
    }

    /// Chapters whose entries differ from the save's (added, removed or changed).
    var journalEditedChapters: Set<Int> {
        if let cached = journalCache.chapters, journalCache.generation == editGeneration { return cached }
        let chapters = computeJournalEditedChapters()
        journalCache = (editGeneration, chapters, journalCache.generation == editGeneration ? journalCache.changes : nil)
        return chapters
    }

    /// The journal's change markers, worked out once per edit (the sidebar and list ask often).
    @ObservationIgnored private var journalCache: (generation: Int, chapters: Set<Int>?, changes: (changed: Set<Int>, removed: Int)?) = (-1, nil, nil)

    private func computeJournalEditedChapters() -> Set<Int> {
        let edited = editedGAM?.journal ?? [], saved = save?.gam.journal ?? []
        let chapters = Set(edited.map(\.chapter)).union(saved.map(\.chapter))
        return Set(chapters.filter { chapter in
            Dictionary(grouping: edited.filter { $0.chapter == chapter }.map(Self.journalKey), by: { $0 }).mapValues(\.count)
                != Dictionary(grouping: saved.filter { $0.chapter == chapter }.map(Self.journalKey), by: { $0 }).mapValues(\.count)
        }.map(Int.init))
    }

    func updateJournalEntry(_ index: Int, chapter: Int, kind: SaveDetails.JournalKind, time: UInt32) -> String? {
        editSave { try $0.updateJournal(at: index, chapter: UInt8(clamping: chapter), kind: kind, time: time) }
    }

    func removeJournalEntries(_ indices: Set<Int>) {
        editSave { try $0.removeJournal(at: Array(indices)) }
    }

    func addJournalEntry(strref: StrRef, chapter: Int, kind: SaveDetails.JournalKind, time: UInt32) {
        editSave { $0.addJournal(strref: strref, chapter: UInt8(clamping: chapter), kind: kind, time: time) }
    }

    /// Now, in journal ticks (game time × 15).
    var journalTimeNow: UInt32 { (editedGAM?.header.gameTime ?? 0) &* 15 }

    /// Journal entries with no identical saved entry (added or changed), by position, and how
    /// many saved entries are gone; matched as effects are, so order doesn't count.
    var journalChanges: (changed: Set<Int>, removed: Int) {
        if let cached = journalCache.changes, journalCache.generation == editGeneration { return cached }
        let changes = computeJournalChanges()
        journalCache = (editGeneration, journalCache.generation == editGeneration ? journalCache.chapters : nil, changes)
        return changes
    }

    private func computeJournalChanges() -> (changed: Set<Int>, removed: Int) {
        let edited = editedGAM?.journal ?? [], saved = save?.gam.journal ?? []
        var unmatched: [String: Int] = [:]
        for entry in saved { unmatched[Self.journalKey(entry), default: 0] += 1 }
        var changed: Set<Int> = []
        for (index, entry) in edited.enumerated() {
            if let count = unmatched[Self.journalKey(entry)], count > 0 { unmatched[Self.journalKey(entry)] = count - 1 } else { changed.insert(index) }
        }
        return (changed, max(0, unmatched.values.reduce(0, +) - changed.count))
    }

    var isJournalEdited: Bool { editedGAM?.journal != save?.gam.journal }

    /// A journal entry's fields, for matching edited entries with saved ones.
    private static func journalKey(_ e: JournalEntry) -> String {
        "\(e.text)/\(e.time)/\(e.chapter)/\(e.readBy)/\(e.section)/\(e.location)"
    }

    /// Game strings containing the text, searched off the main thread; cancelling the calling
    /// task (a newer search) stops it.
    func searchGameText(_ query: String) async -> [(strref: StrRef, text: String)] {
        guard let text else { return [] }
        return await Self.search(text, query)
    }

    nonisolated private static func search(_ text: GameText, _ query: String) async -> [(strref: StrRef, text: String)] {
        text.searchStrings(query)
    }

    // MARK: Editing items

    /// A party member's creature with the edits, and as saved.
    func creature(_ member: Int) -> CRE? { editedGAM?.party[safe: member]?.creature.cre }
    func savedCreature(_ member: Int) -> CRE? { save?.gam.party[safe: member]?.creature.cre }

    /// The game's item list for the picker; loads it the first time (it reads every ITM).
    func itemCatalog() async -> [ItemInfo] {
        guard let game, let text else { return [] }
        if let cached = itemCatalogs[game] { return cached }
        let key = catalogTextKeys[game]
        let catalog = await Task.detached { text.itemCatalog() }.value
        // Another save, game or language by now: not this one's.
        guard self.game == game, catalogTextKeys[game] == key else { return catalog }
        itemCatalogs[game] = catalog
        for item in catalog { itemInfoCache[item.resref] = item }
        return catalog
    }

    /// What the game says about an item (cached), or nil without game data.
    func itemInfo(_ resref: String) -> ItemInfo? {
        let key = resref.uppercased()
        if let cached = itemInfoCache[key] { return cached }
        guard let info = text?.itemInfo(key) else { return nil }
        itemInfoCache[key] = info
        return info
    }

    /// Whether an item may go in a party member's slot (replacing what's there).
    func slotFit(_ item: ItemInfo, member: Int, slot: Int) -> SlotFit {
        guard let game else { return .refused(String(localized: "Choose which game this save is from first.")) }
        let occupant = creature(member)?.item(inSlot: slot).flatMap { itemInfo($0.resource.name)?.type }
        return SlotRules.check(item, slot: slot, layout: text?.inventoryLayout ?? .standard, game: game, occupantType: occupant)
    }

    /// Puts a new item from the game in a slot: quantity 1 or full charges, identified.
    func putItem(_ info: ItemInfo, member: Int, slot: Int) {
        let charges = info.startingCharges
        editItems(member) {
            try $0.setItem(CREItem(resource: ResRef(info.resref), charges1: charges[0], charges2: charges[1],
                                   charges3: charges[2], flags: 0x1), inSlot: slot)
        }
    }

    func setItem(_ item: CREItem, member: Int, slot: Int) {
        editItems(member) { try $0.setItem(item, inSlot: slot) }
    }

    func removeItem(member: Int, slot: Int) {
        editItems(member) { try $0.removeItem(fromSlot: slot) }
    }

    /// Changes one of an item's charges (0–2) or, for stackables, its quantity (charge 0).
    func setCharges(_ value: Int, charge: Int, member: Int, slot: Int) {
        guard var item = creature(member)?.item(inSlot: slot) else { return }
        let clamped = UInt16(clamping: value)
        switch charge {
        case 0: item.charges1 = clamped
        case 1: item.charges2 = clamped
        default: item.charges3 = clamped
        }
        guard item != creature(member)?.item(inSlot: slot) else { return }
        setItem(item, member: member, slot: slot)
    }

    func setItemFlag(_ flag: WritableKeyPath<CREItem, Bool>, _ on: Bool, member: Int, slot: Int) {
        guard var item = creature(member)?.item(inSlot: slot), item[keyPath: flag] != on else { return }
        item[keyPath: flag] = on
        setItem(item, member: member, slot: slot)
    }

    /// What the slot holds, or its part in a fight (selected, launcher, off-hand), differs.
    func isSlotEdited(member: Int, slot: Int) -> Bool {
        let now = creature(member), saved = savedCreature(member)
        if now?.item(inSlot: slot) != saved?.item(inSlot: slot) { return true }
        return weaponRoles(member, saved: false)[slot] != weaponRoles(member, saved: true)[slot]
    }

    /// Each member's slots' parts in a fight, as edited (dropped with the member's other values)
    /// and as saved (for the open save and game text).
    @ObservationIgnored private var weaponRolesCache: [Int: [Int: String]] = [:]
    @ObservationIgnored private var savedWeaponRolesCache: [Int: [Int: String]] = [:]

    /// Each slot's part in a fight, edited or as saved (worked out once: it reads items).
    private func weaponRoles(_ member: Int, saved: Bool) -> [Int: String] {
        if let cached = saved ? savedWeaponRolesCache[member] : weaponRolesCache[member] { return cached }
        let roles = text.flatMap { text in (saved ? savedCreature(member) : creature(member))?.weaponRoles(text: text) } ?? [:]
        if saved { savedWeaponRolesCache[member] = roles } else { weaponRolesCache[member] = roles }
        return roles
    }

    // MARK: Choosing the weapon

    /// The weapon abilities of a slot's item with their kinds ("Melee", "Ranged", "Launcher").
    func weaponAbilities(member: Int, slot: Int) -> [(index: Int, name: String)] {
        guard let text, let cre = creature(member) else { return [] }
        return cre.weaponAbilities(slot: slot, text: text).map { ability in
            (ability.index, ability.type == 1 ? String(localized: "Melee") : ability.type == 2 ? String(localized: "Ranged") : String(localized: "Launcher"))
        }
    }

    /// Why the slot can't be what the character fights with, or nil if it can.
    func weaponSelectionProblem(member: Int, slot: Int, ability: Int = 0) -> String? {
        guard let text, var cre = creature(member) else { return String(localized: "No game data.") }
        do { try cre.selectWeapon(slot: slot, ability: ability, text: text) } catch { return error.localizedDescription }
        return nil
    }

    func selectWeapon(member: Int, slot: Int, ability: Int = 0) -> String? {
        guard let text else { return nil }
        return editSpells(member, restoringOrder: false) { try $0.selectWeapon(slot: slot, ability: ability, text: text) }
    }

    func fightUnarmed(member: Int) {
        _ = editSpells(member, restoringOrder: false) { $0.selectFist() }
    }

    private func editItems(_ member: Int, _ change: (inout CRE) throws -> Void) {
        guard var gam = editedGAM else { return }
        do {
            try gam.editCreature(partyIndex: member) { cre in
                try change(&cre)
                // A weapon replaced or removed: the selection follows, as the engine keeps it.
                if let text { cre.keepSelectionValid(text: text) }
            }
        } catch {
            return
        }
        editedGAM = gam
        rebuildParty(member)
        details[member] = CharacterDetails(character: gam.party[member], text: text, overrides: overrides)
    }

    // MARK: Editing spells

    /// The game's spells for the picker; loads them the first time (it reads every SPL).
    func spellCatalog() async -> [SpellInfo] {
        guard let game, let text else { return [] }
        if let cached = spellCatalogs[game] { return cached }
        let key = catalogTextKeys[game]
        let catalog = await Task.detached { text.spellCatalog() }.value
        guard self.game == game, catalogTextKeys[game] == key else { return catalog }
        spellCatalogs[game] = catalog
        for spell in catalog { spellInfoCache[spell.resref] = spell }
        return catalog
    }

    /// What the game says about an item or spell (the info popovers), or nil. Placeholders are
    /// filled in for the selected character, as the game does for the one whose screen is open.
    func itemDescription(_ resref: String, identified: Bool) -> String? {
        text?.itemDescription(resref, identified: identified, overrides: overrides, tokens: textTokens)
    }

    /// A party member as the usability check sees them (cached); nil for PST:EE.
    func itemUser(_ member: Int) -> ItemUser? {
        if let cached = itemUsers[member] { return cached }
        guard let cre = creature(member), let name = party[safe: member]?.name,
              let user = text?.itemUser(cre, name: name) else { return nil }
        itemUsers[member] = user
        return user
    }

    /// Whether a party member can use an item, and why not; nil when EEditor can't tell.
    func itemUsability(_ resref: String, member: Int) -> ItemUsability? {
        guard let user = itemUser(member), let info = itemInfo(resref) else { return nil }
        return text?.usability(of: info, for: user)
    }

    /// Who can't use an item, from its usability flags (the info popovers), or nil.
    func itemRestrictions(_ resref: String) -> ItemRestrictions? {
        text?.itemRestrictions(resref)
    }

    func spellDescription(_ resref: String) -> String? {
        text?.spellDescription(resref, overrides: overrides, tokens: textTokens)
    }

    private var textTokens: TextTokens {
        TextTokens(gender: selectedMember.flatMap { header($0)?.gender }, protagonist: party.first?.name)
    }

    func spellInfo(_ resref: String) -> SpellInfo? {
        let key = resref.uppercased()
        if let cached = spellInfoCache[key] { return cached }
        guard let info = text?.spellInfo(key) else { return nil }
        spellInfoCache[key] = info
        return info
    }

    /// The spellbook type (0 priest, 1 wizard) a party member casts spontaneously, if any.
    func spontaneousType(_ member: Int) -> UInt16? {
        guard let header = header(member) else { return nil }
        return CharacterDetails.spontaneousSpellType(classID: header.classID, text: text).map { UInt16($0.rawValue) }
    }

    /// The innate abilities a party member's class can take as HLAs (nil without an HLA table).
    func highLevelAbilities(_ member: Int) -> [String]? {
        guard let header = header(member) else { return nil }
        return text?.highLevelAbilities(classID: header.classID, kit: header.kit)
    }

    /// The member's class HLA table, innate and passive entries (nil without one).
    func highLevelAbilityTable(_ member: Int) -> [GameText.HighLevelAbility]? {
        guard let header = header(member) else { return nil }
        return text?.highLevelAbilityTable(classID: header.classID, kit: header.kit)
    }

    /// Takes an HLA once more; returns why not, if it can't be.
    func addHighLevelAbility(_ hla: GameText.HighLevelAbility, member: Int) -> String? {
        guard let header = header(member), let gam = editedGAM else { return nil }
        let spell = try? text?.resources.spell(hla.resref)
        // The level the HLA table goes with: a dual-class character's new class, else the highest.
        var level = header.levels.map(Int.init).max() ?? 0
        if case let .dualClass(newClass, _, _) = experienceShare(member),
           let parts = text?.symbol("CLASS", Int(header.classID))?.uppercased().split(separator: "_"),
           let index = parts.firstIndex(of: Substring(newClass.uppercased())), header.levels.indices.contains(index) {
            level = Int(header.levels[index])
        }
        let ticks = gam.header.gameTime &* 15
        return editSpells(member) { try $0.addHighLevelAbility(hla, spell: spell, casterLevel: level, gameTime: ticks) }
    }

    /// Whether an HLA (or, with nil, any) has been taken more or fewer times than saved.
    func isHighLevelAbilityEdited(_ resref: String?, member: Int) -> Bool {
        let now = creature(member)?.highLevelAbilityPicks ?? [:], before = savedCreature(member)?.highLevelAbilityPicks ?? [:]
        return resref.map { now[$0] != before[$0] } ?? (now != before)
    }

    /// Gives back one pick of an HLA; returns why not, if it can't be.
    func removeHighLevelAbility(_ resref: String, member: Int) -> String? {
        let hla = highLevelAbilityTable(member)?.first { $0.resref.uppercased() == resref.uppercased() }
            ?? GameText.HighLevelAbility(resref: resref, isPassive: !(creature(member)?.knownSpells.contains { $0.resource.matches(ResRef(resref)) } ?? false))
        let spell = hla.isPassive ? try? text?.resources.spell(resref) : nil
        return editSpells(member) { try $0.removeHighLevelAbility(hla, spell: spell) }
    }

    func addKnownSpell(_ resref: String, member: Int, level: Int, type: UInt16) -> String? {
        let spontaneous = spontaneousType(member) == type
        let copies = spontaneous ? castsPerDay(member: member, level: level, type: type) : nil
        return editSpells(member) { try $0.addKnownSpell(ResRef(resref), level: level, type: type, spontaneous: spontaneous, copies: copies) }
    }

    /// A spontaneous level's casts per day as the game counts them (stored slots plus items).
    private func castsPerDay(member: Int, level: Int, type: UInt16) -> Int? {
        details[member]?.memorization.first { $0.isSpontaneous && $0.type.rawValue == Int(type) && $0.level == level + 1 }?.totalSlots
    }

    func removeKnownSpell(_ resref: String, member: Int, level: Int, type: UInt16) -> String? {
        editSpells(member) { cre in
            guard let index = cre.knownSpells.firstIndex(where: {
                $0.resource.name == resref && Int($0.level) == level && $0.type == type
            }) else { return }
            try cre.removeKnownSpell(at: index)
        }
    }

    func memorize(_ resref: String, member: Int, level: Int, type: UInt16) -> String? {
        // Slots the game adds at runtime (Wisdom, items), on top of the stored ones.
        let extra = details[member]?.memorization.first { $0.type.rawValue == Int(type) && $0.level == level + 1 }
            .map { $0.totalSlots - max($0.slots, $0.slotsAfterEffects) } ?? 0
        return editSpells(member) { try $0.memorize(ResRef(resref), level: level, type: type, extraSlots: max(extra, 0)) }
    }

    func forget(member: Int, memorizedIndex: Int) -> String? {
        editSpells(member) { try $0.forget(memorizedIndex: memorizedIndex) }
    }

    func replaceMemorized(member: Int, memorizedIndex: Int, with resref: String) -> String? {
        editSpells(member) { try $0.replaceMemorized(at: memorizedIndex, with: ResRef(resref)) }
    }

    func setReady(_ ready: Bool, member: Int, memorizedIndex: Int) -> String? {
        editSpells(member) { try $0.setReady(ready, memorizedIndex: memorizedIndex) }
    }

    func setCastsLeft(_ castsLeft: Int, member: Int, level: Int, type: UInt16) -> String? {
        let copies = castsPerDay(member: member, level: level, type: type)
        return editSpells(member) { try $0.setCastsLeft(castsLeft, level: level, type: type, copies: copies) }
    }

    /// Every spent spell, cast and innate use restored, HP at maximum, no fatigue or
    /// intoxication, for one party member. Not "rest": no time passes and effects stay as they are.
    func healAndRefill(member: Int) {
        // Spontaneous levels get every cast per day, items' extra casts included, as resting does.
        var copies: [Int: Int] = [:]
        for level in details[member]?.memorization ?? [] where level.isSpontaneous {
            if let row = creature(member)?.memorizationRow(level: level.level - 1, type: UInt16(level.type.rawValue)) {
                copies[row] = level.totalSlots
            }
        }
        _ = editSpells(member) { $0.healAndRefill(spontaneousCopies: copies) }
    }

    func healAndRefillParty() {
        for member in party.indices where creature(member) != nil { healAndRefill(member: member) }
    }

    /// The party in the order the game shows it (by party order, not storage order).
    var displayedParty: [PartyMemberSummary] {
        guard let order = editedGAM?.partyDisplayOrder, order.count == party.count else { return party }
        return order.map { party[$0] }
    }

    /// The save's own small portrait of a member: PORTRT0… follow the displayed order.
    func savePortrait(_ member: Int) -> URL? {
        let position = editedGAM?.partyDisplayOrder.firstIndex(of: member) ?? member
        return save?.portraitURLs[safe: position]
    }

    /// The selected party member, if a character (not the journal or variables) is selected.
    var selectedMember: Int? {
        if case let .member(index) = selection, creature(index) != nil { return index }
        return nil
    }

    /// Whether a spell level's known or memorized spells differ from the save. Order doesn't
    /// count: a spell removed and added back is unchanged.
    func isSpellLevelEdited(member: Int, level: Int, type: UInt16) -> Bool {
        guard let edited = creature(member), let saved = savedCreature(member) else { return false }
        func known(_ cre: CRE) -> [String] {
            cre.knownSpells.filter { Int($0.level) == level && $0.type == type }.map(\.resource.name).sorted()
        }
        func memorized(_ cre: CRE) -> [String] {
            (cre.memorizationRow(level: level, type: type).map { Array(cre.memorized(row: $0)) } ?? [])
                .map { "\($0.resource.name)/\($0.flags)" }.sorted()
        }
        return known(edited) != known(saved) || memorized(edited) != memorized(saved)
    }

    /// Whether a level's slot count (as the game counts it) differs from the save's, e.g. after a
    /// Wisdom edit or putting on a ring that adds slots.
    func isSlotCountEdited(member: Int, level: Int, type: CharacterDetails.SpellType) -> Bool {
        guard let edited = details[member]?.memorization.first(where: { $0.type == type && $0.level == level }) else { return false }
        return savedSlotTotals(member)["\(type.rawValue)-\(level)"] != edited.totalSlots
    }

    /// The save's slot totals for a member by "type-level", worked out once (it reads worn items).
    private func savedSlotTotals(_ member: Int) -> [String: Int] {
        if let cached = savedSlotTotalsCache[member] { return cached }
        guard let character = save?.gam.party[safe: member] else { return [:] }
        let totals = Dictionary(CharacterDetails(character: character, text: text, overrides: overrides).memorization
            .map { ("\($0.type.rawValue)-\($0.level)", $0.totalSlots) }, uniquingKeysWith: { a, _ in a })
        savedSlotTotalsCache[member] = totals
        return totals
    }

    /// Whether a spontaneous level's casts left differ from the save.
    func isCastsLeftEdited(member: Int, level: Int, type: UInt16) -> Bool {
        guard let edited = creature(member), let saved = savedCreature(member) else { return false }
        func castsLeft(_ cre: CRE) -> Int? { cre.memorizationRow(level: level, type: type).flatMap { cre.readyPerSpell(row: $0) } }
        return castsLeft(edited) != castsLeft(saved)
    }

    /// Known spells of a level that the save doesn't have (added since), by resref.
    func addedKnownSpells(member: Int, level: Int, type: UInt16) -> Set<String> {
        guard let edited = creature(member), let saved = savedCreature(member) else { return [] }
        func known(_ cre: CRE) -> Set<String> {
            Set(cre.knownSpells.filter { Int($0.level) == level && $0.type == type }.map(\.resource.name))
        }
        return known(edited).subtracting(known(saved))
    }

    /// Positions in a level's memorized run that are new or whose ready/spent state changed:
    /// those with no identical entry (spell and flags) in the save's run, matched in order, so a
    /// removal doesn't mark the rest.
    func editedMemorizedEntries(member: Int, level: Int, type: UInt16) -> Set<Int> {
        guard let edited = creature(member), let saved = savedCreature(member) else { return [] }
        func run(_ cre: CRE) -> [MemorizedSpell] { cre.memorizationRow(level: level, type: type).map { Array(cre.memorized(row: $0)) } ?? [] }
        let (before, after) = (run(saved), run(edited))
        guard before != after else { return [] }
        return Set(after.indices).subtracting(Self.matchedIndices(before, after, by: ==).keys)
    }

    /// Applies a spell edit; returns why not, if it couldn't be made.
    /// With `restoringOrder`, an edit that leaves the creature holding what the save holds, in
    /// another order (an HLA's last pick given back and taken again), puts the saved creature
    /// back, so nothing shows as changed. Effects tab edits keep their order: moving an effect is
    /// deliberate, and the game applies effects in order.
    private func editSpells(_ member: Int, restoringOrder: Bool = true, _ change: (inout CRE) throws -> Void) -> String? {
        guard var gam = editedGAM else { return nil }
        do {
            try gam.editCreature(partyIndex: member, change)
        } catch {
            return error.localizedDescription
        }
        if restoringOrder, let saved = save?.gam.party[safe: member]?.creature, let savedCRE = saved.cre,
           let cre = gam.party[member].creature.cre, cre != savedCRE, cre.hasSameContent(as: savedCRE) {
            gam.party[member].creature = saved
        }
        editedGAM = gam
        rebuildParty(member)
        details[member] = CharacterDetails(character: gam.party[member], text: text, overrides: overrides)
        return nil
    }

    // MARK: Skills and proficiencies

    /// The game's thief skills (PST:EE has its own set).
    var thiefSkills: [(column: String, label: String, field: WritableKeyPath<CREHeader, UInt8>)] {
        text?.thiefSkills ?? []
    }

    /// What the game adds to a stored skill for this member's race and Dexterity.
    func skillBonus(_ column: String, member: Int) -> SkillBonus? {
        guard let header = header(member), let text else { return nil }
        return text.skillBonus(column, race: Int(header.race), dexterity: Int(header.dexterity))
    }

    /// The proficiencies the game lists (read once per game).
    var weaponProficiencies: [WeaponProficiency] {
        guard let game, let text else { return [] }
        if let cached = weaponProficiencyLists[game] { return cached }
        let list = text.weaponProficiencies
        weaponProficiencyLists[game] = list
        return list
    }

    func proficiencies(_ member: Int) -> [Int: ProficiencyStars] { creature(member)?.proficiencies ?? [:] }

    func setProficiency(_ id: Int, _ stars: ProficiencyStars, member: Int) {
        guard proficiencies(member)[id] ?? ProficiencyStars(active: 0) != stars else { return }
        _ = editSpells(member) { $0.setProficiency(id, stars) }
    }

    func isProficiencyEdited(_ id: Int, member: Int) -> Bool {
        let zero = ProficiencyStars(active: 0)
        return (proficiencies(member)[id] ?? zero) != (savedCreature(member)?.proficiencies[id] ?? zero)
    }

    /// Which effects differ from the saved ones (the Effects tab's dots).
    func effectChanges(_ member: Int) -> EffectChanges {
        EffectChanges(edited: creature(member)?.effects ?? [], saved: savedCreature(member)?.effects ?? [])
    }

    // MARK: Editing effects

    /// A new permanent effect with this opcode, in the member's effect format.
    func newEffect(opcode: UInt32, member: Int) -> Effect? { creature(member)?.newEffect(opcode: opcode) }

    /// Inserts effects (after `index`, or at the end); returns why not, if they can't be.
    @discardableResult
    func insertEffects(_ effects: [Effect], member: Int, after index: Int? = nil) -> String? {
        editSpells(member, restoringOrder: false) { try $0.insertEffects(effects, at: index.map { $0 + 1 }) }
    }

    func replaceEffect(at index: Int, with effect: Effect, member: Int) -> String? {
        guard creature(member)?.effects[safe: index] != effect else { return nil }
        return editSpells(member, restoringOrder: false) { try $0.replaceEffect(at: index, with: effect) }
    }

    func removeEffects(_ indices: Set<Int>, member: Int) {
        _ = editSpells(member, restoringOrder: false) { try $0.removeEffects(at: Array(indices)) }
    }

    /// The pasteboard text for these effects.
    func effectClipboardText(_ indices: Set<Int>, member: Int) -> String? {
        guard let game, let effects = creature(member)?.effects else { return nil }
        let chosen = indices.sorted().compactMap { effects[safe: $0] }
        return chosen.isEmpty ? nil : EffectClipboard(game: game.rawValue, effects: chosen).text
    }

    /// Pastes effects after `index` (or at the end); returns why not, if it can't.
    func pasteEffects(_ text: String?, member: Int, after index: Int?) -> String? {
        guard let clip = EffectClipboard(text: text), let effects = clip.decoded else {
            return String(localized: "There are no effects to paste. Copy effects in EEditor first.")
        }
        guard clip.game == game?.rawValue else { return String(localized: "Those effects were copied from another game.") }
        return insertEffects(effects, member: member, after: index)
    }

    /// What the creature's effects and worn items do to each skill and resistance (cached).
    func statModifiers(_ member: Int) -> [CharacterStat: [StatModifier]] {
        _ = editGeneration // observed even when cached
        if let cached = statModifierCache[member] { return cached }
        guard let cre = creature(member), let text else { return [:] }
        let modifiers = cre.statModifiers(text: text)
        statModifierCache[member] = modifiers
        return modifiers
    }

    /// The Overview's abilities, max HP, AC, THAC0 and saves in game (cached).
    func overviewStats(_ member: Int) -> [CharacterStat: StatBreakdown] {
        _ = editGeneration // observed even when cached
        if let cached = overviewStatsCache[member] { return cached }
        guard let cre = creature(member), let text else { return [:] }
        let isOriginalActive = proficiencyLayout(member).isOriginalActive
        let stars = cre.proficiencies
        let stats = cre.overviewStats(text: text, modifiers: statModifiers(member)) {
            (stars[$0] ?? ProficiencyStars(active: 0)).effective(isOriginalActive: isOriginalActive)
        }
        overviewStatsCache[member] = stats
        return stats
    }

    /// The slots of what the character fights with: the selected weapon (and an off-hand one), or
    /// the selected ammunition and its launcher (the Inventory's marks; THAC0 counts them). Cached.
    func weaponUse(_ member: Int) -> [Int: WeaponUse] {
        _ = editGeneration // observed even when cached
        if let cached = weaponUseCache[member] { return cached }
        guard let cre = creature(member), let selected = cre.selectedWeaponSlot else { return [:] }
        var use: [Int: WeaponUse] = [:]
        if selected >= 13 {
            use[selected] = .ammunition
            if let text, let launcher = cre.launcherSlot(text: text) { use[launcher] = .launcher }
        } else {
            use[selected] = .weapon
            if let text, let offHand = cre.offHandSlot(text: text) {
                use[selected] = .mainHand
                use[offHand] = .offHand
            }
        }
        weaponUseCache[member] = use
        return use
    }

    /// How a member's proficiency stars are limited. Dual-class characters get a column per
    /// class (low bits the new class, high bits the original); once the original class is
    /// regained, the stars in effect are the higher of the two and the new class may go up to
    /// the higher maximum. WEAPPROF column names; the kit, if any, is the original class's.
    func proficiencyLayout(_ member: Int) -> ProficiencyLayout {
        guard let header = header(member), let text else { return ProficiencyLayout() }
        let column = text.proficiencyColumn(classID: Int(header.classID), kit: header.kit)
        guard case let .dualClass(newClass, oldClass, oldLevel) = experienceShare(member) else {
            return ProficiencyLayout(columns: [column])
        }
        let parts = (text.symbol("CLASS", Int(header.classID)) ?? "").uppercased().split(separator: "_").map(String.init)
        let newLevel = parts.firstIndex(of: newClass.uppercased()).flatMap { header.levels.indices.contains($0) ? Int(header.levels[$0]) : nil } ?? 0
        let originalColumn = column.flatMap { $0.contains("_") ? nil : $0 } ?? oldClass.uppercased()
        let isOriginalActive = newLevel > oldLevel
        return ProficiencyLayout(dualClass: (newClass, oldClass), isOriginalActive: isOriginalActive,
                                 columns: isOriginalActive ? [newClass.uppercased(), originalColumn] : [newClass.uppercased()],
                                 originalColumns: [originalColumn])
    }

    // MARK: Editing containers

    /// Whether an item is a container whose contents EEditor can show (BG, BG2, IWD:EE stores).
    func isContainer(_ resref: String) -> Bool {
        guard let info = itemInfo(resref), Containers.isContainer(info) else { return false }
        return store(for: resref) != nil
    }

    /// A container's contents with the edits (loaded from the save, else the game, on first use).
    func store(for resref: String) -> STO? {
        let key = resref.uppercased()
        if let edited = editedStores[key] ?? savedStores[key] { return edited }
        // Not the game's copy in place of a SAV that couldn't be read.
        guard unreadableSaveFile?.uppercased().hasSuffix(".SAV") != true else { return nil }
        guard let loaded = try? Containers.store(for: key, sav: savedSAV, resources: text?.resources) else { return nil }
        // Kept unobserved: looking at a container isn't an edit (and views look while drawing).
        savedStores[key] = loaded
        return loaded
    }


    func isStoreEdited(_ resref: String) -> Bool {
        let key = resref.uppercased()
        return editedStores[key].map { $0 != savedStores[key] } ?? false
    }

    /// Whether a container entry was added or changed. Entries are matched against the saved ones
    /// in order (longest common subsequence), so removing one doesn't mark everything after it.
    func isStoreEntryEdited(_ resref: String, index: Int) -> Bool {
        let key = resref.uppercased()
        guard let edited = editedStores[key]?.items, let saved = savedStores[key]?.items else { return false }
        return !Set(Self.matchedIndices(saved, edited, by: ==).keys).contains(index)
    }

    /// Edited index → saved index for entries that match in order (LCS; lists here are small).
    static func matchedIndices<T>(_ saved: [T], _ edited: [T], by same: (T, T) -> Bool) -> [Int: Int] {
        let n = saved.count, m = edited.count
        var lengths = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lengths[i][j] = same(saved[i], edited[j]) ? lengths[i + 1][j + 1] + 1 : max(lengths[i + 1][j], lengths[i][j + 1])
            }
        }
        var result: [Int: Int] = [:]
        var i = 0, j = 0
        while i < n, j < m {
            if same(saved[i], edited[j]) { result[j] = i; i += 1; j += 1 }
            else if lengths[i + 1][j] >= lengths[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return result
    }

    /// How many party members' items are this container (they share one store in the game).
    func containerCount(_ resref: String) -> Int {
        let key = resref.uppercased()
        return (editedGAM?.party ?? []).reduce(0) { total, member in
            total + (member.creature.cre?.items.filter { $0.resource.name.uppercased() == key }.count ?? 0)
        }
    }

    /// Whether an item may go in a container (replacing an entry, if given).
    func containerFit(_ item: ItemInfo, container: String, replacing: Int?) -> SlotFit {
        guard let store = store(for: container) else { return .refused(String(localized: "This container's contents can't be read.")) }
        return store.fit(item, containerName: itemInfo(container)?.name ?? container, replacing: replacing)
    }

    /// Puts a new item from the game in a container: at an entry (replacing it) or added at the end.
    func putItem(_ info: ItemInfo, container: String, at index: Int?) {
        let charges = info.startingCharges
        let item = CREItem(resource: ResRef(info.resref), charges1: charges[0], charges2: charges[1], charges3: charges[2], flags: 0x1)
        setContainerItem(item, container: container, at: index)
    }

    func setContainerItem(_ item: CREItem, container: String, at index: Int?) {
        editStore(container) { store in
            if let index { try store.setItem(item, at: index) } else { store.addItem(item) }
        }
    }

    func removeContainerItem(container: String, at index: Int) {
        editStore(container) { try $0.removeItem(at: index) }
    }

    func setContainerCharges(_ value: Int, charge: Int, container: String, at index: Int) {
        guard var item = store(for: container)?.items[safe: index]?.item else { return }
        let clamped = UInt16(clamping: value)
        switch charge {
        case 0: item.charges1 = clamped
        case 1: item.charges2 = clamped
        default: item.charges3 = clamped
        }
        guard item != store(for: container)?.items[safe: index]?.item else { return }
        setContainerItem(item, container: container, at: index)
    }

    func setContainerStock(_ value: Int, container: String, at index: Int) {
        guard store(for: container)?.items[safe: index]?.stock != UInt32(clamping: value) else { return }
        editStore(container) { try $0.setStock(UInt32(clamping: value), at: index) }
    }

    func setContainerFlag(_ flag: WritableKeyPath<CREItem, Bool>, _ on: Bool, container: String, at index: Int) {
        guard var item = store(for: container)?.items[safe: index]?.item, item[keyPath: flag] != on else { return }
        item[keyPath: flag] = on
        setContainerItem(item, container: container, at: index)
    }

    private func editStore(_ container: String, _ change: (inout STO) throws -> Void) {
        guard var store = store(for: container) else { return }
        do { try change(&store) } catch { return }
        editedStores[container.uppercased()] = store
    }

    /// The SAV to write: the saved one with every changed store and the edited strings set (nil
    /// when nothing changed).
    private func editedSAV() throws -> SAV? {
        let changed = editedStores.filter { savedStores[$0.key] != $0.value }
        guard !changed.isEmpty || overrides != savedOverrides else { return nil }
        if let file = unreadableSaveFile, file.uppercased().hasSuffix(".SAV") || overrides != savedOverrides {
            throw SaveWriteError.wouldLoseData(file)
        }
        var sav = savedSAV ?? SAV()
        for (resref, store) in changed.sorted(by: { $0.key < $1.key }) {
            try sav.setMember(name: Containers.memberName(resref), data: store.serialize())
        }
        if overrides != savedOverrides {
            let name = sav.entries.first { $0.name.uppercased().hasSuffix(".TOH") }?.name ?? "DEFAULT.TOH"
            try sav.setMember(name: name, data: overrides.serialize())
        }
        return sav
    }

    /// The save's `BALDUR.SAV` and own strings, and which of them (if any) couldn't be read.
    nonisolated private static func loadFiles(of save: SaveGame) -> (sav: SAV?, overrides: TOH, unreadable: String?) {
        let sav: SAV?
        do { sav = try save.loadSAV() } catch { return (nil, TOH(), save.savURL?.lastPathComponent ?? "BALDUR.SAV") }
        do { return (sav, try save.loadOverrides(), nil) } catch {
            let name = sav?.entries.first { $0.name.uppercased().hasSuffix(".TOH") }?.name ?? "DEFAULT.TOH"
            return (sav, TOH(), name)
        }
    }

    private func resetStores(sav: SAV?) {
        savedSAV = sav
        savedStores = [:]
        editedStores = [:]
    }

    // MARK: Item clipboard

    /// An item on the pasteboard: JSON marked as EEditor's, with the game it came from.
    private struct ClipboardItem: Codable {
        var eeditor = "item"
        let game: String
        let resref: String
        let expiry: UInt16
        let charges: [UInt16]
        let flags: UInt32

        var item: CREItem {
            let c = charges + Array(repeating: 0, count: max(0, 3 - charges.count))
            return CREItem(resource: ResRef(resref), expiry: expiry, charges1: c[0], charges2: c[1], charges3: c[2], flags: flags)
        }
    }

    /// Why a paste can't be done.
    private struct ClipboardError: Error {
        let message: String
    }

    /// The pasteboard text for a slot's item, or nil if the slot is empty.
    func clipboardText(member: Int, slot: Int) -> String? {
        creature(member)?.item(inSlot: slot).flatMap(clipboardText)
    }

    /// The pasteboard text for a container entry's item.
    func clipboardText(container: String, at index: Int) -> String? {
        store(for: container)?.items[safe: index].flatMap { clipboardText($0.item) }
    }

    private func clipboardText(_ item: CREItem) -> String? {
        guard let game else { return nil }
        let clip = ClipboardItem(game: game.rawValue, resref: item.resource.name, expiry: item.expiry,
                                 charges: [item.charges1, item.charges2, item.charges3], flags: item.flags)
        return (try? JSONEncoder().encode(clip)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Pastes into a container entry (replacing it) or at its end; returns why not, if it can't.
    func paste(_ text: String?, container: String, at index: Int?) -> String? {
        switch decodeClipboard(text) {
        case let .failure(reason): return reason.message
        case let .success((clip, info)):
            if case let .refused(reason) = containerFit(info, container: container, replacing: index) { return reason }
            setContainerItem(clip.item, container: container, at: index)
            return nil
        }
    }

    /// Pastes an item from the pasteboard into a slot; returns why not, if it can't.
    func paste(_ text: String?, member: Int, slot: Int) -> String? {
        switch decodeClipboard(text) {
        case let .failure(reason): return reason.message
        case let .success((clip, info)):
            if case let .refused(reason) = slotFit(info, member: member, slot: slot) { return reason }
            setItem(clip.item, member: member, slot: slot)
            return nil
        }
    }

    private func decodeClipboard(_ text: String?) -> Result<(ClipboardItem, ItemInfo), ClipboardError> {
        guard let text, let data = text.data(using: .utf8),
              let clip = try? JSONDecoder().decode(ClipboardItem.self, from: data), clip.eeditor == "item" else {
            return .failure(ClipboardError(message: String(localized: "There's no item to paste. Copy an item in EEditor first.")))
        }
        guard clip.game == game?.rawValue else {
            return .failure(ClipboardError(message: String(localized: "That item was copied from another game.")))
        }
        guard let info = itemInfo(clip.resref) else {
            return .failure(ClipboardError(message: String(localized: "This game has no item \(clip.resref).")))
        }
        return .success((clip, info))
    }

    /// Rebuilds party summaries from the edited GAM (one member, or all).
    private func rebuildParty(_ member: Int? = nil) {
        guard let gam = editedGAM else { return }
        // Usability depends on gender, name and alignment too.
        if let member { itemUsers[member] = nil } else { itemUsers = [:] }
        for index in member.map({ [$0] }) ?? Array(party.indices)
        where gam.party.indices.contains(index) && party.indices.contains(index) {
            party[index] = PartyMemberSummary(index: index, character: gam.party[index], text: text, overrides: overrides)
        }
    }

    // MARK: Saving

    /// "Save as Copy": writes the edits as a new "(edit N)" copy and opens it.
    func saveCopy(settings: AppSettings) {
        endEditing()
        guard hasUnsavedChanges else { return }
        Task { _ = await writeCopy(settings: settings) }
    }

    /// Commits a number or name still being typed (fields commit on Return or losing focus), so
    /// saving, quitting or leaving the save includes it.
    private func endEditing() {
        // Every window: another (Paper Doll, Settings) may be in front of the one being typed in.
        for window in NSApp.windows where window.isVisible {
            window.makeFirstResponder(nil)
        }
    }

    /// Writes the copy and reopens it in place of the original; false (with `saveError` set) if
    /// it couldn't be written.
    private func writeCopy(settings: AppSettings) async -> Bool {
        // One copy at a time. The window, navigation and quitting are off meanwhile; an edit that
        // still gets in (Undo from the menu) is kept on top of the copy, not lost.
        guard !isSaving, let save, let editedGAM else { return false }
        isSaving = true
        defer { isSaving = false }
        let (storesWritten, overridesWritten) = (editedStores, overrides)
        do {
            let sav = try editedSAV()
            let url = try await Task.detached { try SaveWriter.writeCopy(of: save, gam: editedGAM, sav: sav) }.value
            let (copy, files): (SaveGame, (sav: SAV?, overrides: TOH, unreadable: String?))
            do {
                (copy, files) = try await Task.detached {
                    let copy = try SaveGame(at: url)
                    return (copy, Self.loadFiles(of: copy))
                }.value
            } catch {
                // Written and verified, but not reopened: the edits stay on the original.
                saveError = String(localized: "The copy “\(url.lastPathComponent)” was saved, but couldn't be opened again: \(error.localizedDescription) Your edits are still on the original; open the copy to carry on from it.")
                return false
            }
            let (copySAV, copyOverrides) = (files.sav, files.overrides)
            let (keepSelection, keepTab) = (selection, characterTab)
            let editedMeanwhile = self.editedGAM != editedGAM || editedStores != storesWritten || overrides != overridesWritten
            self.save = copy
            savedSlotTotalsCache = [:]
            withoutUndo {
                savedOverrides = copyOverrides
                if editedMeanwhile {
                    // The copy is now what's saved; the later edits stay as unsaved changes.
                    savedSAV = copySAV
                    savedStores = [:]
                    for key in editedStores.keys {
                        savedStores[key] = try? Containers.store(for: key, sav: copySAV, resources: text?.resources)
                    }
                } else {
                    self.editedGAM = copy.gam
                    overrides = copyOverrides
                    resetStores(sav: copySAV)
                }
            }
            clearUndo()
            unreadableSaveFile = files.unreadable
            await refresh(settings: settings)
            selection = keepSelection
            characterTab = keepTab
            lastSavedName = copy.name
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    func clearSavedMessage() {
        lastSavedName = nil
    }

    /// "Save Changes" in the dialog: save, then carry on with what was asked. If saving fails
    /// the request is dropped and the edits stay.
    func saveAndContinue(settings: AppSettings) {
        guard let action = pendingAction else { return }
        pendingAction = nil
        Task {
            if await writeCopy(settings: settings) {
                complete(action, settings: settings)
            } else if action == .quit {
                NSApp.reply(toApplicationShouldTerminate: false)
            }
        }
    }

    /// "Don't Save": drop the edits (GAM and containers) and carry on.
    func discardAndContinue(settings: AppSettings) {
        guard let action = pendingAction else { return }
        pendingAction = nil
        discardChanges()
        complete(action, settings: settings)
    }

    /// "Keep Editing": drop the request and stay on the open save.
    func keepEditing() {
        if pendingAction == .quit { NSApp.reply(toApplicationShouldTerminate: false) }
        pendingAction = nil
    }

    /// Quitting: true if it can go ahead now; otherwise the dialog asks first.
    func requestQuit() -> Bool {
        guard !isSaving else { NSSound.beep(); return false }
        endEditing()
        guard hasUnsavedChanges else { return true }
        pendingAction = .quit
        return false
    }

    /// Closing the window: true if it can close now; otherwise the dialog asks first.
    func requestCloseWindow() -> Bool {
        guard !isSaving else { NSSound.beep(); return false }
        endEditing()
        guard hasUnsavedChanges else { return true }
        pendingAction = .closeWindow
        return false
    }

    private func perform(_ action: PendingAction, settings: AppSettings) {
        // Not while a copy is being written: it reopens the save when done.
        guard !isSaving else { NSSound.beep(); return }
        endEditing()
        guard !hasUnsavedChanges else {
            pendingAction = action
            return
        }
        complete(action, settings: settings)
    }

    private func complete(_ action: PendingAction, settings: AppSettings) {
        switch action {
        case let .switchGame(game): Task { await browse(game, settings: settings) }
        case let .open(url): Task { await open(url, settings: settings) }
        case .backToSaves: if let game = currentGame { Task { await browse(game, settings: settings) } }
        case .quit: NSApp.reply(toApplicationShouldTerminate: true)
        case .closeWindow: closeWindow?()
        }
    }

    // MARK: Browsing

    private func browse(_ game: GameID, settings: AppSettings) async {
        closeSave()
        currentGame = game
        state = .browsing
        guard let folder = settings.documentsFolder(for: game) else {
            saveGroups = []
            browsingProblem = String(localized: "EEditor couldn't find where \(game.shortName) keeps its saves. Set the folder in Settings.")
            return
        }
        browsingProblem = nil
        let groups = await Task.detached { SaveListing.scan(documentsFolder: folder, game: game) }.value
        // Another game (or a save) by now: this scan is stale.
        guard case .browsing = state, currentGame == game else { return }
        saveGroups = groups
        // A category that no longer has saves falls back to all of them.
        if case let .kind(kind) = browseFilter, !saveGroups.contains(where: { $0.kind == kind && !$0.entries.isEmpty }) {
            browseFilter = .all
        }
    }

    private func closeSave() {
        savedSlotTotalsCache = [:]
        savedWeaponRolesCache = [:]
        clearUndo()
        save = nil
        withoutUndo {
            editedGAM = nil
            resetStores(sav: nil)
        }
        unreadableSaveFile = nil
        lastSavedName = nil
        game = nil
        party = []
        details = [:]
        saveDetails = nil
        selection = nil
        savedOverrides = TOH()
        overrides = TOH()
        images.reset(text: nil)
    }

    // MARK: Opening

    private func open(_ url: URL, settings: AppSettings) async {
        state = .loading
        do {
            let (save, files) = try await Task.detached {
                let save = try SaveGame(at: url)
                return (save, Self.loadFiles(of: save))
            }.value
            closeSave()
            withoutUndo {
                self.save = save
                self.editedGAM = save.gam
                self.savedOverrides = files.overrides
                self.overrides = files.overrides
                resetStores(sav: files.sav)
            }
            unreadableSaveFile = files.unreadable
            // A save whose game can't be told belongs to the game being browsed only when it's in
            // that game's save folder (e.g. one set in Settings); otherwise ask.
            let browsed = currentGame.flatMap { game in
                settings.documentsFolder(for: game).map { save.folder.isInside($0) } == true ? game : nil
            }
            guard let game = save.guessGame() ?? browsed else {
                saveNeedingGame = save
                return
            }
            await finishOpening(save, as: game, settings: settings)
        } catch {
            closeSave()
            state = .failed(String(localized: "Couldn't open \(url.lastPathComponent): \(String(describing: error))"))
        }
    }

    /// The answer to "Which game is this save from?".
    func choose(_ game: GameID, forUndetectedSaveWith settings: AppSettings) async {
        guard let save = saveNeedingGame else { return }
        saveNeedingGame = nil
        await finishOpening(save, as: game, settings: settings)
    }

    func cancelUndetectedSave() {
        saveNeedingGame = nil
        closeSave()
        state = currentGame == nil ? .empty : .browsing
    }

    private func finishOpening(_ save: SaveGame, as game: GameID, settings: AppSettings) async {
        self.game = game
        currentGame = game
        await refresh(settings: settings)
        selection = displayedParty.first.map { .member($0.id) }
        state = .loaded
    }

    /// Rebuilds everything shown, e.g. after an install path changed in Settings.
    func refresh(settings: AppSettings) async {
        guard let save else { return }
        refreshToken &+= 1
        let token = refreshToken
        // A later refresh, or another save, makes this one's results stale.
        func isCurrent() -> Bool { token == refreshToken && self.save?.folder == save.folder }
        let text = await gameText(settings: settings)
        guard isCurrent() else { return }
        self.text = text
        forgetMembers()
        savedWeaponRolesCache = [:]
        savedSlotTotalsCache = [:]
        itemInfoCache = game.flatMap { itemCatalogs[$0] }.map { Dictionary($0.map { ($0.resref, $0) }, uniquingKeysWith: { a, _ in a }) } ?? [:]
        spellInfoCache = game.flatMap { spellCatalogs[$0] }.map { Dictionary($0.map { ($0.resref, $0) }, uniquingKeysWith: { a, _ in a }) } ?? [:]
        images.reset(text: text)
        let overrides = overrides
        // The edited GAM, so unsaved edits stay visible (e.g. after an install path changes).
        let gam = editedGAM ?? save.gam
        let (party, details, saveDetails) = await Task.detached {
            let party = PartyMemberSummary.party(of: gam, text: text, overrides: overrides)
            var details: [Int: CharacterDetails] = [:]
            for (i, character) in gam.party.enumerated() {
                details[i] = CharacterDetails(character: character, text: text, overrides: overrides)
            }
            return (party, details, SaveDetails(gam: gam, text: text, overrides: overrides))
        }.value
        guard isCurrent() else { return }
        guard editedGAM ?? save.gam == gam, self.overrides == overrides else {
            // Edited meanwhile: rebuild from the edits as they are now.
            rebuildAll()
            return
        }
        self.party = party
        self.details = details
        self.saveDetails = saveDetails
    }

    /// Everything shown for the open save, from the edits as they are, on the main actor.
    private func rebuildAll() {
        guard let gam = editedGAM else { return }
        itemUsers = [:] // a renamed NPC's name lives in the strings, not the creature

        party = PartyMemberSummary.party(of: gam, text: text, overrides: overrides)
        var details: [Int: CharacterDetails] = [:]
        for (i, character) in gam.party.enumerated() {
            details[i] = CharacterDetails(character: character, text: text, overrides: overrides)
        }
        self.details = details
        saveDetails = SaveDetails(gam: gam, text: text, overrides: overrides)
    }

    /// Re-scans the save list, e.g. after the documents folder changed in Settings.
    /// Rescans in place (thumbnails and selection stay), e.g. when EEditor comes to the front.
    func refreshSaveList(settings: AppSettings) async {
        guard case .browsing = state, let game = currentGame else { return }
        guard let folder = settings.documentsFolder(for: game) else { return await browse(game, settings: settings) }
        let groups = await Task.detached { SaveListing.scan(documentsFolder: folder, game: game) }.value
        guard case .browsing = state, currentGame == game else { return }
        browsingProblem = nil
        if groups != saveGroups { saveGroups = groups }
    }

    private func gameText(settings: AppSettings) async -> GameText? {
        guard let game else {
            gameDataProblem = String(localized: "Choose which game this save is from to show names.")
            return nil
        }
        guard let install = settings.install(for: game) else {
            gameDataProblem = String(localized: "\(game.shortName) isn't installed where EEditor can find it. Set its folder in Settings to show names.")
            return nil
        }
        let language = settings.textLanguage(for: install, saveDocuments: save?.documentsFolder)
        let key = TextKey(root: install.root, language: language)
        if catalogTextKeys[game] != key {
            itemCatalogs[game] = nil
            spellCatalogs[game] = nil
            weaponProficiencyLists[game] = nil
            animationChoiceLists[game] = nil
            catalogTextKeys[game] = key
        }
        if let cached = textCache[key] {
            gameDataProblem = nil
            return cached
        }
        do {
            let text = try await Task.detached { try GameText(install: install, language: language) }.value
            textCache[key] = text
            gameDataProblem = nil
            return text
        } catch {
            gameDataProblem = String(localized: "Couldn't read \(game.shortName) game data: \(String(describing: error))")
            return nil
        }
    }
}

/// The WEAPPROF columns limiting a character's stars (the highest of them counts).
struct ProficiencyLayout {
    var dualClass: (new: String, original: String)?
    var isOriginalActive = false
    var columns: [String?] = []
    var originalColumns: [String?] = []

    func maximum(_ proficiency: WeaponProficiency, original: Bool = false) -> Int? {
        (original ? originalColumns : columns).compactMap { $0.flatMap { proficiency.maxima[$0] } }.max()
    }
}

/// What a slot's item is used for in a fight (see `weaponUse`).
enum WeaponUse {
    case weapon, ammunition, launcher, mainHand, offHand

    var label: String {
        switch self {
        case .weapon, .ammunition: String(localized: "Selected")
        case .launcher: String(localized: "Launcher")
        case .mainHand: String(localized: "Main hand")
        case .offHand: String(localized: "Off-hand")
        }
    }
}

private extension URL {
    /// Whether this file or folder is somewhere inside `folder`.
    func isInside(_ folder: URL) -> Bool {
        let path = standardizedFileURL.resolvingSymlinksInPath().path
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(base.hasSuffix("/") ? base : base + "/")
    }
}
