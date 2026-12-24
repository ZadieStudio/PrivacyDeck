import AppKit
import Foundation
import UniformTypeIdentifiers

/// Recommendation filter chips (nil level = not recommended).
enum LevelFilter: String, CaseIterable, Identifiable {
    case recommended, strict, notRecommended
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommended: "Recommended"
        case .strict: "Strict"
        case .notRecommended: "Not recommended"
        }
    }
    func matches(_ level: Level?) -> Bool {
        switch self {
        case .recommended: level == .standard
        case .strict: level == .strict
        case .notRecommended: level == nil
        }
    }
}

enum StatusFilter: String, CaseIterable, Identifiable {
    case any, active, notActive, revertible, oneWay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .any: "Any status"
        case .active: "Active on this Mac"
        case .notActive: "Not active"
        case .revertible: "Revertible"
        case .oneWay: "One-way"
        }
    }
}

/// A run waiting for the person to confirm it.
struct PendingRun {
    var title: String
    var verb: String
    var icon: String
    var operations: [Operation]
    /// Title for the history entry.
    var recordTitle: String
    var note: String? = nil
    var cannotRestore: [Tweak] = []
    var danger = false
}

enum SidebarItem: Hashable {
    case all
    case selected
    case category(String)
}

@Observable
@MainActor
final class AppModel {
    let index: CatalogIndex
    private let probe: StateProbe

    var selection: Set<String> { didSet { persist() } }
    var profiles: [Profile] {
        didSet {
            persist()
            if !applyingSync { syncProfiles() }
        }
    }
    let sync = ProfileSync()
    let wizardContent = WizardContent.loadBundled()
    var wizard: WizardSession?
    private var onboardingDone: Bool
    private var syncedIDs: Set<UUID> = []
    private var applyingSync = false
    var history: [String: HistoryEntry] { didSet { persist() } }

    var sidebar: SidebarItem = .all
    var search = ""
    /// Empty = show every level.
    var levelFilter: Set<LevelFilter> = []
    var statusFilter: StatusFilter = .any
    var isFiltering: Bool { !levelFilter.isEmpty || statusFilter != .any }

    func clearFilters() {
        levelFilter = []
        statusFilter = .any
    }

    private func passesFilters(_ t: Tweak) -> Bool {
        if !levelFilter.isEmpty && !levelFilter.contains(where: { $0.matches(t.level) }) { return false }
        switch statusFilter {
        case .any: return true
        case .active: return liveStates[t.id] == .active
        case .notActive: return liveStates[t.id] == .inactive
        case .revertible: return t.isRevertible
        case .oneWay: return !t.isRevertible
        }
    }

    /// How many tweaks in the current sidebar scope match a level chip (ignoring the level filter itself).
    func count(for level: LevelFilter) -> Int {
        scopeTweaks.filter { level.matches($0.level) }.count
    }

    private var scopeTweaks: [Tweak] {
        switch sidebar {
        case .all: index.tweaks
        case .selected: index.tweaks.filter { selection.contains($0.id) }
        case .category(let id): index.tweaks.filter { index.topLevel[$0.id] == id }
        }
    }
    var inspectedID: String?
    var liveStates: [String: LiveState] = [:]
    var isProbing = false
    var activeProfileID: UUID? { didSet { if activeProfileID != nil { activeBuiltInID = nil } } }
    var activeBuiltInID: String? { didSet { if activeBuiltInID != nil { activeProfileID = nil } } }
    let builtInProfiles: [BuiltInProfile]

    var session: RunSession?
    var pendingConfirmation: PendingRun?
    var runLog: [RunRecord] { didSet { persist() } }
    var showHistory = false
    var alertMessage: String?
    /// Shown when an in-app run needs Full Disk Access and this app does not have it.
    var fullDiskPrompt = false
    /// Shown when GitHub has a newer release than this copy.
    var updatePrompt: UpdateCheck.Prompt?
    private var didScheduleUpdateCheck = false

    init() {
        let index: CatalogIndex
        do { index = try CatalogIndex.loadBundled() } catch { fatalError("Missing catalog.json: \(error)") }
        self.index = index
        self.probe = StateProbe(tweaks: index.tweaks)
        self.builtInProfiles = BuiltInProfile.loadBundled()
        let state = Storage.load()
        self.selection = Set(state.selection).intersection(index.byID.keys)
        self.profiles = state.profiles
        self.syncedIDs = Set(state.syncedProfileIDs ?? [])
        self.runLog = state.runLog ?? []
        self.onboardingDone = state.onboardingDone ?? !state.profiles.isEmpty
        self.history = state.history
        Task { await refreshLiveStates() }
        sync.onRemoteChange = { [weak self] in self?.syncProfiles() }
        syncProfiles()
        if !onboardingDone { openWizard(firstRun: true) }
    }

    /// Debug snapshot mode sets this so demo state never touches the real state file.
    static var readOnly = false

    private func persist() {
        guard !Self.readOnly else { return }
        Storage.save(PersistedState(selection: selection.sorted(), profiles: profiles, history: history,
                                    syncedProfileIDs: syncedIDs.sorted { $0.uuidString < $1.uuidString },
                                    onboardingDone: onboardingDone, runLog: runLog))
    }

    // MARK: - Privacy Checkup

    /// Opens the wizard. Re-running from a profile the wizard made pre-fills its answers.
    func openWizard(firstRun: Bool = false) {
        guard let content = wizardContent else { return }
        let editing = activeProfile?.wizardAnswers != nil ? activeProfile : nil
        wizard = WizardSession(content: content, index: index, liveState: { [weak self] in self?.liveStates[$0] },
                               isFirstRun: firstRun, editing: editing)
    }

    func skipWizard() {
        wizard = nil
        onboardingDone = true
        persist()
    }

    enum WizardFinish { case save, apply, browse }

    func finishWizard(_ session: WizardSession, _ how: WizardFinish) {
        let ids = session.selectedTweaks.map(\.id).sorted()
        let name = session.profileName.trimmingCharacters(in: .whitespaces).isEmpty ? "My Privacy Setup" : session.profileName
        if let editing = session.editingProfile, let i = profiles.firstIndex(where: { $0.id == editing.id }) {
            profiles[i].name = name
            profiles[i].tweakIDs = ids
            profiles[i].wizardAnswers = session.answers
            profiles[i].updatedAt = .stamp
            load(profiles[i])
        } else {
            var p = Profile(name: name, tweakIDs: ids)
            p.wizardAnswers = session.answers
            profiles.append(p)
            load(p)
        }
        onboardingDone = true
        persist()
        wizard = nil
        switch how {
        case .save: sidebar = .all
        case .browse: sidebar = .selected
        case .apply:
            sidebar = .selected
            // Let the wizard sheet finish dismissing before presenting the confirmation sheet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.requestRun(.apply) }
        }
    }

    // MARK: - iCloud sync

    func syncProfiles() {
        guard sync.isEnabled else { return }
        guard let result = sync.reconcile(local: profiles, known: syncedIDs, catalogVersion: index.catalog.version) else { return }
        applyingSync = true
        if result.profiles != profiles { profiles = result.profiles }
        syncedIDs = result.known
        applyingSync = false
        persist()
        if let id = activeProfileID, !profiles.contains(where: { $0.id == id }) { activeProfileID = nil }
    }

    func setSyncEnabled(_ on: Bool) {
        // Start from an empty "known" set either way: the first sync after enabling is a pure
        // union, so nothing gets deleted just because sync was off for a while.
        syncedIDs = []
        sync.isEnabled = on
        if on { syncProfiles() } else { sync.stopWatching(); persist() }
    }

    // MARK: - Lookup

    var inspected: Tweak? { inspectedID.flatMap { index.byID[$0] } }

    func path(of tweak: Tweak) -> [String] { index.paths[tweak.id] ?? [] }

    func tweaks(in category: TweakCategory) -> [Tweak] { category.allTweaks }

    /// Groups visible for the current sidebar choice and search text.
    var visibleGroups: [TweakGroup] {
        let base: [TweakGroup]
        switch sidebar {
        case .all, .selected:
            base = index.catalog.categories.flatMap { index.groups[$0.id] ?? [] }
        case .category(let id):
            base = index.groups[id] ?? []
        }
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return base.compactMap { group in
            let tweaks = group.tweaks.filter { t in
                if sidebar == .selected && !selection.contains(t.id) { return false }
                if !passesFilters(t) { return false }
                if q.isEmpty { return true }
                return t.displayName.lowercased().contains(q)
                    || group.path.joined(separator: " ").lowercased().contains(q)
                    || t.docs.joined().lowercased().contains(q)
            }
            return tweaks.isEmpty ? nil : TweakGroup(id: group.id, path: group.path, category: group.category, tweaks: tweaks)
        }
    }

    // MARK: - Selection

    func isSelected(_ t: Tweak) -> Bool { selection.contains(t.id) }

    func setSelected(_ t: Tweak, _ on: Bool) {
        if on { selection.insert(t.id) } else { selection.remove(t.id) }
    }

    enum GroupState { case none, some, all }

    func state(of tweaks: [Tweak]) -> GroupState {
        let n = tweaks.filter { selection.contains($0.id) }.count
        return n == 0 ? .none : (n == tweaks.count ? .all : .some)
    }

    func setSelected(_ tweaks: [Tweak], _ on: Bool) {
        let ids = Set(tweaks.map(\.id))
        if on { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    func apply(preset: BuiltInPreset) {
        selection = index.ids(for: preset)
        clearActiveProfile()
    }

    /// Select only what's currently live on this Mac (useful as a starting point for a profile).
    func selectCurrentlyActive() {
        selection = Set(liveStates.filter { $0.value == .active }.keys)
        clearActiveProfile()
    }

    // MARK: - Profiles

    func saveProfile(named name: String, notes: String = "") {
        let p = Profile(name: name, notes: notes, tweakIDs: selection.sorted())
        profiles.append(p)
        activeProfileID = p.id
    }

    func updateProfile(_ p: Profile) {
        guard let i = profiles.firstIndex(where: { $0.id == p.id }) else { return }
        profiles[i].tweakIDs = selection.sorted()
        profiles[i].updatedAt = .stamp
        activeProfileID = p.id
    }

    func rename(_ p: Profile, to name: String) {
        guard let i = profiles.firstIndex(where: { $0.id == p.id }) else { return }
        profiles[i].name = name
        profiles[i].updatedAt = .stamp
    }

    func delete(_ p: Profile) {
        profiles.removeAll { $0.id == p.id }
        if activeProfileID == p.id { activeProfileID = nil }
    }

    func load(_ p: Profile) {
        let ids = Set(p.tweakIDs)
        selection = ids.intersection(index.byID.keys)
        activeProfileID = p.id
        let missing = ids.subtracting(index.byID.keys)
        if !missing.isEmpty {
            alertMessage = "\(missing.count) item(s) in “\(p.name)” no longer exist in this catalog version and were skipped."
        }
    }

    func export(_ p: Profile) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = p.name + ".privacydeck.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(ProfileFile(catalogVersion: index.catalog.version, profile: p)).write(to: url)
        } catch { alertMessage = error.localizedDescription }
    }

    func importProfile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for url in panel.urls {
            do {
                var p = try decoder.decode(ProfileFile.self, from: Data(contentsOf: url)).profile
                p.id = UUID()
                p.updatedAt = .stamp
                if profiles.contains(where: { $0.name == p.name }) { p.name += " (imported)" }
                profiles.append(p)
            } catch {
                alertMessage = "Couldn't import \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    var activeProfile: Profile? { profiles.first { $0.id == activeProfileID } }
    var activeBuiltIn: BuiltInProfile? { builtInProfiles.first { $0.id == activeBuiltInID } }

    /// Name of whichever profile (user or built-in) is loaded.
    var activeProfileName: String? { activeProfile?.name ?? activeBuiltIn?.name }

    private var activeProfileIDs: Set<String>? {
        if let p = activeProfile { return Set(p.tweakIDs) }
        if let b = activeBuiltIn { return Set(b.tweakIDs).intersection(index.byID.keys) }
        return nil
    }

    /// True when the selection no longer matches the loaded profile.
    var activeProfileIsDirty: Bool {
        guard let ids = activeProfileIDs else { return false }
        return ids != selection
    }

    func clearActiveProfile() {
        activeProfileID = nil
        activeBuiltInID = nil
    }

    func load(_ b: BuiltInProfile) {
        selection = Set(b.tweakIDs).intersection(index.byID.keys)
        activeBuiltInID = b.id
    }

    /// Copies a built-in profile into the user's editable profiles.
    func duplicate(_ b: BuiltInProfile) {
        var name = b.name + " copy"
        var n = 2
        while profiles.contains(where: { $0.name == name }) { name = "\(b.name) copy \(n)"; n += 1 }
        let p = Profile(name: name, notes: b.summary, tweakIDs: Set(b.tweakIDs).intersection(index.byID.keys).sorted())
        profiles.append(p)
        selection = Set(p.tweakIDs)
        activeProfileID = p.id
    }

    // MARK: - Running

    var selectedTweaks: [Tweak] { index.tweaks.filter { selection.contains($0.id) } }

    func requestRun(_ mode: RunMode, tweaks: [Tweak]? = nil, forTerminal: Bool = false) {
        let list = (tweaks ?? selectedTweaks).filter { mode == .apply || $0.isRevertible }
        guard !list.isEmpty else {
            alertMessage = mode == .apply ? "Nothing selected." : "None of the selected items can be reverted."
            return
        }
        let noun = list.count == 1 ? "“\(list[0].displayName)”" : "\(list.count) settings"
        let record: String
        if tweaks == nil, let name = activeProfileName, !activeProfileIsDirty {
            record = "\(mode == .apply ? "Applied" : "Reverted") “\(name)”"
        } else {
            record = "\(mode == .apply ? "Applied" : "Reverted") \(noun)"
        }
        stage(PendingRun(
            title: "\(mode.verb) \(noun)?",
            verb: mode.verb,
            icon: mode == .apply ? "checkmark.shield" : "arrow.uturn.backward",
            operations: list.map { Operation(tweak: $0, mode: mode) },
            recordTitle: record
        ), forTerminal: forTerminal)
    }

    /// Opens the confirm sheet, or the Full Disk Access alert when the in-app run cannot read the graph.
    private func stage(_ pending: PendingRun, forTerminal: Bool = false) {
        let includesGraph = pending.operations.contains { KnowledgeGraph.isNative($0.tweak.id) }
        if FullDiskAccess.shouldPrompt(
            includesKnowledgeGraph: includesGraph,
            accessDenied: KnowledgeGraph.needsFullDiskAccess(),
            forTerminal: forTerminal
        ) {
            fullDiskPrompt = true
            return
        }
        pendingConfirmation = pending
    }

    func openFullDiskAccess() {
        FullDiskAccess.open()
        fullDiskPrompt = false
    }

    /// One GitHub request a day, after the window exists. A failure changes nothing.
    func checkForUpdateIfDue() async {
        guard !didScheduleUpdateCheck else { return }
        didScheduleUpdateCheck = true
        guard !UpdateCheck.skipsAutomaticCheck() else { return }
        guard let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              UpdateCheck.parseVersion(current) != nil else { return }
        let defaults = UserDefaults.standard
        guard UpdateCheck.shouldCheck(lastCheck: defaults.object(forKey: UpdateCheck.lastCheckKey) as? Date, now: Date()) else { return }
        guard let release = await UpdateCheck.fetchLatest() else { return }
        defaults.set(Date(), forKey: UpdateCheck.lastCheckKey)
        updatePrompt = UpdateCheck.prompt(
            current: current,
            release: release,
            homebrew: UpdateCheck.isHomebrewInstall()
        )
    }

    func downloadUpdate() {
        guard let url = updatePrompt?.dmgURL else { return }
        NSWorkspace.shared.open(url)
        updatePrompt = nil
    }

    func copyBrewUpgradeCommand() {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(UpdateCheck.brewCommand, forType: .string)
        updatePrompt = nil
    }

    // MARK: - State & restore points

    /// Whether a setting is in effect now: read from the Mac when possible, else PrivacyDeck's own history.
    func currentlyApplied(_ t: Tweak) -> (applied: Bool, known: Bool) {
        switch liveStates[t.id] {
        case .active: return (true, true)
        case .inactive: return (false, true)
        default:
            guard let h = history[t.id], h.succeeded else { return (false, false) }
            return (h.action == .applied, false)
        }
    }

    private func dateText(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }

    /// Go back to the state just before `record` ran (undoing it and every later run).
    func requestRestore(before record: RunRecord) {
        guard let i = runLog.firstIndex(where: { $0.id == record.id }) else { return }
        let plan = Restore.plan(target: Restore.target(since: i, log: runLog), index: index) { currentlyApplied($0).applied }
        present(plan, title: "Go back to before “\(record.title)”?", verb: "Restore", icon: "clock.arrow.circlepath",
                record: "Went back to \(dateText(record.date))",
                note: "Settings return to how they were on \(dateText(record.date)), just before “\(record.title)”.")
    }

    func requestUndoEverything() {
        let target = Restore.undoEverythingTarget(log: runLog, history: history)
        let plan = Restore.plan(target: target, index: index) { currentlyApplied($0).applied }
        present(plan, title: "Undo everything PrivacyDeck changed?", verb: "Undo All", icon: "arrow.uturn.backward.circle",
                record: "Undid everything PrivacyDeck changed",
                note: "Settings PrivacyDeck changed go back to how they were before. Anything that was already on before stays on.")
    }

    func requestAppleDefaults() {
        let plan = Restore.appleDefaultsPlan(index: index, current: { currentlyApplied($0).applied },
                                             isKnown: { currentlyApplied($0).known })
        var note = "Every setting PrivacyDeck can check goes back to Apple's default, including protections you may have turned on yourself, like the firewall."
        if plan.leftAlone > 0 {
            note += " \(plan.leftAlone) settings PrivacyDeck can't check and never changed are left as they are."
        }
        present(plan, title: "Reset to Apple's defaults?", verb: "Reset", icon: "apple.logo",
                record: "Reset to Apple's defaults", note: note, danger: true)
    }

    private func present(_ plan: Restore.Plan, title: String, verb: String, icon: String,
                         record: String, note: String, danger: Bool = false) {
        guard !plan.isEmpty else {
            alertMessage = plan.cannotRestore.isEmpty
                ? "Nothing to change. Your settings already match."
                : "Nothing can be changed. The only differences are cleanups, which can't be undone."
            return
        }
        showHistory = false
        let pending = PendingRun(title: title, verb: verb, icon: icon, operations: plan.operations,
                                 recordTitle: record, note: note, cannotRestore: plan.cannotRestore, danger: danger)
        // Let the History sheet close before the confirmation sheet opens.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.stage(pending) }
    }

    func confirmRun() {
        guard let pending = pendingConfirmation else { return }
        let includesGraph = pending.operations.contains { KnowledgeGraph.isNative($0.tweak.id) }
        if FullDiskAccess.shouldPrompt(includesKnowledgeGraph: includesGraph, accessDenied: KnowledgeGraph.needsFullDiskAccess(), forTerminal: false) {
            fullDiskPrompt = true
            return
        }
        pendingConfirmation = nil
        let s = RunSession(title: pending.recordTitle, operations: pending.operations, catalogVersion: index.catalog.version)
        for op in pending.operations { s.before[op.tweak.id] = currentlyApplied(op.tweak) }
        s.onFinish = { [weak self] session in self?.record(session) }
        session = s
        s.start()
    }

    func openPendingInTerminal() {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        do {
            try ScriptExporter.openInTerminal(operations: pending.operations, catalogVersion: index.catalog.version)
        } catch { alertMessage = error.localizedDescription }
    }

    func exportScript(_ mode: RunMode) {
        let list = selectedTweaks.filter { mode == .apply || $0.isRevertible }
        guard !list.isEmpty else { alertMessage = "Nothing to export."; return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "privacydeck-\(mode.rawValue).sh"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ScriptExporter.save(operations: list.map { Operation(tweak: $0, mode: mode) },
                                    catalogVersion: index.catalog.version, to: url)
        } catch { alertMessage = error.localizedDescription }
    }

    private func record(_ session: RunSession) {
        guard !session.cancelled else { return }
        let items = zip(session.operations, session.statuses).compactMap { op, status -> RunItem? in
            guard status != .pending else { return nil }
            let before = session.before[op.tweak.id] ?? (false, false)
            return RunItem(tweakID: op.tweak.id, mode: op.mode, wasApplied: before.applied,
                           stateKnown: before.known, succeeded: status == .succeeded)
        }
        if !items.isEmpty {
            runLog.append(RunRecord(date: .stamp, title: session.title, items: items))
            if runLog.count > 200 { runLog.removeFirst(runLog.count - 200) }
        }
        for (op, status) in zip(session.operations, session.statuses) where status != .pending {
            history[op.tweak.id] = HistoryEntry(
                action: op.mode == .apply ? .applied : .reverted,
                date: Date(),
                succeeded: status == .succeeded
            )
        }
        if session.needsFullDiskAccess {
            fullDiskPrompt = true
        }
        Task { await refreshLiveStates() }
    }

    func refreshLiveStates() async {
        isProbing = true
        var states = await probe.probeAll()
        if index.byID[KnowledgeGraph.tweakID] != nil {
            states[KnowledgeGraph.tweakID] = await Task.detached { KnowledgeGraph.liveState() }.value
        }
        liveStates = states
        isProbing = false
    }
}
