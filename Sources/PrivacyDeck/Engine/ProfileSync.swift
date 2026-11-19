import AppKit
import Foundation

/// Pure three-way reconcile between local profiles and the synced folder.
///
/// `known` is the set of profile ids that were present in the folder at the end of the last
/// sync. It lets us tell "deleted on another Mac" apart from "created here and not uploaded yet".
enum ProfileMerge {
    struct Result: Equatable {
        var profiles: [Profile]
        var upload: [Profile]
        var deleteRemote: Set<UUID>
        var known: Set<UUID>
    }

    static func reconcile(local: [Profile], remote: [UUID: Profile], known: Set<UUID>) -> Result {
        var merged: [Profile] = []
        var upload: [Profile] = []
        var deleteRemote: Set<UUID> = []
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b })

        // Keep local ordering, then append new remote profiles sorted by creation date.
        for p in local where localByID[p.id] == p {
            if let r = remote[p.id] {
                if r.updatedAt > p.updatedAt {
                    merged.append(r)
                } else {
                    merged.append(p)
                    if p != r { upload.append(p) }
                }
            } else if known.contains(p.id) {
                continue  // deleted on another Mac
            } else {
                merged.append(p)
                upload.append(p)  // created here
            }
        }
        for r in remote.values.sorted(by: { $0.createdAt < $1.createdAt }) where localByID[r.id] == nil {
            if known.contains(r.id) {
                deleteRemote.insert(r.id)  // deleted here
            } else {
                merged.append(r)  // created on another Mac
            }
        }
        return Result(profiles: merged, upload: upload, deleteRemote: deleteRemote, known: Set(merged.map(\.id)))
    }
}

enum SyncStatus: Equatable {
    case off
    case unavailable
    case syncing
    case synced(Date)
    case failed(String)
}

/// Syncs profiles through a folder in iCloud Drive (one JSON file per profile).
/// No entitlements needed, so it works with the ad-hoc signed build.
@Observable
@MainActor
final class ProfileSync {
    static let enabledKey = "PrivacyDeck.iCloudSyncEnabled"

    static var iCloudDriveRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }

    let folder: URL
    private(set) var status: SyncStatus = .off
    var isAvailable: Bool { FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().deletingLastPathComponent().path) }

    var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private var watcher: DispatchSourceFileSystemObject?
    private var debounce: DispatchWorkItem?
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?

    /// Called when the folder may have changed; the model then runs a reconcile.
    var onRemoteChange: (() -> Void)?

    init(folder: URL? = nil, enabled: Bool? = nil) {
        self.folder = folder ?? Self.iCloudDriveRoot.appendingPathComponent("PrivacyDeck/Profiles", isDirectory: true)
        self.isEnabled = enabled ?? UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    // MARK: - Folder I/O

    private struct RemoteEntry { let profile: Profile; let url: URL }

    private func readRemote() throws -> [UUID: RemoteEntry] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var result: [UUID: RemoteEntry] = [:]
        for name in try fm.contentsOfDirectory(atPath: folder.path) {
            let url = folder.appendingPathComponent(name)
            // Evicted iCloud files show up as ".<name>.icloud" placeholders: ask for a download;
            // the folder watcher picks the real file up once it lands.
            if name.hasPrefix("."), name.hasSuffix(".json.icloud") {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/brctl")
                p.arguments = ["download", url.path]
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                try? p.run()
                continue
            }
            guard name.hasSuffix(".json"),
                  let data = try? Data(contentsOf: url),
                  let file = try? decoder.decode(ProfileFile.self, from: data) else { continue }
            let p = file.profile
            // Prefer the canonical <id>.json file if iCloud left conflict copies around.
            if let existing = result[p.id], existing.url.lastPathComponent == "\(p.id.uuidString).json",
               existing.profile.updatedAt >= p.updatedAt { continue }
            result[p.id] = RemoteEntry(profile: p, url: url)
        }
        return result
    }

    private func write(_ p: Profile, existing: URL?, catalogVersion: String) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(ProfileFile(catalogVersion: catalogVersion, profile: p))
        let url = existing ?? folder.appendingPathComponent("\(p.id.uuidString).json")
        if let current = try? Data(contentsOf: url), current == data { return }
        try data.write(to: url, options: .atomic)
    }

    /// Reads the folder, reconciles with `local`, writes changes back. Returns the merged result.
    func reconcile(local: [Profile], known: Set<UUID>, catalogVersion: String) -> ProfileMerge.Result? {
        guard isEnabled else { status = .off; return nil }
        guard isAvailable else { status = .unavailable; return nil }
        status = .syncing
        do {
            let remote = try readRemote()
            let result = ProfileMerge.reconcile(local: local, remote: remote.mapValues(\.profile), known: known)
            for p in result.upload {
                try write(p, existing: remote[p.id]?.url, catalogVersion: catalogVersion)
            }
            for id in result.deleteRemote {
                if let url = remote[id]?.url { try FileManager.default.removeItem(at: url) }
            }
            status = .synced(Date())
            startWatching()
            return result
        } catch {
            status = .failed(error.localizedDescription)
            return nil
        }
    }

    // MARK: - Watching

    func startWatching() {
        guard watcher == nil, isEnabled else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleRemoteChange() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
        // Directory events cover adds/removes; also re-check on activation and every minute.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.scheduleRemoteChange() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scheduleRemoteChange() }
        }
    }

    func stopWatching() {
        watcher?.cancel()
        watcher = nil
        timer?.invalidate()
        timer = nil
        if let o = activationObserver { NotificationCenter.default.removeObserver(o) }
        activationObserver = nil
        status = .off
    }

    private func scheduleRemoteChange() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.onRemoteChange?() }
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
}
