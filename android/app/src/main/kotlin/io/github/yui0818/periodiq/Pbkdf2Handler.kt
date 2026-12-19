/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

class Pbkdf2Handler(
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/crypto"
        private const val MIN_ITERATIONS = 1
        private const val MAX_ITERATIONS = 2_000_000
        private const val REQUIRED_KEY_LENGTH = 32
        private val BLOCK_INDEX_1 = byteArrayOf(0, 0, 0, 1)

        private val nativeLoaded: Boolean = try {
            System.loadLibrary("piq_pbkdf2")
            true
        } catch (_: UnsatisfiedLinkError) {
            false
        }
    }

    private external fun nativeDeriveHmacSha256(
        passphraseBytes: ByteArray,
        salt: ByteArray,
        iterations: Int,
        keyLength: Int,
    ): ByteArray?

    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)
    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler: Handler = Handler(Looper.getMainLooper())

    @Volatile
    private var disposed: Boolean = false

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "deriveKey") {
            result.notImplemented()
            return
        }
        val passphrase = call.argument<String>("passphrase")
        val salt = call.argument<ByteArray>("salt")
        val iterations = call.argument<Number>("iterations")?.toInt()
        val keyLength = call.argument<Number>("keyLength")?.toInt()

        if (passphrase == null || salt == null || iterations == null || keyLength == null) {
            result.error("invalid_args", "Missing required PBKDF2 arguments.", null)
            return
        }
        if (iterations < MIN_ITERATIONS || iterations > MAX_ITERATIONS) {
            result.error(
                "invalid_iterations",
                "iterations must be in $MIN_ITERATIONS..$MAX_ITERATIONS.",
                null,
            )
            return
        }
        if (keyLength != REQUIRED_KEY_LENGTH) {
            result.error(
                "invalid_key_length",
                "keyLength must be $REQUIRED_KEY_LENGTH.",
                null,
            )
            return
        }
        if (disposed || executor.isShutdown) {
            result.error("disposed", "PBKDF2 handler is shut down.", null)
            return
        }

        val saltCopy = salt.copyOf()
        executor.execute {
            if (disposed) {
                return@execute
            }
            try {
                val derived = deriveHmacSha256(passphrase, saltCopy, iterations)
                mainHandler.post {
                    if (!disposed) {
                        result.success(derived)
                    }
                }
            } catch (ex: Throwable) {
                mainHandler.post {
                    if (!disposed) {
                        result.error("pbkdf2_failed", "PBKDF2 derivation failed: ${ex.javaClass.simpleName}", null)
                    }
                }
            } finally {
                saltCopy.fill(0)
            }
        }
    }

    fun shutdown() {
        disposed = true
        channel.setMethodCallHandler(null)
        executor.shutdownNow()
    }

    private fun tryDeriveNativeAscii(
        passphrase: String,
        salt: ByteArray,
        iterations: Int,
    ): ByteArray? {
        val chars = passphrase.toCharArray()
        val spec = PBEKeySpec(chars, salt, iterations, REQUIRED_KEY_LENGTH * 8)
        return try {
            val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            val encoded = factory.generateSecret(spec).encoded
            if (encoded != null && encoded.size == REQUIRED_KEY_LENGTH) encoded else null
        } catch (_: Exception) {
            null
        } finally {
            spec.clearPassword()
            chars.fill('\u0000')
        }
    }

    private fun deriveHmacSha256(
        passphrase: String,
        salt: ByteArray,
        iterations: Int,
    ): ByteArray {
        val rawKey = passphrase.toByteArray(Charsets.UTF_8)
        try {
            if (nativeLoaded) {
                val nativeOut = nativeDeriveHmacSha256(
                    rawKey,
                    salt,
                    iterations,
                    REQUIRED_KEY_LENGTH,
                )
                if (nativeOut != null && nativeOut.size == REQUIRED_KEY_LENGTH) {
                    return nativeOut
                }
            }
            if (passphrase.isNotEmpty() && passphrase.all { it.code in 0x01..0x7F }) {
                val fast = tryDeriveNativeAscii(passphrase, salt, iterations)
                if (fast != null) {
                    return fast
                }
            }
            // JCE SecretKeySpec rejects an empty byte array; a single 0x00 byte pads
            // to the exact same 64-byte all-zero HMAC-SHA256 key block per RFC 2104.
            val specKey = if (rawKey.isEmpty()) ByteArray(1) else rawKey
            val mac = Mac.getInstance("HmacSHA256")
            val previous = ByteArray(REQUIRED_KEY_LENGTH)
            val accumulator = ByteArray(REQUIRED_KEY_LENGTH)
            try {
                mac.init(SecretKeySpec(specKey, "HmacSHA256"))
                check(mac.macLength == REQUIRED_KEY_LENGTH) {
                    "Unexpected HmacSHA256 digest length: ${mac.macLength}"
                }

                mac.update(salt)
                mac.update(BLOCK_INDEX_1)
                mac.doFinal(previous, 0)
                previous.copyInto(accumulator)

                for (i in 1 until iterations) {
                    mac.update(previous)
                    mac.doFinal(previous, 0)
                    for (j in 0 until REQUIRED_KEY_LENGTH) {
                        accumulator[j] = (accumulator[j].toInt() xor previous[j].toInt()).toByte()
                    }
                }
                return accumulator.copyOf()
            } finally {
                specKey.fill(0)
                previous.fill(0)
                accumulator.fill(0)
            }
        } finally {
            rawKey.fill(0)
        }
    }
}
