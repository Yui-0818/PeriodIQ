/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.UserNotAuthenticatedException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.file.Files
import java.security.InvalidKeyException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.ProviderException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import javax.crypto.AEADBadTagException
import javax.crypto.BadPaddingException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Hardware-backed AndroidKeyStore AES-256-GCM store for optional escrowed DEK
 * blobs (`io.github.yui0818.periodiq/secure_store`).
 *
 * Security & upgrade invariants (`CRV-006`):
 * - All KeyStore and file I/O runs off the UI thread on a dedicated
 *   single-thread executor.
 * - Encrypt/decrypt binds the UTF-8 key name as GCM AAD (`updateAAD(key)`).
 * - Existing v4.1.0 pre-AAD ciphertexts are read once via a legacy no-AAD
 *   fallback and transparently re-sealed in-place with key-name AAD.
 * - `deleteAll` zero-deletes all entry files (skipping symlinks) and deletes
 *   the `periodiq_v4_vault_dek_wrap` AndroidKeyStore alias.
 */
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
        private const val MAX_ENTRY_BYTES = 64 * 1024
        private val SAFE_KEY_REGEX = Regex("^[A-Za-z0-9_-]{1,64}$")
    }

    private val appContext: Context = context.applicationContext
    private val storeDir: File = File(File(appContext.filesDir, "data"), ".secure_store")
    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "piq-secure-store").apply { isDaemon = true }
    }
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val lock = Any()

    @Volatile
    private var disposed: Boolean = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed || executor.isShutdown) {
            result.error("disposed", "Secure store handler is shut down.", null)
            return
        }
        when (call.method) {
            "writeBytes" -> {
                val key = call.argument<String>("key")
                val bytes = call.argument<ByteArray>("bytes")
                if (key.isNullOrBlank() || bytes == null) {
                    result.error("invalid_args", "Expected non-empty 'key' and 'bytes'.", null)
                    return
                }
                if (bytes.size > MAX_ENTRY_BYTES) {
                    result.error("invalid_args", "Secure store payload exceeds maximum size.", null)
                    return
                }
                val bytesCopy = bytes.copyOf()
                runOffMain(
                    result = result,
                    errorCode = "secure_store_write_failed",
                    errorMessage = "Failed to persist secure store entry.",
                    onCleanup = { bytesCopy.fill(0) },
                ) {
                    writeEntry(key, bytesCopy)
                    null
                }
            }
            "readBytes" -> {
                val key = call.argument<String>("key")
                if (key.isNullOrBlank()) {
                    result.error("invalid_args", "Expected non-empty 'key'.", null)
                    return
                }
                runOffMain(
                    result = result,
                    errorCode = "secure_store_read_failed",
                    errorMessage = "Failed to read secure store entry.",
                    zeroByteArrayAfterReply = true,
                ) {
                    readEntry(key)
                }
            }
            "delete" -> {
                val key = call.argument<String>("key")
                if (key.isNullOrBlank()) {
                    result.error("invalid_args", "Expected non-empty 'key'.", null)
                    return
                }
                runOffMain(
                    result = result,
                    errorCode = "secure_store_delete_failed",
                    errorMessage = "Failed to delete secure store entry.",
                    runEvenIfDisposed = true,
                ) {
                    deleteEntry(key)
                    null
                }
            }
            "deleteAll" -> {
                runOffMain(
                    result = result,
                    errorCode = "secure_store_delete_failed",
                    errorMessage = "Failed to clear secure store.",
                    runEvenIfDisposed = true,
                ) {
                    deleteAllEntries()
                    null
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        disposed = true
        channel.setMethodCallHandler(null)
        // AND-010: use shutdown() instead of shutdownNow() so queued wipes drain cleanly.
        executor.shutdown()
    }

    private fun runOffMain(
        result: MethodChannel.Result,
        errorCode: String,
        errorMessage: String,
        zeroByteArrayAfterReply: Boolean = false,
        runEvenIfDisposed: Boolean = false,
        onCleanup: (() -> Unit)? = null,
        block: () -> Any?,
    ) {
        try {
            executor.execute {
                var value: Any? = null
                var handedOff = false
                try {
                    if (disposed && !runEvenIfDisposed) {
                        return@execute
                    }
                    value = block()
                    if (disposed) {
                        return@execute
                    }
                    val replyValue = value
                    handedOff = true
                    mainHandler.post {
                        try {
                            if (!disposed) {
                                result.success(replyValue)
                            }
                        } finally {
                            if (zeroByteArrayAfterReply && replyValue is ByteArray) {
                                replyValue.fill(0)
                            }
                        }
                    }
                } catch (_: Throwable) {
                    mainHandler.post {
                        if (!disposed) {
                            result.error(errorCode, errorMessage, null)
                        }
                    }
                } finally {
                    onCleanup?.invoke()
                    if (!handedOff && zeroByteArrayAfterReply && value is ByteArray) {
                        value.fill(0)
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            onCleanup?.invoke()
            result.error("disposed", "Secure store handler is shut down.", null)
        }
    }

    private fun writeEntry(key: String, plaintext: ByteArray) {
        synchronized(lock) {
            writeEntryLocked(key, plaintext)
        }
    }

    private fun writeEntryLocked(key: String, plaintext: ByteArray) {
        if (!storeDir.exists() && !storeDir.mkdirs()) {
            throw IllegalStateException("Unable to create secure store directory.")
        }
        // AND-003 (ERR-06): self-heal invalidated AndroidKeyStore alias strictly on write
        // (never on read, so DATA-007 reconciles cleanly on next passphrase unlock).
        val aad = key.toByteArray(Charsets.UTF_8)
        try {
            SecureStoreSelfHeal.runWriteWithSelfHeal(
                isRecoverableKeyError = { ex ->
                    ex is KeyPermanentlyInvalidatedException ||
                        ex is UserNotAuthenticatedException ||
                        ex is InvalidKeyException ||
                        ex is ProviderException
                },
                isAuthNotSatisfied = { ex -> ex is UserNotAuthenticatedException },
                deleteAlias = { deleteKeyStoreAliasLocked() },
                attemptWrite = { forceDisableUnlockedRequired ->
                    sealAndWriteEntryLocked(key, plaintext, aad, forceDisableUnlockedRequired)
                },
            )
        } finally {
            aad.fill(0)
        }
    }

    private fun sealAndWriteEntryLocked(
        key: String,
        plaintext: ByteArray,
        aad: ByteArray,
        forceDisableUnlockedRequired: Boolean,
    ) {
        val secretKey = if (forceDisableUnlockedRequired) {
            generateKey(unlockedDeviceRequired = false)
        } else {
            getOrCreateSecretKey()
        }
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey)
        cipher.updateAAD(aad)
        val iv = cipher.iv
        if (iv == null || iv.size != IV_LENGTH_BYTES) {
            throw IllegalStateException("Unexpected GCM IV length.")
        }
        val ciphertext = cipher.doFinal(plaintext)
        val payload = ByteArray(IV_LENGTH_BYTES + ciphertext.size)
        val target = entryFile(key)
        val tmp = File(storeDir, "${target.name}.tmp")
        try {
            iv.copyInto(payload, destinationOffset = 0)
            ciphertext.copyInto(payload, destinationOffset = IV_LENGTH_BYTES)
            FileOutputStream(tmp).use { fos ->
                fos.write(payload)
                fos.flush()
                fos.fd.sync()
            }
            if (!tmp.renameTo(target)) {
                zeroAndDeleteFile(tmp)
                throw IllegalStateException("Atomic rename failed for secure store entry.")
            }
        } catch (ex: Exception) {
            zeroAndDeleteFile(tmp)
            throw ex
        } finally {
            ciphertext.fill(0)
            payload.fill(0)
        }
    }

    private fun readEntry(key: String): ByteArray? {
        synchronized(lock) {
            val target = entryFile(key)
            if (Files.isSymbolicLink(target.toPath()) || !target.isFile) {
                return null
            }
            if (target.length() > (MAX_ENTRY_BYTES + IV_LENGTH_BYTES + 64).toLong()) {
                throw IllegalStateException("Corrupted oversized secure store payload.")
            }
            val blob = target.readBytes()
            if (blob.size <= IV_LENGTH_BYTES) {
                blob.fill(0)
                throw IllegalStateException("Corrupted secure store payload.")
            }
            val iv = blob.copyOfRange(0, IV_LENGTH_BYTES)
            val ciphertext = blob.copyOfRange(IV_LENGTH_BYTES, blob.size)
            val aad = key.toByteArray(Charsets.UTF_8)
            try {
                val secretKey = getExistingSecretKey()
                    ?: throw IllegalStateException("AndroidKeyStore key missing.")
                return try {
                    val cipher = Cipher.getInstance(TRANSFORMATION)
                    cipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                    cipher.updateAAD(aad)
                    cipher.doFinal(ciphertext)
                } catch (ex: Throwable) {
                    if (ex !is AEADBadTagException && ex !is BadPaddingException) {
                        throw ex
                    }
                    // One-time v4.1.0 compatibility fallback: pre-AAD ciphertexts are
                    // decrypted once without AAD and immediately re-sealed with key-name AAD.
                    val legacyCipher = Cipher.getInstance(TRANSFORMATION)
                    legacyCipher.init(Cipher.DECRYPT_MODE, secretKey, GCMParameterSpec(GCM_TAG_BITS, iv))
                    val legacyPlaintext = legacyCipher.doFinal(ciphertext)
                    try {
                        writeEntryLocked(key, legacyPlaintext)
                    } catch (_: Throwable) {
                        // Preserve successful read even if opportunistic re-seal hits IO contention;
                        // subsequent read will retry re-seal.
                    }
                    legacyPlaintext
                }
            } finally {
                blob.fill(0)
                iv.fill(0)
                ciphertext.fill(0)
                aad.fill(0)
            }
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
            if (storeDir.isDirectory) {
                val children = storeDir.listFiles()
                if (children != null) {
                    for (child in children) {
                        if (Files.isSymbolicLink(child.toPath())) {
                            child.delete()
                        } else if (child.isFile) {
                            zeroAndDeleteFile(child)
                        }
                    }
                }
            }
            deleteKeyStoreAliasLocked()
        }
    }

    private fun deleteKeyStoreAliasLocked() {
        runCatching {
            val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER)
            keyStore.load(null)
            if (keyStore.containsAlias(KEY_ALIAS)) {
                keyStore.deleteEntry(KEY_ALIAS)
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
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                return generateKey(unlockedDeviceRequired = true)
            } catch (_: Throwable) {
                deleteKeyStoreAliasLocked()
            }
        }
        return generateKey(unlockedDeviceRequired = false)
    }

    private fun generateKey(unlockedDeviceRequired: Boolean): SecretKey {
        val keyGenerator = KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES,
            KEYSTORE_PROVIDER,
        )
        val builder = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setRandomizedEncryptionRequired(true)
        if (unlockedDeviceRequired && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setUnlockedDeviceRequired(true)
        }
        keyGenerator.init(builder.build())
        return keyGenerator.generateKey()
    }

    private fun entryFile(key: String): File {
        val sanitized = sanitizeKey(key)
        return File(storeDir, "$sanitized.bin")
    }

    private fun sanitizeKey(key: String): String {
        if (SAFE_KEY_REGEX.matches(key)) {
            return key
        }
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(key.toByteArray(Charsets.UTF_8))
        val hex = digest.joinToString("") { "%02x".format(it) }
        return "k_$hex"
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

/**
 * Pure-Kotlin write-only KeyStore self-heal helper (`AND-003`, `ERR-06`).
 * Deletes the alias and retries exactly once on recoverable KeyStore failures.
 */
internal object SecureStoreSelfHeal {
    fun runWriteWithSelfHeal(
        isRecoverableKeyError: (Throwable) -> Boolean,
        isAuthNotSatisfied: (Throwable) -> Boolean,
        deleteAlias: () -> Unit,
        attemptWrite: (forceDisableUnlockedRequired: Boolean) -> Unit,
    ) {
        try {
            attemptWrite(false)
        } catch (ex: Throwable) {
            if (!isRecoverableKeyError(ex)) {
                throw ex
            }
            deleteAlias()
            attemptWrite(isAuthNotSatisfied(ex))
        }
    }
}
