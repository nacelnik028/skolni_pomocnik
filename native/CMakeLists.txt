# Tenká nativní vrstva nad llama.cpp pro Android (NDK) i Windows.
# llama.cpp se stáhne při buildu (FetchContent) v pevné verzi – do gitu nepatří.
cmake_minimum_required(VERSION 3.18)
project(planovac_llm C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(LLAMA_CPP_TAG "v1.1.1" CACHE STRING "Verze llama.cpp")
set(LLAMA_CPP_DIR "" CACHE PATH "Lokální kopie llama.cpp (volitelné, jinak se stáhne)")

# Jen knihovna, nic navíc.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_UI OFF CACHE BOOL "" FORCE)
set(LLAMA_OPENSSL OFF CACHE BOOL "" FORCE)
set(LLAMA_ALL_WARNINGS OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)

if(ANDROID AND CMAKE_ANDROID_ARCH_ABI STREQUAL "arm64-v8a")
  # Všechny telefony Nothing (778G+, 8+ Gen 1, Dimensity 7200, 8s Gen 3) umí dotprod + fp16.
  set(GGML_CPU_ARM_ARCH "armv8.2-a+dotprod+fp16" CACHE STRING "" FORCE)
endif()

include(FetchContent)
if(LLAMA_CPP_DIR)
  add_subdirectory(${LLAMA_CPP_DIR} llama_build EXCLUDE_FROM_ALL)
else()
  FetchContent_Declare(llama_cpp
    GIT_REPOSITORY https://github.com/ggml-org/llama.cpp.git
    GIT_TAG ${LLAMA_CPP_TAG}
    GIT_SHALLOW TRUE)
  FetchContent_GetProperties(llama_cpp)
  if(NOT llama_cpp_POPULATED)
    FetchContent_Populate(llama_cpp)
    add_subdirectory(${llama_cpp_SOURCE_DIR} ${llama_cpp_BINARY_DIR} EXCLUDE_FROM_ALL)
  endif()
endif()

add_library(planovac_llm SHARED planovac_llm.cpp)
target_link_libraries(planovac_llm PRIVATE llama)
target_compile_definitions(planovac_llm PRIVATE PLANOVAC_LLM_BUILD)
if(MSVC)
  target_compile_options(planovac_llm PRIVATE /wd4996)
else()
  target_compile_options(planovac_llm PRIVATE -Wno-deprecated-declarations)
endif()
if(ANDROID)
  target_link_libraries(planovac_llm PRIVATE log)
  # 16KB stránky (Android 15+)
  target_link_options(planovac_llm PRIVATE "-Wl,-z,max-page-size=16384")
endif()
