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
    var pendingConfirmation: (mode: RunMode, operations: [Operation])?
    var alertMessage: String?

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
        self.onboardingDone = state.onboardingDone ?? !state.profiles.isEmpty
        self.history = state.history
        Task { await refreshLiveStates() }
        sync.onRemoteChange = { [weak self] in self?.syncProfiles() }
        syncProfiles()
        if !onboardingDone { openWizard(firstRun: true) }
    }

    private func persist() {
        Storage.save(PersistedState(selection: selection.sorted(), profiles: profiles, history: history,
                                    syncedProfileIDs: syncedIDs.sorted { $0.uuidString < $1.uuidString },
                                    onboardingDone: onboardingDone))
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

    func requestRun(_ mode: RunMode, tweaks: [Tweak]? = nil) {
        let list = (tweaks ?? selectedTweaks).filter { mode == .apply || $0.isRevertible }
        guard !list.isEmpty else {
            alertMessage = mode == .apply ? "Nothing selected." : "None of the selected items can be reverted."
            return
        }
        pendingConfirmation = (mode, list.map { Operation(tweak: $0, mode: mode) })
    }

    func confirmRun() {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        let s = RunSession(mode: pending.mode, operations: pending.operations, catalogVersion: index.catalog.version)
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
        for (op, status) in zip(session.operations, session.statuses) where status != .pending {
            history[op.tweak.id] = HistoryEntry(
                action: op.mode == .apply ? .applied : .reverted,
                date: Date(),
                succeeded: status == .succeeded
            )
        }
        Task { await refreshLiveStates() }
    }

    func refreshLiveStates() async {
        isProbing = true
        liveStates = await probe.probeAll()
        isProbing = false
    }
}
