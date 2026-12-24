#if DEBUG
import Foundation

/// `PrivacyDeck --test-knowledge-graph` builds a fake graph and checks the Swift and Python
/// programs agree. It never opens the real ~/Library/IntelligencePlatform.
enum KnowledgeGraphSelfTest {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--test-knowledge-graph") else { return }
        var failures = 0
        func check(_ cond: Bool, _ msg: String) {
            print((cond ? "PASS " : "FAIL ") + msg)
            if !cond { failures += 1 }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("privacydeck-kg-\(UUID().uuidString)")

        let swiftHome = root.appendingPathComponent("swift").path
        let pythonHome = root.appendingPathComponent("python").path
        check(makeFixture(home: swiftHome) && makeFixture(home: pythonHome), "Fixture databases were created")

        let swiftStore = store(home: swiftHome)
        let applied = KnowledgeGraph.apply(store: swiftStore)
        check(applied.ok, "Swift apply succeeds: \(applied.message)")
        check(KnowledgeGraph.liveState(store: swiftStore) == .active, "Swift reports the graph off")
        checkFixture(home: swiftHome, off: true, check: check, label: "Swift")

        let again = KnowledgeGraph.apply(store: swiftStore)
        check(again.ok && KnowledgeGraph.liveState(store: swiftStore) == .active, "Applying twice stays off")

        let reverted = KnowledgeGraph.revert(store: swiftStore)
        check(reverted.ok, "Swift revert succeeds")
        check(KnowledgeGraph.liveState(store: swiftStore) == .inactive, "Swift reports collection on again")
        check(query(file: ip(swiftHome, "graph.db"), "SELECT count(*) FROM stable_graph;") == "0", "Revert does not put deleted rows back")
        check(query(file: ip(swiftHome, "views.db"), "SELECT enabledStatus FROM viewState WHERE viewOrderedId = 2;") == "0", "The personal view is on again")
        check(query(file: ip(swiftHome, "views.db"), "SELECT count(*) FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'pkg_guard_%';") == "0", "The view guards are gone")

        let python = runPython("apply", home: pythonHome)
        check(python.status == 0, "Python apply succeeds: \(python.err)")
        let pythonState = runPython("state", home: pythonHome)
        check(pythonState.out == "active", "Python reports the graph off (\(pythonState.out))")
        checkFixture(home: pythonHome, off: true, check: check, label: "Python")
        let pythonRevert = runPython("revert", home: pythonHome)
        check(pythonRevert.status == 0, "Python revert succeeds")
        check(runPython("state", home: pythonHome).out == "inactive", "Python reports collection on again")
        check(query(file: ip(pythonHome, "graph.db"), "SELECT count(*) FROM stable_graph;") == "0", "Python revert does not put deleted rows back")

        let missing = root.appendingPathComponent("missing").path
        try? FileManager.default.createDirectory(atPath: missing, withIntermediateDirectories: true)
        let missingStore = store(home: missing)
        check(KnowledgeGraph.liveState(store: missingStore) == .inactive, "A Mac with no graph reads as not active")
        let missingApply = KnowledgeGraph.apply(store: missingStore)
        check(!missingApply.ok && !missingApply.needsFullDiskAccess, "Apply refuses when macOS has not built a graph")
        check(KnowledgeGraph.revert(store: missingStore).ok, "Revert with no graph is a no-op")

        let lockedHome = root.appendingPathComponent("locked").path
        check(makeFixture(home: lockedHome), "Locked fixture was created")
        let lockedFolder = lockedHome + "/Library/IntelligencePlatform"
        chmod(lockedFolder, 0)
        let locked = store(home: lockedHome)
        check(KnowledgeGraph.liveState(store: locked) == .unknown, "A database PrivacyDeck cannot read is unknown, not off")
        let lockedApply = KnowledgeGraph.apply(store: locked)
        check(!lockedApply.ok && lockedApply.needsFullDiskAccess, "Apply without access asks for Full Disk Access")
        let lockedRevert = KnowledgeGraph.revert(store: locked)
        check(!lockedRevert.ok && lockedRevert.needsFullDiskAccess, "Revert without access asks for Full Disk Access")
        check(KnowledgeGraph.needsFullDiskAccess(store: locked), "A locked store needs Full Disk Access")
        check(!KnowledgeGraph.needsFullDiskAccess(store: swiftStore), "A readable store does not need Full Disk Access")
        chmod(lockedFolder, 0o755)

        let sonoma = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        let current = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)
        let removed = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        check(FullDiskAccess.opensList(version: sonoma) && FullDiskAccess.opensList(version: current), "Full Disk Access opens directly before macOS 27.3")
        check(!FullDiskAccess.opensList(version: removed) && !FullDiskAccess.opensList(version: OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0)), "macOS 27.3 and later do not use the removed anchor")
        check(FullDiskAccess.settingsURL(version: current)?.absoluteString.contains("Privacy_AllFiles") == true, "The direct link names Full Disk Access")
        let later = FullDiskAccess.settingsURL(version: removed)?.absoluteString ?? ""
        check(later.contains("PrivacySecurity.extension") && !later.contains("Privacy_AllFiles"), "The later link stays on Privacy & Security")
        check(!FullDiskAccess.promptMessage(version: current).contains("Privacy & Security"), "The direct prompt does not send people hunting for the pane")
        check(FullDiskAccess.promptMessage(version: removed).contains("Privacy & Security") && FullDiskAccess.promptMessage(version: removed).contains("Full Disk Access"), "The later prompt names both steps")
        check(FullDiskAccess.buttonTitle(version: current) == "Open Full Disk Access", "The direct button names the list")
        check(FullDiskAccess.buttonTitle(version: removed) == "Open Privacy & Security", "The later button names the pane it can still open")
        check(FullDiskAccess.shouldPrompt(includesKnowledgeGraph: true, accessDenied: true, forTerminal: false), "An in-app graph run without access prompts")
        check(!FullDiskAccess.shouldPrompt(includesKnowledgeGraph: true, accessDenied: true, forTerminal: true), "A Terminal run is not blocked by the app's access")
        check(!FullDiskAccess.shouldPrompt(includesKnowledgeGraph: false, accessDenied: true, forTerminal: false), "Other settings do not ask for Full Disk Access")
        check(!FullDiskAccess.shouldPrompt(includesKnowledgeGraph: true, accessDenied: false, forTerminal: false), "Access already granted does not prompt")

        do {
            let index = try CatalogIndex.loadBundled()
            check(index.byID[KnowledgeGraph.tweakID] != nil, "The tweak is in the catalog")
            check(index.byID[KnowledgeGraph.tweakID]?.level == .strict, "The tweak is strict")
            check(index.byID[KnowledgeGraph.tweakID]?.isRevertible == true, "The tweak can be reverted")
            let code = index.byID[KnowledgeGraph.tweakID]?.code ?? ""
            // The Python builds the trigger name at runtime, so the script contains the prefix
            // and both ends of the program. A truncated embed fails one of these.
            check(
                code.contains("def parse_args") && code.contains("pkg_guard_") && code.contains("if __name__"),
                "The exported script contains the Python program (\(code.utf8.count) bytes)"
            )
            let exported = root.appendingPathComponent("exported.sh")
            try code.write(to: exported, atomically: true, encoding: .utf8)
            let bash = Process()
            bash.executableURL = URL(fileURLWithPath: "/bin/bash")
            bash.arguments = ["-n", exported.path]
            try bash.run()
            bash.waitUntilExit()
            check(bash.terminationStatus == 0, "The exported script is valid bash")
            let hardened = index.catalog.categories.isEmpty ? [] : BuiltInProfile.loadBundled()
            check(hardened.first { $0.id == "builtin.hardened" }?.tweakIDs.contains(KnowledgeGraph.tweakID) == true, "Hardened Mac includes the tweak")
            _ = index
        } catch {
            check(false, "Catalog loaded: \(error)")
        }

        chmod(lockedFolder, 0o755)
        try? FileManager.default.removeItem(at: root)
        print(failures == 0 ? "Knowledge graph self-test passed" : "Knowledge graph self-test FAILED (\(failures))")
        exit(failures == 0 ? 0 : 1)
    }

    private static func ip(_ home: String, _ name: String) -> String {
        home + "/Library/IntelligencePlatform/" + name
    }

    private static func store(home: String) -> KnowledgeGraph.Store {
        KnowledgeGraph.Store(
            folder: home + "/Library/IntelligencePlatform",
            biome: home + "/Library/Biome/databases/IntelligencePlatform.Entity/IntelligencePlatform.Entity.sqlite3"
        )
    }

    private static func makeFixture(home: String) -> Bool {
        let folder = home + "/Library/IntelligencePlatform"
        let artifact = folder + "/Artifacts/people"
        let confidence = folder + "/Artifacts/confidenceService"
        let biome = home + "/Library/Biome/databases/IntelligencePlatform.Entity"
        do {
            try FileManager.default.createDirectory(atPath: artifact, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: confidence, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: biome, withIntermediateDirectories: true)
        } catch { return false }
        let views = """
        CREATE TABLE viewConfigRecord (id INTEGER PRIMARY KEY, name TEXT, generationType TEXT);
        CREATE TABLE viewState (viewOrderedId INTEGER PRIMARY KEY, enabledStatus INTEGER);
        INSERT INTO viewConfigRecord VALUES (1, 'holidayEvent', 'sqlConnection');
        INSERT INTO viewConfigRecord VALUES (2, 'people', 'custom');
        INSERT INTO viewConfigRecord VALUES (3, 'AppsRecentlyFocused', 'biomeIncremental');
        INSERT INTO viewState VALUES (1, 0);
        INSERT INTO viewState VALUES (2, 0);
        INSERT INTO viewState VALUES (3, 0);
        """
        let graph = """
        CREATE TABLE stable_graph (subject TEXT, predicate TEXT, object TEXT);
        CREATE TABLE event_graph (subject TEXT, predicate TEXT, object TEXT);
        CREATE TABLE schemaMetadata (k TEXT);
        CREATE TABLE HolidayEvent (name TEXT);
        INSERT INTO stable_graph VALUES ('person', 'name', 'hidden');
        INSERT INTO event_graph VALUES ('event', 'title', 'hidden');
        INSERT INTO schemaMetadata VALUES ('v1');
        INSERT INTO HolidayEvent VALUES ('New Year');
        CREATE VIRTUAL TABLE stable_graph_fts USING fts5(object, content='stable_graph', content_rowid='rowid');
        INSERT INTO stable_graph_fts(stable_graph_fts) VALUES ('rebuild');
        CREATE TRIGGER "__stable_graph_fts_ad" AFTER DELETE ON stable_graph BEGIN
          INSERT INTO stable_graph_fts(stable_graph_fts, rowid, object) VALUES ('delete', old.rowid, old.object);
        END;
        """
        let keyvalue = """
        CREATE TABLE keyvalue (domain TEXT, key TEXT, value BLOB);
        INSERT INTO keyvalue VALUES ('VisionSignals.Face', 'a', 'hidden');
        INSERT INTO keyvalue VALUES ('Pipeline', 'a', 'keep');
        """
        let people = "CREATE TABLE people (id INTEGER); INSERT INTO people VALUES (1);"
        let source = "CREATE TABLE sourceConfidence (id INTEGER); INSERT INTO sourceConfidence VALUES (7);"
        let entity = """
        CREATE TABLE Person (id INTEGER);
        CREATE TABLE SportsTeams (id INTEGER);
        CREATE TABLE Alias (id INTEGER PRIMARY KEY, name TEXT);
        INSERT INTO Person VALUES (1);
        INSERT INTO SportsTeams VALUES (4);
        INSERT INTO Alias VALUES (1, 'secretmarkerxyz');
        CREATE VIRTUAL TABLE Alias_fts USING fts5(name, content='Alias', content_rowid='id', tokenize='unicode61');
        INSERT INTO Alias_fts(Alias_fts) VALUES ('rebuild');
        CREATE TRIGGER "__Alias_fts_ai" AFTER INSERT ON "Alias" BEGIN
          INSERT INTO "Alias_fts"("rowid", "name") VALUES (new."id", new."name");
        END;
        CREATE TRIGGER "__Alias_fts_ad" AFTER DELETE ON "Alias" BEGIN
          INSERT INTO "Alias_fts"("Alias_fts", "rowid", "name") VALUES ('delete', old."id", old."name");
        END;
        PRAGMA writable_schema=ON;
        UPDATE sqlite_master SET sql = replace(sql, 'unicode61', 'unicode61wrapper') WHERE name = 'Alias_fts';
        PRAGMA writable_schema=RESET;
        """
        return exec(folder + "/views.db", views)
            && exec(folder + "/graph.db", graph)
            && exec(folder + "/keyvalue.db", keyvalue)
            && exec(artifact + "/people.db", people)
            && exec(confidence + "/sourceConfidence.db", source)
            && exec(biome + "/IntelligencePlatform.Entity.sqlite3", entity)
    }

    private static func checkFixture(home: String, off: Bool, check: (Bool, String) -> Void, label: String) {
        let folder = home + "/Library/IntelligencePlatform/"
        let biome = home + "/Library/Biome/databases/IntelligencePlatform.Entity/IntelligencePlatform.Entity.sqlite3"
        check(query(file: folder + "views.db", "SELECT enabledStatus FROM viewState WHERE viewOrderedId = 2;") == "1", "\(label) turned the personal view off")
        check(query(file: folder + "views.db", "SELECT enabledStatus FROM viewState WHERE viewOrderedId = 1;") == "0", "\(label) left holidays on")
        check(query(file: folder + "views.db", "SELECT enabledStatus FROM viewState WHERE viewOrderedId = 3;") == "0", "\(label) left Biome's own indexes on")
        check(query(file: folder + "graph.db", "SELECT count(*) FROM stable_graph;") == "0", "\(label) cleared stored facts")
        check(query(file: folder + "graph.db", "SELECT count(*) FROM sqlite_master WHERE name = '__stable_graph_fts_ad';") == "1", "\(label) left the ordinary search trigger in place")
        check(query(file: folder + "graph.db", "SELECT count(*) FROM schemaMetadata;") == "1", "\(label) left graph bookkeeping in place")
        check(query(file: folder + "graph.db", "SELECT count(*) FROM HolidayEvent;") == "1", "\(label) left holiday rows in the graph")
        check(query(file: folder + "keyvalue.db", "SELECT count(*) FROM keyvalue WHERE domain LIKE 'VisionSignals%';") == "0", "\(label) cleared face records")
        check(query(file: folder + "keyvalue.db", "SELECT count(*) FROM keyvalue WHERE domain = 'Pipeline';") == "1", "\(label) left pipeline bookkeeping")
        check(query(file: folder + "Artifacts/people/people.db", "SELECT count(*) FROM people;") == "0", "\(label) cleared the people artifact")
        check(query(file: folder + "Artifacts/confidenceService/sourceConfidence.db", "SELECT count(*) FROM sourceConfidence;") == "1", "\(label) left source confidence")
        check(query(file: biome, "SELECT count(*) FROM Person;") == "0", "\(label) cleared Biome people")
        check(query(file: biome, "SELECT count(*) FROM SportsTeams;") == "1", "\(label) left Biome sports teams")
        check(query(file: biome, "SELECT count(*) FROM Alias;") == "0", "\(label) cleared rows behind a private search index")
        check(query(file: biome, "SELECT count(*) FROM sqlite_master WHERE name = '__Alias_fts_ad';") == "1", "\(label) put the private search trigger back")
        check(!fileContains(biome, "secretmarkerxyz"), "\(label) removed the deleted text from the database file")
        _ = off
        // A later insert is ignored, and turning the view back on by hand does not stick.
        _ = exec(folder + "graph.db", "INSERT INTO stable_graph VALUES ('x','y','z');")
        _ = exec(folder + "views.db", "UPDATE viewState SET enabledStatus = 0 WHERE viewOrderedId = 2;")
        _ = exec(folder + "keyvalue.db", "INSERT INTO keyvalue VALUES ('VisionSignals.Face', 'b', 'nope');")
        check(query(file: folder + "graph.db", "SELECT count(*) FROM stable_graph;") == "0", "\(label) ignores a new fact")
        check(query(file: folder + "views.db", "SELECT enabledStatus FROM viewState WHERE viewOrderedId = 2;") == "1", "\(label) keeps the personal view off")
        check(query(file: folder + "keyvalue.db", "SELECT count(*) FROM keyvalue WHERE domain LIKE 'VisionSignals%';") == "0", "\(label) ignores a new face record")
        // The guard would swallow this insert. Drop it, put the stock tokenizer name back,
        // and confirm a later write is indexed. That is the index the daemon opens.
        let reindexed = exec(biome, """
        PRAGMA writable_schema=ON;
        UPDATE sqlite_master SET sql = replace(sql, 'unicode61wrapper', 'unicode61') WHERE name = 'Alias_fts';
        PRAGMA writable_schema=RESET;
        DROP TRIGGER IF EXISTS "pkg_guard_Alias";
        INSERT INTO Alias VALUES (2, 'afterclearname');
        """)
        check(reindexed && query(file: biome, "SELECT rowid FROM Alias_fts WHERE Alias_fts MATCH 'afterclearname';") == "2", "\(label) left a search index that can be written again")
        check(!fileContains(biome, "secretmarkerxyz"), "\(label) kept the deleted text out after a later write")
    }

    private static func fileContains(_ path: String, _ needle: String) -> Bool {
        guard let bytes = needle.data(using: .utf8) else { return false }
        for suffix in ["", "-wal"] {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path + suffix)) else { continue }
            if data.range(of: bytes) != nil { return true }
        }
        return false
    }

    private static func query(file: String, _ sql: String) -> String {
        sqlite(file, sql)
    }

    private static func exec(_ path: String, _ sql: String) -> Bool {
        sqlite(path, sql, allowCreate: true) != "ERROR"
    }

    @discardableResult
    private static func sqlite(_ path: String, _ sql: String, allowCreate: Bool = false) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [path]
        let input = Pipe()
        let output = Pipe()
        let error = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        do { try process.run() } catch { return "ERROR" }
        input.fileHandleForWriting.write(Data(sql.utf8))
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        let err = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if process.terminationStatus != 0 || !err.isEmpty { return "ERROR" }
        let text = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        _ = allowCreate
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func runPython(_ command: String, home: String) -> (status: Int32, out: String, err: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        let script: String
        do { script = try KnowledgeGraph.pythonURL().path } catch { return (1, "", error.localizedDescription) }
        process.arguments = [script, command, home]
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        do { try process.run() } catch { return (1, "", error.localizedDescription) }
        process.waitUntilExit()
        let out = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines), err.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
#endif
