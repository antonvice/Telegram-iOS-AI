#include "SGAIVecBridge.h"
#include "sqlite-vec.h"

int sgai_sqlite_vec_register(sqlite3 *db) {
    char *error = 0;
    int result = sqlite3_vec_init(db, &error, 0);
    if (error) {
        sqlite3_free(error);
    }
    return result;
}
