/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.file.Files
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.ProviderException
import javax.crypto.AEADBadTagException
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
 * Security & resilience guarantees (`AND-006`, `SEAM1-005`):
 * - Uses dedicated KeyStore alias `periodiq_v4_reminder_wrap` independent of
 *   the vault DEK wrap key.
 * - Binds static context AAD on encrypt/decrypt with a one-time legacy no-AAD
 *   fallback and in-place re-seal for pre-AAD v4.1.0 `slots.enc` files.
 * - Enforces native allowlists (`id`, `k`, `rc`, `locale`, max 5 slots) and a
 *   `16 KiB` ciphertext size cap.
 * - Self-heals invalidated KeyStore keys on save, and provides
 *   [clearAndDeleteKey] so full vault wipe deletes the KeyStore alias too.
 */
class ReminderSlotCryptoStore(context: Context) {

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "periodiq_v4_reminder_wrap"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_LENGTH_BYTES = 12
        private const val GCM_TAG_BITS = 128
        private const val SCHEMA_VERSION = 1
        private const val MAX_SLOTS_FILE_BYTES = 16 * 1024L
        const val MAX_SLOTS = 5
        val ALLOWED_SLOT_IDS: Set<String> = setOf("s1", "s2", "s3", "s4", "s5")
        val ALLOWED_WIRE_CODES: Set<String> = setOf("a", "b", "c", "d", "e")
        val ALLOWED_REQUEST_CODES: Set<Int> = setOf(4201, 4202, 4203, 4204, 4205)
        private val AAD_BYTES: ByteArray =
            "periodiq_reminder_slots_v1".toByteArray(Charsets.UTF_8)
        private val LOCK = Any()

        fun isValidSlot(slot: StoredReminderSlot): Boolean {
            return slot.id in ALLOWED_SLOT_IDS &&
                slot.wireCode in ALLOWED_WIRE_CODES &&
                slot.requestCode in ALLOWED_REQUEST_CODES &&
                slot.triggerEpochMillis > 0L
        }
    }

    private val notifyDir: File = File(context.applicationContext.filesDir, "notify")
    private val slotsFile: File = File(notifyDir, "slots.enc")
    private val tmpFile: File = File(notifyDir, "slots.enc.tmp")

    fun save(payload: EncryptedReminderPayload) {
        synchronized(LOCK) {
            val safeLocale = ReminderStrings.normalizeLocale(payload.locale)
            val safeSlots = payload.slots.filter(::isValidSlot).take(MAX_SLOTS)
            if (safeSlots.isEmpty()) {
                clearLocked()
                return
            }
            if (!notifyDir.exists() && !notifyDir.mkdirs()) {
                throw IllegalStateException("Unable to create notify directory.")
            }

            val json = JSONObject().apply {
                put("v", SCHEMA_VERSION)
                put("locale", safeLocale)
                val arr = JSONArray()
                for (slot in safeSlots) {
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
                try {
                    sealAndWriteLocked(plaintext)
                } catch (ex: Throwable) {
                    if (ex is KeyPermanentlyInvalidatedException ||
                        ex is InvalidKeyException ||
                        ex is ProviderException
                    ) {
                        // Self-heal once if OS invalidated the dedicated reminder key.
                        deleteKeyAliasLocked()
                        sealAndWriteLocked(plaintext)
                    } else {
                        throw ex
                    }
                }
            } finally {
                plaintext.fill(0)
            }
        }
    }

    private fun sealAndWriteLocked(plaintext: ByteArray) {
        val secretKey = getOrCreateSecretKey()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey)
        cipher.updateAAD(AAD_BYTES)
        val iv = cipher.iv
        if (iv == null || iv.size != IV_LENGTH_BYTES) {
            throw IllegalStateException("Unexpected GCM IV length.")
        }
        val ciphertext = cipher.doFinal(plaintext)
        val blob = ByteArray(IV_LENGTH_BYTES + ciphertext.size)
        try {
            if (blob.size.toLong() > MAX_SLOTS_FILE_BYTES) {
                throw IllegalStateException("Reminder payload exceeds size cap.")
            }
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
        } catch (ex: Throwable) {
            zeroAndDeleteFile(tmpFile)
            throw ex
        } finally {
            ciphertext.fill(0)
            blob.fill(0)
        }
    }

    fun loadOrNull(): EncryptedReminderPayload? {
        synchronized(LOCK) {
            if (Files.isSymbolicLink(slotsFile.toPath()) || !slotsFile.isFile) {
                if (Files.isSymbolicLink(slotsFile.toPath())) {
                    slotsFile.delete()
                }
                return null
            }
            val size = slotsFile.length()
            if (size <= IV_LENGTH_BYTES.toLong() || size > MAX_SLOTS_FILE_BYTES) {
                clearLocked()
                return null
            }
            val blob = try {
                slotsFile.readBytes()
            } catch (_: Throwable) {
                clearLocked()
                return null
            }
            if (blob.size <= IV_LENGTH_BYTES || blob.size.toLong() > MAX_SLOTS_FILE_BYTES) {
                blob.fill(0)
                clearLocked()
                return null
            }
            val iv = blob.copyOfRange(0, IV_LENGTH_BYTES)
            val ciphertext = blob.copyOfRange(IV_LENGTH_BYTES, blob.size)
            var plaintext: ByteArray? = null
            var usedLegacyNoAad = false
            return try {
                val secretKey = getExistingSecretKey()
                if (secretKey == null) {
                    clearLocked()
                    return null
                }
                plaintext = try {
                    val cipher = Cipher.getInstance(TRANSFORMATION)
                    cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                    cipher.updateAAD(AAD_BYTES)
                    cipher.doFinal(ciphertext)
                } catch (_: AEADBadTagException) {
                    // One-time v4.1.0 pre-AAD compatibility fallback with in-place re-seal.
                    usedLegacyNoAad = true
                    val legacyCipher = Cipher.getInstance(TRANSFORMATION)
                    legacyCipher.init(
                        Cipher.DECRYPT_MODE,
                        secretKey,
                        GCMParameterSpec(GCM_TAG_BITS, iv),
                    )
                    legacyCipher.doFinal(ciphertext)
                }
                val parsed = parsePayload(String(plaintext, Charsets.UTF_8))
                if (parsed != null && usedLegacyNoAad) {
                    try {
                        save(parsed)
                    } catch (_: Throwable) {
                        // Opportunistic re-seal failed; preserve decoded schedule for this fire.
                    }
                }
                parsed
            } catch (_: Throwable) {
                // Fail safely in background receiver: wipe corrupt ciphertext and return null.
                clearLocked()
                null
            } finally {
                blob.fill(0)
                iv.fill(0)
                ciphertext.fill(0)
                plaintext?.fill(0)
            }
        }
    }

    fun updateLocale(locale: String): EncryptedReminderPayload? {
        synchronized(LOCK) {
            val existing = loadOrNull() ?: return null
            val updated = existing.copy(locale = ReminderStrings.normalizeLocale(locale))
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

    /** Zero-deletes `slots.enc` + `.tmp` AND deletes the KeyStore wrap alias (`SEAM1-005`). */
    fun clearAndDeleteKey() {
        synchronized(LOCK) {
            var failure: Throwable? = null
            try {
                clearLocked()
            } catch (ex: Throwable) {
                failure = ex
            }
            try {
                deleteKeyAliasLocked()
            } catch (ex: Throwable) {
                if (failure == null) failure = ex
            }
            if (failure != null) {
                throw failure
            }
        }
    }

    private fun clearLocked() {
        zeroAndDeleteFile(tmpFile)
        zeroAndDeleteFile(slotsFile)
    }

    private fun deleteKeyAliasLocked() {
        val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER)
        keyStore.load(null)
        if (keyStore.containsAlias(KEY_ALIAS)) {
            keyStore.deleteEntry(KEY_ALIAS)
        }
    }

    private fun parsePayload(rawJson: String): EncryptedReminderPayload? {
        val root = JSONObject(rawJson)
        if (root.optInt("v", -1) != SCHEMA_VERSION) {
            clearLocked()
            return null
        }
        val locale = ReminderStrings.normalizeLocale(root.optString("locale", "en"))
        val arr = root.optJSONArray("slots") ?: return EncryptedReminderPayload(locale, emptyList())
        val limit = minOf(arr.length(), MAX_SLOTS)
        val slots = ArrayList<StoredReminderSlot>(limit)
        for (i in 0 until limit) {
            val item = arr.optJSONObject(i) ?: continue
            val id = item.optString("id", "").trim()
            val wireCode = item.optString("k", "").trim()
            val rawRc = item.optLong("rc", -1L)
            val trigger = item.optLong("t", -1L)
            if (rawRc !in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong()) continue
            val slot = StoredReminderSlot(
                id = id,
                wireCode = wireCode,
                requestCode = rawRc.toInt(),
                triggerEpochMillis = trigger,
            )
            if (isValidSlot(slot)) {
                slots.add(slot)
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
        if (!file.exists()) {
            return
        }
        if (Files.isSymbolicLink(file.toPath())) {
            file.delete()
            return
        }
        if (!file.isFile) {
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
