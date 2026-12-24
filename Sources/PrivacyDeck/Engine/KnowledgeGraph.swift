import Foundation
import SQLite3

/// Turns off the personal knowledge graph macOS keeps in ~/Library/IntelligencePlatform.
///
/// Each slice of the graph is a view. `enabledStatus` 0 means the view is on, observed on
/// macOS 27.2.1 (26B131) while the store was still being written. Personal
/// views are set to 1, and triggers keep the pipeline from turning them back on.
/// Holidays, sports teams, world knowledge, source confidence, and Biome's own indexes stay.
/// The deleted rows are not kept. Revert lets collection start again from empty.
///
/// Keep the view list, table list, and trigger prefix in step with knowledge-graph.py.
enum KnowledgeGraph {
    static let tweakID = "Disable personal knowledge graph"
    static let triggerPrefix = "pkg_guard_"

    static let publicViews = [
        "sportsTeams", "holidayEvent", "sourceConfidence", "initializeGlobalKnowledgeAssets",
    ]
    static let bookkeeping: Set<String> = [
        "schemaMetadata", "phase_status", "construction_phase_status", "progress_tokens",
        "construction_progress_tokens", "graph_state", "configs", "grdb_migrations",
    ]
    static let publicTables: Set<String> = ["HolidayEvent", "SportsTeams"]

    struct Store: Sendable {
        var folder: String
        var biome: String

        static var live: Store {
            let home = NSHomeDirectory()
            return Store(
                folder: home + "/Library/IntelligencePlatform",
                biome: home + "/Library/Biome/databases/IntelligencePlatform.Entity/IntelligencePlatform.Entity.sqlite3"
            )
        }
    }

    struct Outcome: Sendable {
        var ok: Bool
        var message: String
    }

    private static let detailLock = NSLock()
    private static var detail = ""

    /// One line about the last probe, for the inspector. Set on every `liveState` call.
    static var statusDetail: String {
        detailLock.lock()
        defer { detailLock.unlock() }
        return detail
    }

    static func isNative(_ id: String) -> Bool { id == tweakID }

    static func liveState(store: Store = .live) -> LiveState {
        let (state, text) = readState(store)
        detailLock.lock()
        detail = text
        detailLock.unlock()
        return state
    }

    static func apply(store: Store = .live) -> Outcome {
        switch access(store.folder) {
        case .denied:
            return Outcome(ok: false, message: deniedMessage)
        case .missing:
            return Outcome(ok: false, message: "macOS has not built a personal knowledge graph for this account.")
        case .ok:
            break
        }
        do {
            try applyViews(store.folder)
            try clearDatabaseIfPresent(store.folder + "/graph.db")
            try clearKeyValue(store.folder)
            for path in artifactDatabases(store.folder) + biomeDatabases(store.biome) {
                try clearDatabaseIfPresent(path)
            }
            return Outcome(
                ok: true,
                message: "Turned personal views off and cleared the stored personal rows. Holidays, sports, and world knowledge were left in place."
            )
        } catch {
            return Outcome(ok: false, message: error.localizedDescription)
        }
    }

    static func revert(store: Store = .live) -> Outcome {
        switch access(store.folder) {
        case .denied:
            return Outcome(ok: false, message: deniedMessage)
        case .missing:
            return Outcome(ok: true, message: "Nothing to turn back on.")
        case .ok:
            break
        }
        do {
            let views = try SQLDB(store.folder + "/views.db", write: true)
            try views.transaction {
                try dropGuards(views)
                try views.run("UPDATE viewState SET enabledStatus = 0 WHERE viewOrderedId IN (\(personalViewsSQL()))")
            }
            views.checkpoint()
            for path in [store.folder + "/graph.db", store.folder + "/keyvalue.db"] + artifactDatabases(store.folder) + biomeDatabases(store.biome) {
                guard FileManager.default.fileExists(atPath: path) else { continue }
                let db = try SQLDB(path, write: true)
                try db.transaction { try dropGuards(db) }
            }
            return Outcome(ok: true, message: "Turned personal views back on and removed the guards. The deleted rows are not restored.")
        } catch {
            return Outcome(ok: false, message: error.localizedDescription)
        }
    }

    /// Bash that runs the bundled Python as the console user. Used for exported scripts.
    static func shell(command: String) -> String {
        var source = (try? String(contentsOf: pythonURL(), encoding: .utf8)) ?? ""
        if !source.hasSuffix("\n") { source += "\n" }
        return """
        kg_user="${SUDO_USER:-$(/usr/bin/stat -f '%Su' /dev/console)}"
        kg_home="$(/usr/bin/dscl . -read "/Users/${kg_user}" NFSHomeDirectory | /usr/bin/awk '{print $2}')"
        kg_cmd=$(cat <<'KG_PY'
        \(source)
        KG_PY
        )
        if [ "$(/usr/bin/id -u)" -eq 0 ]; then
            printf '%s\\n' "$kg_cmd" | /usr/bin/sudo -H -u "$kg_user" /usr/bin/python3 - "$kg_home" \(command)
        else
            printf '%s\\n' "$kg_cmd" | /usr/bin/python3 - "$kg_home" \(command)
        fi
        """
    }

    static func pythonURL() throws -> URL {
        guard let url = Bundle.module.url(forResource: "knowledge-graph", withExtension: "py") else {
            throw GraphFailure("The knowledge graph script is missing from the app.")
        }
        return url
    }

    // MARK: - State

    private static let deniedMessage = "PrivacyDeck needs Full Disk Access to change this. Turn it on in System Settings > Privacy & Security > Full Disk Access, then run this again. A script run in Terminal needs Full Disk Access on Terminal instead."

    private static func readState(_ store: Store) -> (LiveState, String) {
        switch access(store.folder) {
        case .missing:
            return (.inactive, "macOS has not built a personal knowledge graph for this account.")
        case .denied:
            return (.unknown, deniedMessage)
        case .ok:
            break
        }
        do {
            let views = try SQLDB(store.folder + "/views.db", write: false)
            let stillOn = try views.int("SELECT count(*) FROM viewState WHERE enabledStatus = 0 AND viewOrderedId IN (\(personalViewsSQL()))")
            let guards = try views.strings("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE '\(triggerPrefix)views_%'").count
            if stillOn > 0 || guards < 2 {
                return (.inactive, "The personal knowledge graph is still being built.")
            }
            let graphPath = store.folder + "/graph.db"
            if FileManager.default.fileExists(atPath: graphPath) {
                let graph = try SQLDB(graphPath, write: false)
                for table in ["stable_graph", "event_graph"] where try tableExists(graph, table) {
                    if try graph.int("SELECT count(*) FROM \(quote(table))") > 0 {
                        return (.inactive, "Personal facts are still stored in the graph.")
                    }
                    let names = try graph.strings("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE '\(triggerPrefix)%'")
                    if !names.contains(triggerPrefix + table) {
                        return (.inactive, "The graph can still accept new personal rows.")
                    }
                }
            }
            let keyPath = store.folder + "/keyvalue.db"
            if FileManager.default.fileExists(atPath: keyPath) {
                let keyvalue = try SQLDB(keyPath, write: false)
                if try keyvalue.int("SELECT count(*) FROM keyvalue WHERE \(keyValuePredicate("domain"))") > 0 {
                    return (.inactive, "Face and relationship records are still stored.")
                }
                let names = try keyvalue.strings("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE '\(triggerPrefix)%'")
                if !names.contains(triggerPrefix + "keyvalue") {
                    return (.inactive, "New face records can still be stored.")
                }
            }
            for path in artifactDatabases(store.folder) + biomeDatabases(store.biome) {
                let db = try SQLDB(path, write: false)
                for table in try dataTables(db) where try db.int("SELECT count(*) FROM \(quote(table))") > 0 {
                    return (.inactive, "Personal rows are still stored beside the graph.")
                }
            }
        } catch {
            return (.unknown, "Could not read the knowledge graph: \(error.localizedDescription)")
        }
        return (.active, "Personal views are off and the stored personal rows are gone.")
    }

    // MARK: - Changes

    private static func applyViews(_ folder: String) throws {
        let db = try SQLDB(folder + "/views.db", write: true)
        let personal = personalViewsSQL()
        try db.transaction {
            for (suffix, event) in [("insert", "INSERT"), ("update", "UPDATE OF enabledStatus")] {
                try db.run("""
                CREATE TRIGGER IF NOT EXISTS \(quote(triggerPrefix + "views_" + suffix)) AFTER \(event) ON viewState
                WHEN NEW.enabledStatus = 0 AND NEW.viewOrderedId IN (\(personal))
                BEGIN
                    UPDATE viewState SET enabledStatus = 1 WHERE viewOrderedId = NEW.viewOrderedId;
                END
                """)
            }
            try db.run("UPDATE viewState SET enabledStatus = 1 WHERE viewOrderedId IN (\(personal))")
        }
        db.checkpoint()
    }

    private static func clearDatabaseIfPresent(_ path: String) throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        let db = try SQLDB(path, write: true)
        try db.transaction {
            for table in try dataTables(db) {
                try db.run("""
                CREATE TRIGGER IF NOT EXISTS \(quote(triggerPrefix + table)) BEFORE INSERT ON \(quote(table))
                BEGIN SELECT RAISE(IGNORE); END
                """)
            }
            try emptyTables(db)
        }
        db.checkpoint()
    }

    private static func clearKeyValue(_ folder: String) throws {
        let path = folder + "/keyvalue.db"
        guard FileManager.default.fileExists(atPath: path) else { return }
        let db = try SQLDB(path, write: true)
        try db.transaction {
            try db.run("""
            CREATE TRIGGER IF NOT EXISTS \(quote(triggerPrefix + "keyvalue")) BEFORE INSERT ON keyvalue
            WHEN \(keyValuePredicate("NEW.domain"))
            BEGIN SELECT RAISE(IGNORE); END
            """)
            try db.run("DELETE FROM keyvalue WHERE \(keyValuePredicate("domain"))")
        }
        db.checkpoint()
    }

    private static func emptyTables(_ db: SQLDB) throws {
        let tables = try dataTables(db)
        let indexes = try db.strings("SELECT name FROM sqlite_master WHERE sql LIKE 'CREATE VIRTUAL TABLE%fts5%'")
        func rebuild() throws {
            for index in indexes {
                try db.run("INSERT INTO \(quote(index))(\(quote(index))) VALUES ('rebuild')")
            }
        }
        try? rebuild()
        for table in tables {
            try db.run("DELETE FROM \(quote(table))")
        }
        do { try rebuild() } catch {
            throw GraphFailure("Could not refresh a search index: \(error.localizedDescription)")
        }
    }

    private static func dropGuards(_ db: SQLDB) throws {
        let names = try db.strings("SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE '\(triggerPrefix)%'")
        for name in names {
            try db.run("DROP TRIGGER IF EXISTS \(quote(name))")
        }
    }

    // MARK: - Paths and policy

    private enum Access { case ok, missing, denied }

    private static func access(_ folder: String) -> Access {
        var info = stat()
        if stat(folder, &info) != 0 { return errno == ENOENT ? .missing : .denied }
        let folderFD = open(folder, O_RDONLY)
        if folderFD < 0 { return errno == ENOENT ? .missing : .denied }
        close(folderFD)
        let views = folder + "/views.db"
        if stat(views, &info) != 0 { return .missing }
        let viewsFD = open(views, O_RDONLY)
        if viewsFD < 0 { return .denied }
        close(viewsFD)
        return .ok
    }

    static func personalViewsSQL() -> String {
        let names = publicViews.map { "'" + $0.replacingOccurrences(of: "'", with: "''") + "'" }.joined(separator: ", ")
        return """
        SELECT id FROM viewConfigRecord \
        WHERE ifnull(generationType, '') != 'biomeIncremental' \
        AND ifnull(name, '') NOT IN (\(names))
        """
    }

    private static func keyValuePredicate(_ column: String) -> String {
        """
        \(column) LIKE 'VisionSignals%'
        OR \(column) LIKE 'Entity%'
        OR \(column) IN (
            'RelationshipAliasKV',
            'IdentifierRelationshipKV',
            'photosPersonEntityHistograms',
            'personEntityHistograms',
            'loiEntityHistograms',
            'currentWiFiContext',
            'currentSpecificGeoHashContext',
            'currentLOIContext',
            'currentCoarseGeoHashContext'
        )
        """
    }

    private static func dataTables(_ db: SQLDB) throws -> [String] {
        try db.strings("""
        SELECT name FROM pragma_table_list
        WHERE schema = 'main' AND type = 'table'
          AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%'
        """).filter { name in
            !name.contains("_fts") && !bookkeeping.contains(name) && !publicTables.contains(name)
        }
    }

    private static func tableExists(_ db: SQLDB, _ name: String) throws -> Bool {
        try db.int("SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '\(name.replacingOccurrences(of: "'", with: "''"))'") == 1
    }

    static func artifactDatabases(_ folder: String) -> [String] {
        let root = folder + "/Artifacts"
        guard let enumerator = FileManager.default.enumerator(atPath: root) else { return [] }
        var paths: [String] = []
        for case let name as String in enumerator {
            if !(name.hasSuffix(".db") || name.hasSuffix(".sqlite") || name.hasSuffix(".sqlite3")) { continue }
            if name.contains("sourceConfidence") { continue }
            paths.append(root + "/" + name)
        }
        return paths.sorted()
    }

    static func biomeDatabases(_ biome: String) -> [String] {
        var paths: [String] = []
        if FileManager.default.fileExists(atPath: biome) { paths.append(biome) }
        let url = URL(fileURLWithPath: biome)
        let sibling = url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-fullRebuild")
            .appendingPathExtension(url.pathExtension)
        if FileManager.default.fileExists(atPath: sibling.path) { paths.append(sibling.path) }
        return paths
    }

    static func quote(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

private struct GraphFailure: LocalizedError {
    var message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// A small SQLite connection. Busy waits are long enough for the daemon to finish a write.
private final class SQLDB {
    private var handle: OpaquePointer?

    init(_ path: String, write: Bool) throws {
        let flags = write ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else { throw failure() }
        sqlite3_busy_timeout(handle, write ? 20_000 : 2_000)
    }

    deinit { sqlite3_close(handle) }

    func run(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try body()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    /// The row changes are already committed. Vacuum failing must not report the change as failed.
    func checkpoint() {
        for sql in ["PRAGMA wal_checkpoint(TRUNCATE)", "VACUUM", "PRAGMA wal_checkpoint(TRUNCATE)"] {
            if sqlite3_exec(handle, sql, nil, nil, nil) != SQLITE_OK { return }
        }
    }

    func int(_ sql: String) throws -> Int {
        Int(try strings(sql).first ?? "") ?? 0
    }

    func strings(_ sql: String) throws -> [String] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw failure() }
        defer { sqlite3_finalize(statement) }
        var rows: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let text = sqlite3_column_text(statement, 0) {
                    rows.append(String(cString: text))
                } else {
                    rows.append("")
                }
            case SQLITE_DONE:
                return rows
            default:
                throw failure()
            }
        }
    }

    private func failure() -> GraphFailure {
        GraphFailure(String(cString: sqlite3_errmsg(handle)))
    }
}
