/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

#include "piq_pbkdf2_core.h"

#include <jni.h>
#include <stdlib.h>
#include <string.h>

#define PIQ_JNI_MAX_PASSPHRASE_BYTES 16384
#define PIQ_JNI_MAX_SALT_BYTES 1024

static void jni_secure_zero(void *ptr, size_t len) {
  volatile uint8_t *p = (volatile uint8_t *)ptr;
  while (len-- > 0u) {
    *p++ = 0u;
  }
}

JNIEXPORT jbyteArray JNICALL
Java_io_github_yui0818_periodiq_Pbkdf2Handler_nativeDeriveHmacSha256(
    JNIEnv *env, jobject thiz, jbyteArray passphrase_bytes,
    jbyteArray salt_bytes, jint iterations, jint key_length) {
  (void)thiz;
  if (!passphrase_bytes || !salt_bytes ||
      key_length != (jint)PIQ_PBKDF2_KEY_LEN || iterations < 1 ||
      (uint32_t)iterations > PIQ_PBKDF2_MAX_ITERATIONS) {
    return NULL;
  }

  const jsize pass_len = (*env)->GetArrayLength(env, passphrase_bytes);
  const jsize salt_len = (*env)->GetArrayLength(env, salt_bytes);
  if (pass_len < 0 || salt_len < 0 ||
      pass_len > PIQ_JNI_MAX_PASSPHRASE_BYTES ||
      salt_len > PIQ_JNI_MAX_SALT_BYTES) {
    return NULL;
  }

  uint8_t stack_pass[256];
  uint8_t *pass_buf = stack_pass;
  if ((size_t)pass_len > sizeof(stack_pass)) {
    pass_buf = (uint8_t *)malloc((size_t)pass_len);
    if (!pass_buf) return NULL;
  }
  if (pass_len > 0) {
    (*env)->GetByteArrayRegion(env, passphrase_bytes, 0, pass_len,
                               (jbyte *)pass_buf);
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      jni_secure_zero(pass_buf, (size_t)pass_len);
      if (pass_buf != stack_pass) free(pass_buf);
      return NULL;
    }
  }

  uint8_t stack_salt[128];
  uint8_t *salt_buf = stack_salt;
  if ((size_t)salt_len > sizeof(stack_salt)) {
    salt_buf = (uint8_t *)malloc((size_t)salt_len);
    if (!salt_buf) {
      jni_secure_zero(pass_buf, (size_t)pass_len);
      if (pass_buf != stack_pass) free(pass_buf);
      return NULL;
    }
  }
  if (salt_len > 0) {
    (*env)->GetByteArrayRegion(env, salt_bytes, 0, salt_len, (jbyte *)salt_buf);
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      jni_secure_zero(pass_buf, (size_t)pass_len);
      jni_secure_zero(salt_buf, (size_t)salt_len);
      if (pass_buf != stack_pass) free(pass_buf);
      if (salt_buf != stack_salt) free(salt_buf);
      return NULL;
    }
  }

  uint8_t out_key[PIQ_PBKDF2_KEY_LEN];
  const int rc = piq_pbkdf2_hmac_sha256(
      pass_buf, (size_t)pass_len, salt_buf, (size_t)salt_len,
      (uint32_t)iterations, out_key);

  jni_secure_zero(pass_buf, (size_t)pass_len);
  jni_secure_zero(salt_buf, (size_t)salt_len);
  if (pass_buf != stack_pass) free(pass_buf);
  if (salt_buf != stack_salt) free(salt_buf);

  if (rc != 0) {
    jni_secure_zero(out_key, sizeof(out_key));
    return NULL;
  }

  jbyteArray result = (*env)->NewByteArray(env, (jsize)PIQ_PBKDF2_KEY_LEN);
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionClear(env);
    jni_secure_zero(out_key, sizeof(out_key));
    return NULL;
  }
  if (result) {
    (*env)->SetByteArrayRegion(env, result, 0, (jsize)PIQ_PBKDF2_KEY_LEN,
                               (const jbyte *)out_key);
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      jni_secure_zero(out_key, sizeof(out_key));
      return NULL;
    }
  }
  jni_secure_zero(out_key, sizeof(out_key));
  return result;
}
