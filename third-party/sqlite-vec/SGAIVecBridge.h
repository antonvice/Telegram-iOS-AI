#ifndef SGAI_VEC_BRIDGE_H
#define SGAI_VEC_BRIDGE_H

#include "sqlcipher/sqlite3.h"

#ifdef __cplusplus
extern "C" {
#endif

int sgai_sqlite_vec_register(sqlite3 *db);

#ifdef __cplusplus
}
#endif

#endif
