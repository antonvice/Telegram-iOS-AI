objc_library(
    name = "sqlite_vec",
    module_name = "sqlite_vec",
    enable_modules = True,
    srcs = [
        "sqlite-vec.c",
        "SGAIVecBridge.c",
    ],
    hdrs = [
        "sqlite-vec.h",
        "SGAIVecBridge.h",
    ],
    includes = [
        ".",
    ],
    copts = [
        "-DSQLITE_CORE=1",
        "-DSQLITE_VEC_STATIC=1",
        "-DSQLITE_VEC_OMIT_FS=1",
        "-Wno-all",
    ],
    deps = [
        "//submodules/sqlcipher:sqlcipher",
    ],
    visibility = [
        "//visibility:public",
    ],
)
