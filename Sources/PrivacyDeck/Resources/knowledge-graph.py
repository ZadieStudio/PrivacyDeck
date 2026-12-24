#!/usr/bin/env python3
"""Turn off the macOS personal knowledge graph and delete the personal rows it stored.

The graph lives in ~/Library/IntelligencePlatform. Each slice is a view in views.db.
enabledStatus 0 means that view is on. This script sets the personal views to 1 and
adds triggers so the pipeline cannot turn them back on. Holidays, sports teams,
world-knowledge assets, source confidence, and Biome's own indexes stay on.

Run as the console user. A root process would leave the database files owned by root.

    knowledge-graph.py apply [home]
    knowledge-graph.py revert [home]
    knowledge-graph.py state [home]

home is the console user's home directory. When the script is piped to
``python3 - <home> <command>``, the arguments are reversed and that works too.
"""

import os
import sqlite3
import sys

# Keep these lists in step with KnowledgeGraph.swift.
PUBLIC_VIEWS = (
    "sportsTeams",
    "holidayEvent",
    "sourceConfidence",
    "initializeGlobalKnowledgeAssets",
)
BOOKKEEPING = {
    "schemaMetadata",
    "phase_status",
    "construction_phase_status",
    "progress_tokens",
    "construction_progress_tokens",
    "graph_state",
    "configs",
    "grdb_migrations",
}
# Content tables that hold Apple's public data, not the person using the Mac.
PUBLIC_TABLES = {"HolidayEvent", "SportsTeams"}
TRIGGER = "pkg_guard_"
def keyvalue_predicate(column):
    """column is ``domain`` for a DELETE and ``NEW.domain`` inside a trigger."""
    return """
%s LIKE 'VisionSignals%%'
OR %s LIKE 'Entity%%'
OR %s IN (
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
""" % (column, column, column)


class GraphError(Exception):
    pass


def parse_args(argv):
    commands = {"apply", "revert", "state"}
    args = argv[1:]
    if args and args[0] in commands:
        command = args[0]
        home = args[1] if len(args) > 1 else os.environ.get("HOME", "")
    elif len(args) >= 2 and args[1] in commands:
        home, command = args[0], args[1]
    else:
        raise GraphError("Usage: knowledge-graph.py apply|revert|state [home]")
    if not home:
        raise GraphError("Could not tell whose home directory to edit.")
    return command, os.path.abspath(home)


def store_paths(home):
    folder = os.path.join(home, "Library", "IntelligencePlatform")
    biome_dir = os.path.join(
        home, "Library", "Biome", "databases", "IntelligencePlatform.Entity"
    )
    biome = os.path.join(biome_dir, "IntelligencePlatform.Entity.sqlite3")
    return folder, biome


def access(folder):
    """ok, missing, or denied. missing means macOS has not built the graph."""
    if not os.path.exists(folder):
        return "missing"
    try:
        fd = os.open(folder, os.O_RDONLY)
        os.close(fd)
    except PermissionError:
        return "denied"
    views = os.path.join(folder, "views.db")
    if not os.path.exists(views):
        return "missing"
    try:
        fd = os.open(views, os.O_RDONLY)
        os.close(fd)
    except PermissionError:
        return "denied"
    return "ok"


def connect(path, write):
    if write:
        db = sqlite3.connect(path, timeout=20)
    else:
        db = sqlite3.connect(f"file:{path}?mode=ro", uri=True, timeout=2)
    db.execute("PRAGMA busy_timeout=%d" % (20000 if write else 2000))
    return db


def q(name):
    return '"' + name.replace('"', '""') + '"'


def personal_views_sql():
    names = ", ".join("'" + name.replace("'", "''") + "'" for name in PUBLIC_VIEWS)
    return (
        "SELECT id FROM viewConfigRecord "
        "WHERE ifnull(generationType, '') != 'biomeIncremental' "
        "AND ifnull(name, '') NOT IN (%s)" % names
    )


def data_tables(db):
    rows = db.execute(
        """
        SELECT name, type FROM pragma_table_list
        WHERE schema = 'main'
          AND name NOT LIKE 'sqlite_%'
          AND name NOT LIKE 'grdb_%'
        """
    ).fetchall()
    tables = []
    for name, kind in rows:
        if kind != "table":
            continue
        if "_fts" in name:
            continue
        if name in BOOKKEEPING or name in PUBLIC_TABLES:
            continue
        tables.append(name)
    return tables


def trigger_names(db, like):
    return [
        row[0]
        for row in db.execute(
            "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE ?",
            (like,),
        )
    ]


def locate_option(sql, option):
    """Find an fts5 option.

    Returns (comma index, value start, value end, raw value). The value span
    includes its quotes. ``content`` must not match ``content_rowid``.
    The same scan is in KnowledgeGraph.swift.
    """
    lower = sql.lower()
    token = option.lower()
    i = 0
    while True:
        j = lower.find(token, i)
        if j < 0:
            return None
        end = j + len(token)
        if end < len(sql) and (sql[end].isalnum() or sql[end] == "_"):
            i = j + 1
            continue
        comma = j - 1
        while comma >= 0 and sql[comma].isspace():
            comma -= 1
        if comma < 0 or sql[comma] != ",":
            i = j + 1
            continue
        p = end
        while p < len(sql) and sql[p].isspace():
            p += 1
        if p >= len(sql) or sql[p] != "=":
            i = j + 1
            continue
        p += 1
        while p < len(sql) and sql[p].isspace():
            p += 1
        if p >= len(sql):
            return None
        if sql[p] in "'\"":
            quote = sql[p]
            start = p
            p += 1
            raw_start = p
            while p < len(sql) and sql[p] != quote:
                p += 1
            raw = sql[raw_start:p]
            value_end = p + 1 if p < len(sql) else p
            return comma, start, value_end, raw
        start = p
        while p < len(sql) and sql[p] not in ",)":
            p += 1
        return comma, start, p, sql[start:p].strip()


def option_value(sql, option):
    found = locate_option(sql, option)
    if found is None:
        return None
    return found[3]


def strip_option(sql, option):
    found = locate_option(sql, option)
    if found is None:
        return sql
    comma, _start, value_end, _raw = found
    return sql[:comma] + sql[value_end:]


def template_sql(sql):
    """A copy of an fts5 statement that stock SQLite can create.

    Apple's ``unicode61wrapper`` tokenizer is not in the system library. The
    empty index records do not depend on it. Dropping the content table from
    the copy avoids needing that table in the temporary database.
    """
    found = locate_option(sql, "tokenize")
    if found is None:
        raise GraphError("Could not clear a search index that uses a private tokenizer.")
    _comma, start, value_end, _raw = found
    sql = sql[:start] + "'unicode61'" + sql[value_end:]
    return strip_option(strip_option(sql, "content_rowid"), "content")


def empty_index_blobs(create_sql):
    mem = sqlite3.connect(":memory:")
    try:
        mem.execute(template_sql(create_sql))
        name = mem.execute(
            "SELECT name FROM sqlite_master WHERE sql LIKE 'CREATE VIRTUAL TABLE%fts5%'"
        ).fetchone()[0]
        mem.execute("INSERT INTO %s(%s) VALUES ('rebuild')" % (q(name), q(name)))
        rows = dict(
            mem.execute("SELECT id, block FROM %s WHERE id IN (1, 10)" % q(name + "_data"))
        )
    except sqlite3.DatabaseError as error:
        raise GraphError("Could not clear a search index that uses a private tokenizer: %s" % error)
    if 1 not in rows or 10 not in rows:
        raise GraphError("Could not clear a search index that uses a private tokenizer.")
    return rows[1], rows[10]


def leaves_public_index(sql):
    content = option_value(sql, "content")
    return bool(content) and (content in PUBLIC_TABLES or content in BOOKKEEPING)


def sync_triggers(rows, index):
    quoted = '"' + index.replace('"', '""') + '"'
    prefix = "__" + index + "_"
    return [
        (name, sql)
        for name, sql in rows
        if sql and (name.startswith(prefix) or quoted in sql)
    ]


def shadow_exists(db, name):
    return db.execute("SELECT 1 FROM sqlite_master WHERE name = ?", (name,)).fetchone() is not None


def allow_shadow_writes(db):
    """Let this connection write fts5 shadow tables.

    SQLite 3.54 rejects those writes until SQLITE_DBCONFIG_WRITABLE_SCHEMA is on.
    The PRAGMA for it is ignored on the system Python, so set it through the C API.
    Python 3.12 and later expose setconfig. The system Python is 3.9, whose
    connection object stores the sqlite3 pointer just after the object header.
    """
    if hasattr(db, "setconfig"):
        db.setconfig(1010, False)
        db.setconfig(1011, True)
        return
    import ctypes
    import ctypes.util

    library = ctypes.util.find_library("sqlite3") or "libsqlite3.dylib"
    lib = ctypes.CDLL(library)
    config = ctypes.CFUNCTYPE(
        ctypes.c_int,
        ctypes.c_void_p,
        ctypes.c_int,
        ctypes.c_int,
        ctypes.POINTER(ctypes.c_int),
    )(("sqlite3_db_config", lib))
    # CPython 3.9 stores the sqlite3 pointer immediately after the object header.
    handle = ctypes.c_void_p.from_address(id(db) + 16).value
    current = ctypes.c_int()
    config(handle, 1010, 0, ctypes.byref(current))
    config(handle, 1011, 1, ctypes.byref(current))


def clear_index_without_tokenizer(db, index, create_sql):
    allow_shadow_writes(db)
    averages, structure = empty_index_blobs(create_sql)
    for suffix in ("_data", "_idx", "_docsize", "_content"):
        shadow = index + suffix
        if not shadow_exists(db, shadow):
            continue
        db.execute("DELETE FROM %s" % q(shadow))
        if suffix == "_data":
            db.execute("INSERT INTO %s(id, block) VALUES (1, ?)" % q(shadow), (sqlite3.Binary(averages),))
            db.execute(
                "INSERT INTO %s(id, block) VALUES (10, ?)" % q(shadow),
                (sqlite3.Binary(structure),),
            )


def missing_tokenizer(error):
    return "no such tokenizer" in str(error).lower()


def empty_tables(db):
    """Delete personal rows and empty every search index.

    A missing tokenizer used to abort the delete: the index triggers insert
    into the virtual table, and system SQLite cannot open it. For those
    indexes, drop the triggers, delete the rows, write the empty index
    records, and put the triggers back so the daemon can index later.
    """
    tables = data_tables(db)
    indexes = db.execute(
        "SELECT name, ifnull(sql, '') FROM sqlite_master WHERE sql LIKE 'CREATE VIRTUAL TABLE%fts5%'"
    ).fetchall()
    triggers = db.execute(
        "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' AND sql IS NOT NULL"
    ).fetchall()
    blind = []
    plain = []
    for name, sql in indexes:
        if leaves_public_index(sql):
            continue
        try:
            db.execute("INSERT INTO %s(%s) VALUES ('rebuild')" % (q(name), q(name)))
            plain.append(name)
        except sqlite3.DatabaseError as error:
            if missing_tokenizer(error):
                blind.append((name, sql))
            else:
                plain.append(name)
    saved = []
    for name, _sql in blind:
        for trigger_name, trigger_sql in sync_triggers(triggers, name):
            db.execute("DROP TRIGGER IF EXISTS %s" % q(trigger_name))
            saved.append(trigger_sql)
    for table in tables:
        db.execute("DELETE FROM %s" % q(table))
    for name, sql in blind:
        clear_index_without_tokenizer(db, name, sql)
    for trigger_sql in saved:
        db.execute(trigger_sql)
    try:
        for name in plain:
            db.execute("INSERT INTO %s(%s) VALUES ('rebuild')" % (q(name), q(name)))
    except sqlite3.DatabaseError as error:
        raise GraphError("Could not refresh a search index: %s" % error)


def install_ignore_triggers(db):
    for table in data_tables(db):
        name = TRIGGER + table
        db.execute(
            "CREATE TRIGGER IF NOT EXISTS %s BEFORE INSERT ON %s "
            "BEGIN SELECT RAISE(IGNORE); END" % (q(name), q(table))
        )


def checkpoint(db):
    # The delete is already committed. A locked file should not undo that.
    for sql in ("PRAGMA wal_checkpoint(TRUNCATE)", "VACUUM", "PRAGMA wal_checkpoint(TRUNCATE)"):
        try:
            db.execute(sql)
        except sqlite3.DatabaseError:
            return


def apply_views(folder):
    db = connect(os.path.join(folder, "views.db"), write=True)
    try:
        personal = personal_views_sql()
        db.execute("BEGIN IMMEDIATE")
        for suffix, event in (
            ("insert", "INSERT"),
            ("update", "UPDATE OF enabledStatus"),
        ):
            db.execute(
                """
                CREATE TRIGGER IF NOT EXISTS %s AFTER %s ON viewState
                WHEN NEW.enabledStatus = 0 AND NEW.viewOrderedId IN (%s)
                BEGIN
                    UPDATE viewState SET enabledStatus = 1
                    WHERE viewOrderedId = NEW.viewOrderedId;
                END
                """
                % (q(TRIGGER + "views_" + suffix), event, personal)
            )
        db.execute(
            "UPDATE viewState SET enabledStatus = 1 WHERE viewOrderedId IN (%s)" % personal
        )
        db.execute("COMMIT")
        checkpoint(db)
    finally:
        db.close()


def apply_graph(path):
    if not os.path.exists(path):
        return
    db = connect(path, write=True)
    try:
        db.execute("BEGIN IMMEDIATE")
        install_ignore_triggers(db)
        empty_tables(db)
        db.execute("COMMIT")
        checkpoint(db)
    finally:
        db.close()


def apply_keyvalue(folder):
    path = os.path.join(folder, "keyvalue.db")
    if not os.path.exists(path):
        return
    db = connect(path, write=True)
    try:
        db.execute("BEGIN IMMEDIATE")
        db.execute(
            "CREATE TRIGGER IF NOT EXISTS %s BEFORE INSERT ON keyvalue "
            "WHEN %s BEGIN SELECT RAISE(IGNORE); END"
            % (q(TRIGGER + "keyvalue"), keyvalue_predicate("NEW.domain"))
        )
        db.execute("DELETE FROM keyvalue WHERE %s" % keyvalue_predicate("domain"))
        db.execute("COMMIT")
        checkpoint(db)
    finally:
        db.close()


def artifact_dbs(folder):
    root = os.path.join(folder, "Artifacts")
    found = []
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            if not name.endswith((".db", ".sqlite", ".sqlite3")):
                continue
            path = os.path.join(dirpath, name)
            if "sourceConfidence" in path:
                continue
            found.append(path)
    return sorted(found)


def biome_dbs(biome):
    paths = []
    if os.path.exists(biome):
        paths.append(biome)
    folder, name = os.path.split(biome)
    stem, ext = os.path.splitext(name)
    sibling = os.path.join(folder, stem + "-fullRebuild" + ext)
    if os.path.exists(sibling):
        paths.append(sibling)
    return paths


def apply_store(folder, biome):
    notes = []
    apply_views(folder)
    notes.append("Turned personal views off.")
    apply_graph(os.path.join(folder, "graph.db"))
    notes.append("Cleared the stored graph.")
    apply_keyvalue(folder)
    for path in artifact_dbs(folder):
        apply_graph(path)
    for path in biome_dbs(biome):
        apply_graph(path)
    notes.append("Cleared personal rows in the related databases. Holidays, sports, and world knowledge were left in place.")
    return notes


def drop_guard_triggers(db):
    for name in trigger_names(db, TRIGGER + "%"):
        db.execute("DROP TRIGGER IF EXISTS %s" % q(name))


def revert_store(folder, biome):
    notes = []
    views = connect(os.path.join(folder, "views.db"), write=True)
    try:
        views.execute("BEGIN IMMEDIATE")
        drop_guard_triggers(views)
        views.execute(
            "UPDATE viewState SET enabledStatus = 0 WHERE viewOrderedId IN (%s)"
            % personal_views_sql()
        )
        views.execute("COMMIT")
        checkpoint(views)
    finally:
        views.close()
    notes.append("Turned personal views back on.")
    for path in [os.path.join(folder, "graph.db"), os.path.join(folder, "keyvalue.db")] + artifact_dbs(folder) + biome_dbs(biome):
        if not os.path.exists(path):
            continue
        db = connect(path, write=True)
        try:
            db.execute("BEGIN IMMEDIATE")
            drop_guard_triggers(db)
            db.execute("COMMIT")
        finally:
            db.close()
    notes.append("Removed the guards. The deleted rows are not restored. macOS collects again from here.")
    return notes


def count(db, sql):
    row = db.execute(sql).fetchone()
    return int(row[0]) if row and row[0] is not None else 0


def table_exists(db, name):
    return count(db, "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = '%s'" % name.replace("'", "''")) == 1


def state_of(folder, biome):
    """active, inactive, or unknown, plus a one-line reason."""
    kind = access(folder)
    if kind == "missing":
        return "inactive", "macOS has not built a personal knowledge graph for this account."
    if kind == "denied":
        return "unknown", (
            "Full Disk Access is required to read this. Grant it to PrivacyDeck, "
            "or to Terminal if you are running the script there. "
            "System Settings > Privacy & Security > Full Disk Access."
        )
    try:
        views = connect(os.path.join(folder, "views.db"), write=False)
        try:
            still_on = count(
                views,
                "SELECT count(*) FROM viewState WHERE enabledStatus = 0 AND viewOrderedId IN (%s)"
                % personal_views_sql(),
            )
            guards = len(trigger_names(views, TRIGGER + "views_%"))
        finally:
            views.close()
        if still_on or guards < 2:
            return "inactive", "The personal knowledge graph is still being built."

        graph_path = os.path.join(folder, "graph.db")
        if os.path.exists(graph_path):
            graph = connect(graph_path, write=False)
            try:
                for table in ("stable_graph", "event_graph"):
                    if not table_exists(graph, table):
                        continue
                    if count(graph, "SELECT count(*) FROM %s" % q(table)) > 0:
                        return "inactive", "Personal facts are still stored in the graph."
                    if TRIGGER + table not in trigger_names(graph, TRIGGER + "%"):
                        return "inactive", "The graph can still accept new personal rows."
            finally:
                graph.close()

        key_path = os.path.join(folder, "keyvalue.db")
        if os.path.exists(key_path):
            keyvalue = connect(key_path, write=False)
            try:
                if count(keyvalue, "SELECT count(*) FROM keyvalue WHERE %s" % keyvalue_predicate("domain")) > 0:
                    return "inactive", "Face and relationship records are still stored."
                if TRIGGER + "keyvalue" not in trigger_names(keyvalue, TRIGGER + "%"):
                    return "inactive", "New face records can still be stored."
            finally:
                keyvalue.close()

        for path in artifact_dbs(folder) + biome_dbs(biome):
            db = connect(path, write=False)
            try:
                for table in data_tables(db):
                    if count(db, "SELECT count(*) FROM %s" % q(table)) > 0:
                        return "inactive", "Personal rows are still stored beside the graph."
            finally:
                db.close()
    except sqlite3.DatabaseError as error:
        return "unknown", "Could not read the knowledge graph: %s" % error
    return "active", "Personal views are off and the stored personal rows are gone."


def refuse_root_home(home):
    if os.path.basename(home) == "root" or os.path.realpath(home) == "/var/root":
        raise GraphError("Refusing to edit root's home. Run this as the person who uses the Mac.")


def main(argv):
    try:
        command, home = parse_args(argv)
        refuse_root_home(home)
        folder, biome = store_paths(home)
        kind = access(folder)
        if command == "state":
            word, detail = state_of(folder, biome)
            print(word)
            print(detail, file=sys.stderr)
            return 0
        if kind == "denied":
            _word, detail = state_of(folder, biome)
            raise GraphError(detail)
        if kind == "missing":
            if command == "revert":
                print("Nothing to turn back on.")
                return 0
            raise GraphError("macOS has not built a personal knowledge graph for this account.")
        notes = apply_store(folder, biome) if command == "apply" else revert_store(folder, biome)
        print("\n".join(notes))
        return 0
    except (GraphError, sqlite3.DatabaseError, OSError) as error:
        print(str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
