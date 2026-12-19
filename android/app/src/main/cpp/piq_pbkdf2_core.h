/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

#ifndef PIQ_PBKDF2_CORE_H
#define PIQ_PBKDF2_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#ifdef PIQ_PBKDF2_BUILD_DLL
#define PIQ_PBKDF2_API __declspec(dllexport)
#else
#define PIQ_PBKDF2_API
#endif
#else
#define PIQ_PBKDF2_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define PIQ_PBKDF2_KEY_LEN 32u
#define PIQ_PBKDF2_MAX_ITERATIONS 2000000u

/*
 * Derives a 32-byte key using RFC 8018 PBKDF2-HMAC-SHA256 (block index 1).
 * Returns 0 on success, -1 on invalid arguments.
 * All stack secrets and intermediate midstates are wiped with volatile writes.
 */
PIQ_PBKDF2_API int piq_pbkdf2_hmac_sha256(const uint8_t *passphrase,
                                          size_t passphrase_len,
                                          const uint8_t *salt,
                                          size_t salt_len,
                                          uint32_t iterations,
                                          uint8_t out_key[PIQ_PBKDF2_KEY_LEN]);

#ifdef __cplusplus
}
#endif

#endif /* PIQ_PBKDF2_CORE_H */
