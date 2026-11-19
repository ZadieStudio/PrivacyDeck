import Foundation

/// A user-saved selection.
struct Profile: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var notes: String = ""
    var tweakIDs: [String]
    var createdAt: Date = .stamp
    var updatedAt: Date = .stamp
    /// Set when the profile came from the Privacy Checkup, so it can be re-run pre-filled.
    var wizardAnswers: WizardAnswers? = nil
}

extension Date {
    /// Now, truncated to whole seconds so it survives an ISO-8601 round trip unchanged.
    static var stamp: Date { Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970)) }
}

/// A curated profile that ships with the app (read-only; duplicate to edit).
struct BuiltInProfile: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let summary: String
    let tweakIDs: [String]

    static func loadBundled() -> [BuiltInProfile] {
        struct File: Codable { let profiles: [BuiltInProfile] }
        guard let url = Bundle.module.url(forResource: "builtin-profiles", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.profiles
    }
}

/// File format for exporting/importing a profile (shareable between Macs).
struct ProfileFile: Codable {
    var format = "privacydeck-profile"
    var formatVersion = 1
    var catalogVersion: String
    var profile: Profile
}

enum HistoryAction: String, Codable {
    case applied, reverted
}

struct HistoryEntry: Codable, Hashable {
    var action: HistoryAction
    var date: Date
    var succeeded: Bool
}

/// Everything the app persists between launches.
struct PersistedState: Codable {
    var selection: [String] = []
    var profiles: [Profile] = []
    /// Last run outcome per tweak id.
    var history: [String: HistoryEntry] = [:]
    /// Profile ids present in the iCloud folder at the last sync (optional so older state files still load).
    var syncedProfileIDs: [UUID]?
    /// Whether the first-launch Privacy Checkup has been finished or skipped.
    var onboardingDone: Bool?
    /// Finished runs, oldest first. Each is a restore point.
    var runLog: [RunRecord]?
}

enum Storage {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PrivacyDeck", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var stateURL: URL { directory.appendingPathComponent("state.json") }

    static var runsDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PrivacyDeck/runs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func load() -> PersistedState {
        guard let data = try? Data(contentsOf: stateURL) else { return PersistedState() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(PersistedState.self, from: data)) ?? PersistedState()
    }

    static func save(_ state: PersistedState) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
    }
}
