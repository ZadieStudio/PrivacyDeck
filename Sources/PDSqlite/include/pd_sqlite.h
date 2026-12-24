#ifndef PD_SQLITE_H
#define PD_SQLITE_H

// sqlite3_db_config is variadic, which Swift cannot call portably.
int pd_sqlite_set_config(void *db, int op, int value);

#endif
