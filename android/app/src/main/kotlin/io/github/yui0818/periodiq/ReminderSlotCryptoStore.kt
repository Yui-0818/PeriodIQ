/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * One opaque, privacy-neutral reminder slot stored inside KeyStore-encrypted
 * `files/notify/slots.enc`.
 */
data class StoredReminderSlot(
    val id: String,
    val wireCode: String,
    val requestCode: Int,
    val triggerEpochMillis: Long,
)

/**
 * Encrypted reminder scheduling bundle persisted without vault DEK so
 * locked-screen / reboot broadcasts can re-arm neutral alarms safely.
 */
data class EncryptedReminderPayload(
    val locale: String,
    val slots: List<StoredReminderSlot>,
)

/**
 * Hardware-backed AndroidKeyStore AES-256-GCM store for `files/notify/slots.enc`.
 *
 * Resilience guarantee (Patch #4):
 * - Uses a dedicated KeyStore alias (`periodiq_v4_reminder_wrap`) independent
 *   of the vault DEK wrap key.
 * - Any KeyStore invalidation, decryption failure, or corrupt ciphertext causes
 *   silent zero-and-delete cleanup and returns `null` so background
 *   [ReminderReceiver] broadcasts never crash.
 */
class ReminderSlotCryptoStore(context: Context) {

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "periodiq_v4_reminder_wrap"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_LENGTH_BYTES = 12
        private const val GCM_TAG_BITS = 128
        private const val SCHEMA_VERSION = 1
        private val LOCK = Any()
    }

    private val notifyDir: File = File(context.applicationContext.filesDir, "notify")
    private val slotsFile: File = File(notifyDir, "slots.enc")
    private val tmpFile: File = File(notifyDir, "slots.enc.tmp")

    fun save(payload: EncryptedReminderPayload) {
        synchronized(LOCK) {
            if (payload.slots.isEmpty()) {
                clearLocked()
                return
            }
            if (!notifyDir.exists() && !notifyDir.mkdirs()) {
                throw IllegalStateException("Unable to create notify directory.")
            }

            val json = JSONObject().apply {
                put("v", SCHEMA_VERSION)
                put("locale", payload.locale)
                val arr = JSONArray()
                for (slot in payload.slots) {
                    arr.put(
                        JSONObject().apply {
                            put("id", slot.id)
                            put("k", slot.wireCode)
                            put("rc", slot.requestCode)
                            put("t", slot.triggerEpochMillis)
                        },
                    )
                }
                put("slots", arr)
            }
            val plaintext = json.toString().toByteArray(Charsets.UTF_8)
            try {
                val secretKey = getOrCreateSecretKey()
                val cipher = Cipher.getInstance(TRANSFORMATION)
                cipher.init(Cipher.ENCRYPT_MODE, secretKey)
                val iv = cipher.iv
                if (iv == null || iv.size != IV_LENGTH_BYTES) {
                    throw IllegalStateException("Unexpected GCM IV length.")
                }
                val ciphertext = cipher.doFinal(plaintext)
                val blob = ByteArray(IV_LENGTH_BYTES + ciphertext.size)
                iv.copyInto(blob, destinationOffset = 0)
                ciphertext.copyInto(blob, destinationOffset = IV_LENGTH_BYTES)

                FileOutputStream(tmpFile).use { fos ->
                    fos.write(blob)
                    fos.flush()
                    fos.fd.sync()
                }
                if (!tmpFile.renameTo(slotsFile)) {
                    zeroAndDeleteFile(tmpFile)
                    throw IllegalStateException("Atomic rename failed for slots.enc.")
                }
            } finally {
                plaintext.fill(0)
            }
        }
    }

    fun loadOrNull(): EncryptedReminderPayload? {
        synchronized(LOCK) {
            if (!slotsFile.isFile) {
                return null
            }
            return try {
                val blob = slotsFile.readBytes()
                if (blob.size <= IV_LENGTH_BYTES) {
                    clearLocked()
                    return null
                }
                val iv = blob.copyOfRange(0, IV_LENGTH_BYTES)
                val ciphertext = blob.copyOfRange(IV_LENGTH_BYTES, blob.size)
                val secretKey = getExistingSecretKey()
                if (secretKey == null) {
                    clearLocked()
                    return null
                }
                val cipher = Cipher.getInstance(TRANSFORMATION)
                cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                val plaintext = cipher.doFinal(ciphertext)
                try {
                    parsePayload(String(plaintext, Charsets.UTF_8))
                } finally {
                    plaintext.fill(0)
                }
            } catch (_: Throwable) {
                // Patch #4: silently wipe bad ciphertext/invalid key; never crash receiver.
                clearLocked()
                null
            }
        }
    }

    fun updateLocale(locale: String): EncryptedReminderPayload? {
        synchronized(LOCK) {
            val existing = loadOrNull() ?: return null
            val updated = existing.copy(locale = locale)
            try {
                save(updated)
            } catch (_: Throwable) {
                clearLocked()
                return null
            }
            return updated
        }
    }

    fun clear() {
        synchronized(LOCK) {
            clearLocked()
        }
    }

    private fun clearLocked() {
        zeroAndDeleteFile(tmpFile)
        zeroAndDeleteFile(slotsFile)
    }

    private fun parsePayload(rawJson: String): EncryptedReminderPayload? {
        val root = JSONObject(rawJson)
        if (root.optInt("v", -1) != SCHEMA_VERSION) {
            clearLocked()
            return null
        }
        val locale = root.optString("locale", "en").ifBlank { "en" }
        val arr = root.optJSONArray("slots") ?: return EncryptedReminderPayload(locale, emptyList())
        val slots = ArrayList<StoredReminderSlot>(arr.length())
        for (i in 0 until arr.length()) {
            val item = arr.optJSONObject(i) ?: continue
            val id = item.optString("id", "").trim()
            val wireCode = item.optString("k", "").trim()
            val requestCode = item.optInt("rc", -1)
            val trigger = item.optLong("t", -1L)
            if (id.isNotEmpty() && wireCode.isNotEmpty() && requestCode > 0 && trigger > 0L) {
                slots.add(
                    StoredReminderSlot(
                        id = id,
                        wireCode = wireCode,
                        requestCode = requestCode,
                        triggerEpochMillis = trigger,
                    ),
                )
            }
        }
        return EncryptedReminderPayload(locale = locale, slots = slots)
    }

    private fun getExistingSecretKey(): SecretKey? {
        val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER)
        keyStore.load(null)
        return keyStore.getKey(KEY_ALIAS, null) as? SecretKey
    }

    private fun getOrCreateSecretKey(): SecretKey {
        val existing = getExistingSecretKey()
        if (existing != null) {
            return existing
        }
        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            KEYSTORE_PROVIDER,
        )
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
            .build()
        keyGenerator.init(spec)
        return keyGenerator.generateKey()
    }

    private fun zeroAndDeleteFile(file: File) {
        if (!file.exists() || !file.isFile) {
            return
        }
        try {
            val len = file.length()
            if (len > 0L) {
                val zeros = ByteArray(4096)
                RandomAccessFile(file, "rws").use { raf ->
                    raf.seek(0)
                    var remaining = len
                    while (remaining > 0L) {
                        val chunk = minOf(remaining, zeros.size.toLong()).toInt()
                        raf.write(zeros, 0, chunk)
                        remaining -= chunk
                    }
                    raf.fd.sync()
                }
            }
        } catch (_: Throwable) {
            // Always attempt deletion even if secure overwrite fails.
        } finally {
            file.delete()
        }
    }
}
