import Foundation

// MARK: - Content (Resources/wizard.json)

/// A default is a Bool for toggles and an option id for choices.
enum WizardValue: Codable, Hashable {
    case bool(Bool)
    case option(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) } else { self = .option(try c.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try c.encode(b)
        case .option(let s): try c.encode(s)
        }
    }
}

struct WizardPersona: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let subtitle: String
}

struct WizardOption: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let what: String
    let notice: String
    let tweakIDs: [String]
}

struct WizardItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case toggle, choice }
    let type: Kind
    let id: String
    let title: String
    let what: String?
    let notice: String?
    let tweakIDs: [String]?
    let `default`: WizardValue
    let defaultsBy: [String: WizardValue]?
    let options: [WizardOption]?
}

struct WizardStep: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let intro: String
    let warning: String?
    let items: [WizardItem]
}

struct WizardContent: Codable {
    let formatVersion: Int
    let appDetection: [String: [String]]
    let personas: [WizardPersona]
    let steps: [WizardStep]

    static func loadBundled() -> WizardContent? {
        guard let url = Bundle.module.url(forResource: "wizard", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WizardContent.self, from: data)
    }
}

/// What the person answered; stored on the profile so the wizard can be re-run pre-filled.
struct WizardAnswers: Codable, Hashable {
    var personas: [String] = []
    var toggles: [String: Bool] = [:]
    var choices: [String: String] = [:]
    /// Items the person changed by hand (persona changes don't override these).
    var touched: [String] = []
}

// MARK: - Session

enum UndoKind {
    case always, never, partly

    var text: String {
        switch self {
        case .always: "Yes, any time from PrivacyDeck."
        case .never: "No. This deletes data for good."
        case .partly: "Partly. Some of it deletes data for good."
        }
    }
}

@Observable
@MainActor
final class WizardSession: Identifiable {
    let id = UUID()
    enum Page: Hashable {
        case welcome, personas, step(Int), review
    }

    let content: WizardContent
    private let index: CatalogIndex
    @ObservationIgnored private let liveState: (String) -> LiveState?
    let isFirstRun: Bool
    /// Profile being edited when the wizard was re-run from a profile that came from it.
    let editingProfile: Profile?

    var page: Page = .welcome
    var answers: WizardAnswers
    var profileName: String

    private let installedCache: [String: Bool]

    init(content: WizardContent, index: CatalogIndex, liveState: @escaping (String) -> LiveState?,
         isFirstRun: Bool, editing: Profile?) {
        self.content = content
        self.index = index
        self.liveState = liveState
        self.isFirstRun = isFirstRun
        self.editingProfile = editing
        self.profileName = editing?.name ?? "My Privacy Setup"

        var cache: [String: Bool] = [:]
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for (tweak, paths) in content.appDetection {
            cache[tweak] = paths.contains { p in
                let path = p.hasPrefix("~/") ? home + p.dropFirst(1) : p
                return FileManager.default.fileExists(atPath: path)
            }
        }
        self.installedCache = cache

        if let a = editing?.wizardAnswers {
            answers = a
            page = .personas
        } else {
            answers = WizardAnswers()
            applyDefaults()
        }
    }

    // MARK: Navigation

    var pages: [Page] { [.welcome, .personas] + content.steps.indices.map { .step($0) } + [.review] }

    var pageIndex: Int { pages.firstIndex(of: page) ?? 0 }

    func next() { if pageIndex + 1 < pages.count { page = pages[pageIndex + 1] } }
    func back() { if pageIndex > 0 { page = pages[pageIndex - 1] } }

    func title(of page: Page) -> String {
        switch page {
        case .welcome: "Welcome"
        case .personas: "About you"
        case .step(let i): content.steps[i].title
        case .review: "Review"
        }
    }

    // MARK: Personas & defaults

    func isPersonaSelected(_ p: WizardPersona) -> Bool { answers.personas.contains(p.id) }

    func togglePersona(_ p: WizardPersona) {
        if let i = answers.personas.firstIndex(of: p.id) { answers.personas.remove(at: i) } else { answers.personas.append(p.id) }
        applyDefaults()
    }

    /// The recommended value for an item given the chosen personas (later personas in the file win).
    func recommended(_ item: WizardItem) -> WizardValue {
        var value = item.default
        for persona in content.personas where answers.personas.contains(persona.id) {
            if let v = item.defaultsBy?[persona.id] { value = v }
        }
        return value
    }

    private func applyDefaults() {
        for step in content.steps {
            for item in step.items where !answers.touched.contains(item.id) {
                switch recommended(item) {
                case .bool(let b): answers.toggles[item.id] = b
                case .option(let o): answers.choices[item.id] = o
                }
            }
        }
    }

    // MARK: Item state

    /// Tweaks that exist in the catalog and whose app (if any) is installed here.
    func available(_ ids: [String]) -> [Tweak] {
        ids.compactMap { id in
            guard let t = index.byID[id] else { return nil }
            if let installed = installedCache[id], !installed { return nil }
            return t
        }
    }

    func visibleItems(in step: WizardStep) -> [WizardItem] {
        step.items.filter { item in
            item.type == .choice || !available(item.tweakIDs ?? []).isEmpty
        }
    }

    func isOn(_ item: WizardItem) -> Bool { answers.toggles[item.id] ?? false }

    func setOn(_ item: WizardItem, _ on: Bool) {
        answers.toggles[item.id] = on
        markTouched(item)
    }

    func choice(_ item: WizardItem) -> String? { answers.choices[item.id] }

    func choose(_ item: WizardItem, _ option: WizardOption) {
        answers.choices[item.id] = option.id
        markTouched(item)
    }

    private func markTouched(_ item: WizardItem) {
        if !answers.touched.contains(item.id) { answers.touched.append(item.id) }
    }

    func selectedOption(_ item: WizardItem) -> WizardOption? {
        item.options?.first { $0.id == answers.choices[item.id] }
    }

    func tweaks(for item: WizardItem) -> [Tweak] {
        switch item.type {
        case .toggle: available(item.tweakIDs ?? [])
        case .choice: available(selectedOption(item)?.tweakIDs ?? [])
        }
    }

    func undo(for tweaks: [Tweak]) -> UndoKind {
        let revertible = tweaks.filter(\.isRevertible).count
        if revertible == tweaks.count { return .always }
        return revertible == 0 ? .never : .partly
    }

    /// True when every setting in the list can be read and is already active.
    func isAlreadyOn(_ tweaks: [Tweak]) -> Bool {
        !tweaks.isEmpty && tweaks.allSatisfy { liveState($0.id) == .active }
    }

    // MARK: Result

    struct ReviewLine: Identifiable {
        let id: String
        let title: String
        let tweaks: [Tweak]
    }

    func reviewLines(for step: WizardStep) -> [ReviewLine] {
        visibleItems(in: step).compactMap { item in
            let tweaks = tweaks(for: item)
            guard !tweaks.isEmpty else { return nil }
            switch item.type {
            case .toggle:
                return isOn(item) ? ReviewLine(id: item.id, title: item.title, tweaks: tweaks) : nil
            case .choice:
                return ReviewLine(id: item.id, title: selectedOption(item)?.title ?? item.title, tweaks: tweaks)
            }
        }
    }

    var selectedTweaks: [Tweak] {
        var seen = Set<String>()
        return content.steps.flatMap { reviewLines(for: $0).flatMap(\.tweaks) }.filter { seen.insert($0.id).inserted }
    }
}
