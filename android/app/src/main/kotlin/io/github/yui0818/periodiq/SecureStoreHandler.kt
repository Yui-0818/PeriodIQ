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
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class SecureStoreHandler(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/secure_store"
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "periodiq_v4_vault_dek_wrap"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val IV_LENGTH_BYTES = 12
        private const val GCM_TAG_BITS = 128
    }

    private val appContext: Context = context.applicationContext
    private val storeDir: File = File(File(appContext.filesDir, "data"), ".secure_store")
    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)
    private val lock = Any()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "writeBytes" -> {
                val key = call.argument<String>("key")
                val bytes = call.argument<ByteArray>("bytes")
                if (key.isNullOrBlank() || bytes == null) {
                    result.error("invalid_args", "Expected non-empty 'key' and 'bytes'.", null)
                    return
                }
                try {
                    writeEntry(key, bytes)
                    result.success(null)
                } catch (ex: Exception) {
                    result.error("secure_store_write_failed", "Failed to persist secure store entry.", null)
                }
            }
            "readBytes" -> {
                val key = call.argument<String>("key")
                if (key.isNullOrBlank()) {
                    result.error("invalid_args", "Expected non-empty 'key'.", null)
                    return
                }
                try {
                    result.success(readEntry(key))
                } catch (ex: Exception) {
                    result.error("secure_store_read_failed", "Failed to read secure store entry.", null)
                }
            }
            "delete" -> {
                val key = call.argument<String>("key")
                if (key.isNullOrBlank()) {
                    result.error("invalid_args", "Expected non-empty 'key'.", null)
                    return
                }
                try {
                    deleteEntry(key)
                    result.success(null)
                } catch (ex: Exception) {
                    result.error("secure_store_delete_failed", "Failed to delete secure store entry.", null)
                }
            }
            "deleteAll" -> {
                try {
                    deleteAllEntries()
                    result.success(null)
                } catch (ex: Exception) {
                    result.error("secure_store_delete_failed", "Failed to clear secure store.", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        channel.setMethodCallHandler(null)
    }

    private fun writeEntry(key: String, plaintext: ByteArray) {
        synchronized(lock) {
            if (!storeDir.exists() && !storeDir.mkdirs()) {
                throw IllegalStateException("Unable to create secure store directory.")
            }
            val secretKey = getOrCreateSecretKey()
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, secretKey)
            val iv = cipher.iv
            if (iv == null || iv.size != IV_LENGTH_BYTES) {
                throw IllegalStateException("Unexpected GCM IV length.")
            }
            val ciphertext = cipher.doFinal(plaintext)
            val payload = ByteArray(IV_LENGTH_BYTES + ciphertext.size)
            iv.copyInto(payload, destinationOffset = 0)
            ciphertext.copyInto(payload, destinationOffset = IV_LENGTH_BYTES)

            val target = entryFile(key)
            val tmp = File(storeDir, "${target.name}.tmp")
            FileOutputStream(tmp).use { fos ->
                fos.write(payload)
                fos.flush()
                fos.fd.sync()
            }
            if (!tmp.renameTo(target)) {
                zeroAndDeleteFile(tmp)
                throw IllegalStateException("Atomic rename failed for secure store entry.")
            }
        }
    }

    private fun readEntry(key: String): ByteArray? {
        synchronized(lock) {
            val target = entryFile(key)
            if (!target.isFile) {
                return null
            }
            val blob = target.readBytes()
            if (blob.size <= IV_LENGTH_BYTES) {
                throw IllegalStateException("Corrupted secure store payload.")
            }
            val iv = blob.copyOfRange(0, IV_LENGTH_BYTES)
            val ciphertext = blob.copyOfRange(IV_LENGTH_BYTES, blob.size)
            val secretKey = getExistingSecretKey()
                ?: throw IllegalStateException("AndroidKeyStore key missing.")
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
            return cipher.doFinal(ciphertext)
        }
    }

    private fun deleteEntry(key: String) {
        synchronized(lock) {
            val target = entryFile(key)
            val tmp = File(storeDir, "${target.name}.tmp")
            zeroAndDeleteFile(tmp)
            zeroAndDeleteFile(target)
        }
    }

    private fun deleteAllEntries() {
        synchronized(lock) {
            if (!storeDir.isDirectory) {
                return
            }
            val children = storeDir.listFiles() ?: return
            for (child in children) {
                if (child.isFile) {
                    zeroAndDeleteFile(child)
                }
            }
        }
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

    private fun entryFile(key: String): File {
        val sanitized = sanitizeKey(key)
        return File(storeDir, "$sanitized.bin")
    }

    private fun sanitizeKey(key: String): String {
        val safeRegex = Regex("^[A-Za-z0-9_-]{1,64}$")
        if (safeRegex.matches(key)) {
            return key
        }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(key.toByteArray(Charsets.UTF_8))
        val hex = digest.joinToString("") { "%02x".format(it) }
        return "k_$hex"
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
        } finally {
            file.delete()
        }
    }
}
