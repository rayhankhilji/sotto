# SottoEngine: one static library exposing a tiny C API over whisper.cpp + llama.cpp.
# ggml is built exactly once (from llama.cpp); whisper.cpp detects the existing
# `ggml` target and reuses it, which avoids duplicate-symbol clashes at link time.
cmake_minimum_required(VERSION 3.21)
project(SottoEngine C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)

# llama.cpp — library only
set(LLAMA_BUILD_COMMON   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS    OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP      OFF CACHE BOOL "" FORCE)
set(LLAMA_OPENSSL        OFF CACHE BOOL "" FORCE)
set(LLAMA_CURL           OFF CACHE BOOL "" FORCE)

# whisper.cpp — library only
set(WHISPER_BUILD_TESTS    OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WHISPER_BUILD_SERVER   OFF CACHE BOOL "" FORCE)

# ggml: portable CPU build (no -march=native) so the binary runs on any Mac of the arch
set(GGML_NATIVE  OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP  OFF CACHE BOOL "" FORCE)
set(GGML_BLAS    ON  CACHE BOOL "" FORCE)
set(GGML_BLAS_VENDOR Apple CACHE STRING "" FORCE)
if (CMAKE_OSX_ARCHITECTURES STREQUAL "x86_64")
    set(GGML_METAL OFF CACHE BOOL "" FORCE)      # Intel iGPUs are slower than AVX2 for ggml
    set(GGML_AVX   ON  CACHE BOOL "" FORCE)
    set(GGML_AVX2  ON  CACHE BOOL "" FORCE)
    set(GGML_FMA   ON  CACHE BOOL "" FORCE)
    set(GGML_F16C  ON  CACHE BOOL "" FORCE)
else()
    set(GGML_METAL ON  CACHE BOOL "" FORCE)
    set(GGML_METAL_EMBED_LIBRARY ON CACHE BOOL "" FORCE)
endif()

add_subdirectory(../Vendor/llama.cpp   llama   EXCLUDE_FROM_ALL)
add_subdirectory(../Vendor/whisper.cpp whisper EXCLUDE_FROM_ALL)

add_library(sotto_engine STATIC src/sotto_engine.cpp)
target_include_directories(sotto_engine PUBLIC include)
target_link_libraries(sotto_engine PRIVATE llama whisper ggml)
