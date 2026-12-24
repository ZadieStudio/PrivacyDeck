#include "pd_sqlite.h"
#include <sqlite3.h>

// 1010 is SQLITE_DBCONFIG_DEFENSIVE. 1011 is SQLITE_DBCONFIG_WRITABLE_SCHEMA.
int pd_sqlite_set_config(void *db, int op, int value) {
    int current = 0;
    return sqlite3_db_config((sqlite3 *)db, op, value, &current);
}
