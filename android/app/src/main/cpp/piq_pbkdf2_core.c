/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

#include "piq_pbkdf2_core.h"

#include <string.h>

#define SHA256_BLOCK_SIZE 64u
#define SHA256_DIGEST_SIZE 32u

static const uint32_t kSha256Init[8] = {
    0x6a09e667u, 0xbb67ae85u, 0x3c6ef372u, 0xa54ff53au,
    0x510e527fu, 0x9b05688cu, 0x1f83d9abu, 0x5be0cd19u,
};

static const uint32_t kSha256Round[64] = {
    0x428a2f98u, 0x71374491u, 0xb5c0fbcfu, 0xe9b5dba5u,
    0x3956c25bu, 0x59f111f1u, 0x923f82a4u, 0xab1c5ed5u,
    0xd807aa98u, 0x12835b01u, 0x243185beu, 0x550c7dc3u,
    0x72be5d74u, 0x80deb1feu, 0x9bdc06a7u, 0xc19bf174u,
    0xe49b69c1u, 0xefbe4786u, 0x0fc19dc6u, 0x240ca1ccu,
    0x2de92c6fu, 0x4a7484aau, 0x5cb0a9dcu, 0x76f988dau,
    0x983e5152u, 0xa831c66du, 0xb00327c8u, 0xbf597fc7u,
    0xc6e00bf3u, 0xd5a79147u, 0x06ca6351u, 0x14292967u,
    0x27b70a85u, 0x2e1b2138u, 0x4d2c6dfcu, 0x53380d13u,
    0x650a7354u, 0x766a0abbu, 0x81c2c92eu, 0x92722c85u,
    0xa2bfe8a1u, 0xa81a664bu, 0xc24b8b70u, 0xc76c51a3u,
    0xd192e819u, 0xd6990624u, 0xf40e3585u, 0x106aa070u,
    0x19a4c116u, 0x1e376c08u, 0x2748774cu, 0x34b0bcb5u,
    0x391c0cb3u, 0x4ed8aa4au, 0x5b9cca4fu, 0x682e6ff3u,
    0x748f82eeu, 0x78a5636fu, 0x84c87814u, 0x8cc70208u,
    0x90befffau, 0xa4506cebu, 0xbef9a3f7u, 0xc67178f2u,
};

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
  return (x >> n) | (x << (32u - n));
}

static inline uint32_t load_be32(const uint8_t *p) {
  return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
         ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline void store_be32(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v >> 24);
  p[1] = (uint8_t)(v >> 16);
  p[2] = (uint8_t)(v >> 8);
  p[3] = (uint8_t)(v);
}

static inline void store_be64(uint8_t *p, uint64_t v) {
  p[0] = (uint8_t)(v >> 56);
  p[1] = (uint8_t)(v >> 48);
  p[2] = (uint8_t)(v >> 40);
  p[3] = (uint8_t)(v >> 32);
  p[4] = (uint8_t)(v >> 24);
  p[5] = (uint8_t)(v >> 16);
  p[6] = (uint8_t)(v >> 8);
  p[7] = (uint8_t)(v);
}

/* Compiler-proof stack memory zeroization using volatile byte writes. */
static void piq_secure_zero(void *ptr, size_t len) {
  volatile uint8_t *p = (volatile uint8_t *)ptr;
  while (len-- > 0u) {
    *p++ = 0u;
  }
}

static void sha256_compress(uint32_t state[8], const uint8_t block[64],
                            uint32_t w[64]) {
  for (int i = 0; i < 16; ++i) {
    w[i] = load_be32(block + (size_t)i * 4u);
  }
  for (int i = 16; i < 64; ++i) {
    const uint32_t w15 = w[i - 15];
    const uint32_t w2 = w[i - 2];
    const uint32_t s0 = rotr32(w15, 7u) ^ rotr32(w15, 18u) ^ (w15 >> 3);
    const uint32_t s1 = rotr32(w2, 17u) ^ rotr32(w2, 19u) ^ (w2 >> 10);
    w[i] = w[i - 16] + s0 + w[i - 7] + s1;
  }

  uint32_t a = state[0];
  uint32_t b = state[1];
  uint32_t c = state[2];
  uint32_t d = state[3];
  uint32_t e = state[4];
  uint32_t f = state[5];
  uint32_t g = state[6];
  uint32_t h = state[7];

  for (int i = 0; i < 64; ++i) {
    const uint32_t s1 = rotr32(e, 6u) ^ rotr32(e, 11u) ^ rotr32(e, 25u);
    const uint32_t ch = (e & f) ^ ((~e) & g);
    const uint32_t temp1 = h + s1 + ch + kSha256Round[i] + w[i];
    const uint32_t s0 = rotr32(a, 2u) ^ rotr32(a, 13u) ^ rotr32(a, 22u);
    const uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
    const uint32_t temp2 = s0 + maj;

    h = g;
    g = f;
    f = e;
    e = d + temp1;
    d = c;
    c = b;
    b = a;
    a = temp1 + temp2;
  }

  state[0] += a;
  state[1] += b;
  state[2] += c;
  state[3] += d;
  state[4] += e;
  state[5] += f;
  state[6] += g;
  state[7] += h;
}

typedef struct {
  uint32_t state[8];
  uint64_t total_bytes;
  uint8_t buffer[64];
  size_t buffered;
} Sha256Ctx;

static void sha256_init_from(Sha256Ctx *ctx, const uint32_t init_state[8],
                             uint64_t prefix_bytes) {
  memcpy(ctx->state, init_state, sizeof(ctx->state));
  ctx->total_bytes = prefix_bytes;
  memset(ctx->buffer, 0, sizeof(ctx->buffer));
  ctx->buffered = 0u;
}

static void sha256_update(Sha256Ctx *ctx, const uint8_t *data, size_t len,
                          uint32_t w[64]) {
  if (len == 0u || !data) {
    return;
  }
  size_t offset = 0u;
  ctx->total_bytes += (uint64_t)len;

  if (ctx->buffered > 0u) {
    const size_t space = SHA256_BLOCK_SIZE - ctx->buffered;
    const size_t take = len < space ? len : space;
    memcpy(ctx->buffer + ctx->buffered, data, take);
    ctx->buffered += take;
    offset += take;
    if (ctx->buffered == SHA256_BLOCK_SIZE) {
      sha256_compress(ctx->state, ctx->buffer, w);
      ctx->buffered = 0u;
    }
  }

  while (offset + SHA256_BLOCK_SIZE <= len) {
    sha256_compress(ctx->state, data + offset, w);
    offset += SHA256_BLOCK_SIZE;
  }

  if (offset < len) {
    const size_t rem = len - offset;
    memcpy(ctx->buffer, data + offset, rem);
    ctx->buffered = rem;
  }
}

static void sha256_finish(Sha256Ctx *ctx, uint8_t out_digest[32],
                          uint32_t w[64]) {
  const uint64_t total_bits = ctx->total_bytes * 8ULL;
  ctx->buffer[ctx->buffered++] = 0x80u;
  if (ctx->buffered > 56u) {
    memset(ctx->buffer + ctx->buffered, 0, SHA256_BLOCK_SIZE - ctx->buffered);
    sha256_compress(ctx->state, ctx->buffer, w);
    ctx->buffered = 0u;
  }
  memset(ctx->buffer + ctx->buffered, 0, 56u - ctx->buffered);
  store_be64(ctx->buffer + 56u, total_bits);
  sha256_compress(ctx->state, ctx->buffer, w);
  for (int i = 0; i < 8; ++i) {
    store_be32(out_digest + (size_t)i * 4u, ctx->state[i]);
  }
}

/*
 * Fast-path single-block HMAC-SHA256 for 32-byte digest inputs using
 * precomputed ipad/opad 64-byte midstates (zero allocations).
 */
static inline void hmac_sha256_32bytes(const uint32_t ipad_mid[8],
                                       const uint32_t opad_mid[8],
                                       const uint8_t input32[32],
                                       uint8_t out32[32], uint32_t state[8],
                                       uint8_t block[64], uint32_t w[64]) {
  memcpy(state, ipad_mid, sizeof(uint32_t) * 8u);
  memcpy(block, input32, 32u);
  block[32] = 0x80u;
  memset(block + 33u, 0, 23u);
  /* 64-byte ipad block + 32-byte input = 96 bytes = 768 bits (0x300). */
  store_be64(block + 56u, 768ULL);
  sha256_compress(state, block, w);
  for (int i = 0; i < 8; ++i) {
    store_be32(block + (size_t)i * 4u, state[i]);
  }

  memcpy(state, opad_mid, sizeof(uint32_t) * 8u);
  block[32] = 0x80u;
  memset(block + 33u, 0, 23u);
  /* 64-byte opad block + 32-byte inner digest = 96 bytes = 768 bits. */
  store_be64(block + 56u, 768ULL);
  sha256_compress(state, block, w);
  for (int i = 0; i < 8; ++i) {
    store_be32(out32 + (size_t)i * 4u, state[i]);
  }
}

int piq_pbkdf2_hmac_sha256(const uint8_t *passphrase, size_t passphrase_len,
                           const uint8_t *salt, size_t salt_len,
                           uint32_t iterations,
                           uint8_t out_key[PIQ_PBKDF2_KEY_LEN]) {
  if (!out_key || iterations == 0u || iterations > PIQ_PBKDF2_MAX_ITERATIONS) {
    return -1;
  }
  if ((passphrase_len > 0u && !passphrase) || (salt_len > 0u && !salt)) {
    return -1;
  }

  uint8_t key_block[SHA256_BLOCK_SIZE];
  uint8_t ipad[SHA256_BLOCK_SIZE];
  uint8_t opad[SHA256_BLOCK_SIZE];
  uint32_t ipad_mid[8];
  uint32_t opad_mid[8];
  uint32_t state[8];
  uint8_t block[SHA256_BLOCK_SIZE];
  uint32_t w[64];
  uint8_t u_prev[SHA256_DIGEST_SIZE];
  uint8_t u_acc[SHA256_DIGEST_SIZE];
  uint8_t be_one[4] = {0u, 0u, 0u, 1u};
  Sha256Ctx ctx;

  memset(key_block, 0, sizeof(key_block));
  if (passphrase_len > SHA256_BLOCK_SIZE) {
    sha256_init_from(&ctx, kSha256Init, 0ULL);
    sha256_update(&ctx, passphrase, passphrase_len, w);
    sha256_finish(&ctx, key_block, w);
  } else if (passphrase_len > 0u) {
    memcpy(key_block, passphrase, passphrase_len);
  }

  for (size_t i = 0u; i < SHA256_BLOCK_SIZE; ++i) {
    ipad[i] = (uint8_t)(key_block[i] ^ 0x36u);
    opad[i] = (uint8_t)(key_block[i] ^ 0x5cu);
  }

  memcpy(ipad_mid, kSha256Init, sizeof(ipad_mid));
  sha256_compress(ipad_mid, ipad, w);

  memcpy(opad_mid, kSha256Init, sizeof(opad_mid));
  sha256_compress(opad_mid, opad, w);

  /* U_1 = HMAC(K, salt || INT_32_BE(1)) */
  sha256_init_from(&ctx, ipad_mid, SHA256_BLOCK_SIZE);
  if (salt_len > 0u) {
    sha256_update(&ctx, salt, salt_len, w);
  }
  sha256_update(&ctx, be_one, 4u, w);
  sha256_finish(&ctx, u_prev, w);

  sha256_init_from(&ctx, opad_mid, SHA256_BLOCK_SIZE);
  sha256_update(&ctx, u_prev, SHA256_DIGEST_SIZE, w);
  sha256_finish(&ctx, u_prev, w);

  memcpy(u_acc, u_prev, SHA256_DIGEST_SIZE);

  /* U_2 .. U_c = HMAC(K, U_{i-1}) */
  for (uint32_t iter = 1u; iter < iterations; ++iter) {
    hmac_sha256_32bytes(ipad_mid, opad_mid, u_prev, u_prev, state, block, w);
    for (size_t j = 0u; j < SHA256_DIGEST_SIZE; ++j) {
      u_acc[j] ^= u_prev[j];
    }
  }

  memcpy(out_key, u_acc, PIQ_PBKDF2_KEY_LEN);

  piq_secure_zero(key_block, sizeof(key_block));
  piq_secure_zero(ipad, sizeof(ipad));
  piq_secure_zero(opad, sizeof(opad));
  piq_secure_zero(ipad_mid, sizeof(ipad_mid));
  piq_secure_zero(opad_mid, sizeof(opad_mid));
  piq_secure_zero(state, sizeof(state));
  piq_secure_zero(block, sizeof(block));
  piq_secure_zero(w, sizeof(w));
  piq_secure_zero(u_prev, sizeof(u_prev));
  piq_secure_zero(u_acc, sizeof(u_acc));
  piq_secure_zero(&ctx, sizeof(ctx));
  return 0;
}
