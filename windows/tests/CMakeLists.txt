# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

cmake_minimum_required(VERSION 3.14)
project(periodiq_win_native_tests LANGUAGES CXX)

enable_testing()

add_executable(periodiq_win_native_tests
  "win_native_tests.cpp"
  "../runner/core/bridge_json_parser.cpp"
  "../runner/core/dpapi_raii.cpp"
  "../runner/core/modal_guard.cpp"
  "../runner/core/win_frame_calc.cpp"
  "../runner/core/win_path_security.cpp"
  "../runner/core/win_utf.cpp"
)

target_compile_features(periodiq_win_native_tests PRIVATE cxx_std_17)
target_compile_definitions(periodiq_win_native_tests PRIVATE
  UNICODE
  _UNICODE
  NOMINMAX
  _HAS_EXCEPTIONS=0
)
target_compile_options(periodiq_win_native_tests PRIVATE
  /W4
  /WX
  /wd4100
  /EHsc
  /guard:cf
)
target_link_options(periodiq_win_native_tests PRIVATE
  /guard:cf
  /DYNAMICBASE
  /HIGHENTROPYVA
  /NXCOMPAT
)
target_include_directories(periodiq_win_native_tests PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/../runner"
)
target_link_libraries(periodiq_win_native_tests PRIVATE
  "bcrypt.lib"
  "crypt32.lib"
  "shell32.lib"
  "ole32.lib"
  "shlwapi.lib"
)

add_test(NAME periodiq_win_native_tests COMMAND periodiq_win_native_tests)
