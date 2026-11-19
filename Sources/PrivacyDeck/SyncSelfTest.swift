#if DEBUG
import Foundation

/// Debug aid: `PrivacyDeck --test-sync <empty-dir>` simulates two Macs sharing one folder.
@MainActor
enum SyncSelfTest {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--test-sync"), args.count > i + 1 else { return }
        let folder = URL(fileURLWithPath: args[i + 1]).appendingPathComponent("iCloud/PrivacyDeck/Profiles")
        var failures = 0
        func check(_ cond: Bool, _ msg: String) {
            print((cond ? "PASS " : "FAIL ") + msg)
            if !cond { failures += 1 }
        }
        try? FileManager.default.createDirectory(at: folder.deletingLastPathComponent().deletingLastPathComponent(), withIntermediateDirectories: true)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let a = ProfileSync(folder: folder, enabled: true)
        let b = ProfileSync(folder: folder, enabled: true)
        var aLocal: [Profile] = [], aKnown: Set<UUID> = []
        var bLocal: [Profile] = [], bKnown: Set<UUID> = []
        func syncA() { let r = a.reconcile(local: aLocal, known: aKnown, catalogVersion: "t")!; aLocal = r.profiles; aKnown = r.known }
        func syncB() { let r = b.reconcile(local: bLocal, known: bKnown, catalogVersion: "t")!; bLocal = r.profiles; bKnown = r.known }
        func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }

        // 1. Create on A, appears on B.
        let p1 = Profile(name: "Work", tweakIDs: ["x"], createdAt: t0, updatedAt: t0)
        aLocal = [p1]; syncA()
        check(files() == ["\(p1.id.uuidString).json"], "A's new profile is written as <id>.json")
        syncB()
        check(bLocal == [p1], "B receives A's profile unchanged")

        // 2. Edit on B (newer) wins on A.
        bLocal[0].name = "Work laptop"; bLocal[0].updatedAt = t0.addingTimeInterval(10); syncB()
        syncA()
        check(aLocal.first?.name == "Work laptop", "A picks up B's newer rename")

        // 3. Older edit loses.
        aLocal[0].name = "Stale"; aLocal[0].updatedAt = t0.addingTimeInterval(5); syncA()
        check(aLocal.first?.name == "Work laptop", "An older local edit doesn't overwrite a newer synced one")

        // 4. Delete on A propagates to B and doesn't come back.
        aLocal = []; syncA()
        check(files().isEmpty, "Deleting on A removes the file")
        syncB()
        check(bLocal.isEmpty, "B drops the profile A deleted")
        syncA(); syncB()
        check(aLocal.isEmpty && bLocal.isEmpty, "Deleted profile stays deleted after more syncs")

        // 5. First enable is a union: B has an unsynced local profile, folder has A's new one.
        let p2 = Profile(name: "Home", tweakIDs: ["y"], createdAt: t0, updatedAt: t0)
        let p3 = Profile(name: "Travel", tweakIDs: ["z"], createdAt: t0.addingTimeInterval(1), updatedAt: t0.addingTimeInterval(1))
        aLocal = [p3]; syncA()
        bLocal = [p2]; bKnown = []; syncB()
        check(Set(bLocal.map(\.name)) == ["Home", "Travel"], "Turning sync on merges local and synced profiles")
        syncA()
        check(Set(aLocal.map(\.name)) == ["Home", "Travel"], "A receives B's previously local profile")

        // 6. Junk and exported files.
        try? "not json".write(to: folder.appendingPathComponent("notes.json"), atomically: true, encoding: .utf8)
        try? "x".write(to: folder.appendingPathComponent(".Foo.json.icloud"), atomically: true, encoding: .utf8)
        syncA()
        check(aLocal.count == 2, "Unreadable files and iCloud placeholders are ignored")

        // 7. No-op sync rewrites nothing.
        let before = files().map { (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path)[.modificationDate] as? Date) ?? nil }
        syncA(); syncB()
        let after = files().map { (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent($0).path)[.modificationDate] as? Date) ?? nil }
        check(before == after, "A sync with no changes doesn't rewrite files")

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
#endif
