# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
add_executable(${BINARY_NAME} WIN32
  "main.cpp"
  "native_storage_channels.cpp"
  "tray_manager.cpp"
  "utils.cpp"
  "webview2_window.cpp"
  "win32_window.cpp"
  "core/bridge_json_parser.cpp"
  "core/dpapi_raii.cpp"
  "core/modal_guard.cpp"
  "core/win_frame_calc.cpp"
  "core/win_path_security.cpp"
  "core/win_utf.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings.
apply_standard_settings(${BINARY_NAME})

# Security hardening flags (TRD-008 / SEAM1-003): Control Flow Guard + ASLR +
# High-Entropy VA + DEP + System32|ApplicationDir dependent load flag (0xA00:
# 0x800 alone blocks side-by-side flutter_windows.dll with STATUS_DLL_NOT_FOUND;
# 0xA00 blocks CWD and arbitrary PATH hijacking while loading app-dir DLLs).
target_compile_options(${BINARY_NAME} PRIVATE /guard:cf)
target_link_options(${BINARY_NAME} PRIVATE
  /guard:cf
  /DYNAMICBASE
  /HIGHENTROPYVA
  /NXCOMPAT
  /DEPENDENTLOADFLAG:0xA00
)

# Debug-only %TEMP% test isolation macro (physically absent from Release/Profile).
if(PIQ_ENABLE_TEST_ISOLATION)
  target_compile_definitions(${BINARY_NAME} PRIVATE
    "$<$<CONFIG:Debug>:PERIODIQ_TEST_ISOLATION>")
endif()

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "bcrypt.lib" "dwmapi.lib" "comctl32.lib" "crypt32.lib" "shell32.lib" "ole32.lib" "version.lib" "shlwapi.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Resolve WebView2 SDK: PIQ_WEBVIEW2_SDK_DIR (CMake var or env var) -> windows/third_party/webview2
if(DEFINED PIQ_WEBVIEW2_SDK_DIR AND NOT "${PIQ_WEBVIEW2_SDK_DIR}" STREQUAL "")
  set(_PIQ_WV2_CANDIDATE "${PIQ_WEBVIEW2_SDK_DIR}")
elseif(DEFINED ENV{PIQ_WEBVIEW2_SDK_DIR} AND NOT "$ENV{PIQ_WEBVIEW2_SDK_DIR}" STREQUAL "")
  set(_PIQ_WV2_CANDIDATE "$ENV{PIQ_WEBVIEW2_SDK_DIR}")
else()
  set(_PIQ_WV2_CANDIDATE "${CMAKE_CURRENT_SOURCE_DIR}/../third_party/webview2")
endif()

if(EXISTS "${_PIQ_WV2_CANDIDATE}/build/native/include/WebView2.h")
  set(_PIQ_WV2_ROOT "${_PIQ_WV2_CANDIDATE}/build/native")
else()
  set(_PIQ_WV2_ROOT "${_PIQ_WV2_CANDIDATE}")
endif()

set(_PIQ_WV2_HEADER "${_PIQ_WV2_ROOT}/include/WebView2.h")
set(_PIQ_WV2_LIB "${_PIQ_WV2_ROOT}/x64/WebView2LoaderStatic.lib")

if(NOT EXISTS "${_PIQ_WV2_HEADER}" OR NOT EXISTS "${_PIQ_WV2_LIB}")
  message(FATAL_ERROR
    "Missing WebView2 SDK artifacts (expected '${_PIQ_WV2_HEADER}' and '${_PIQ_WV2_LIB}'). "
    "Set PIQ_WEBVIEW2_SDK_DIR or install the WebView2 SDK into windows/third_party/webview2.")
endif()

target_include_directories(${BINARY_NAME} PRIVATE "${_PIQ_WV2_ROOT}/include")
target_link_libraries(${BINARY_NAME} PRIVATE "${_PIQ_WV2_LIB}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
