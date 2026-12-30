# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

cmake_minimum_required(VERSION 3.22.1)
project(piq_pbkdf2 LANGUAGES C)

add_library(piq_pbkdf2 SHARED
  piq_pbkdf2_core.c
  piq_pbkdf2_jni.c
)

set_target_properties(piq_pbkdf2 PROPERTIES
  C_STANDARD 11
  C_STANDARD_REQUIRED ON
)

target_compile_options(piq_pbkdf2 PRIVATE
  -O3
  -Wall
  -Wextra
  -Werror
  -fstack-protector-strong
  -D_FORTIFY_SOURCE=2
)

# Android 15 16KB page-size ELF segment alignment and full RELRO hardening.
target_link_options(piq_pbkdf2 PRIVATE
  "-Wl,-z,max-page-size=16384"
  "-Wl,-z,relro,-z,now"
)
