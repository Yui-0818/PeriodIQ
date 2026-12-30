/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter MethodChannel bridge on `io.github.yui0818.periodiq/reminder`.
 */
class ReminderHandler(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/reminder"
        private const val REQUEST_POST_NOTIFICATIONS = 4209
    }

    private val appContext: Context = activity.applicationContext
    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val lock = Any()

    @Volatile
    private var disposed: Boolean = false
    private var pendingPermissionResult: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.error("disposed", "ReminderHandler is shut down.", null)
            return
        }
        when (call.method) {
            "requestPermission" -> handleRequestPermission(result)
            "syncSlots" -> handleSyncSlots(call, result)
            "updateLocale" -> handleUpdateLocale(call, result)
            "cancelAll" -> {
                ReminderScheduler.executor.execute {
                    try {
                        ReminderScheduler.cancelAll(appContext)
                        postSuccess(result, null)
                    } catch (ex: Throwable) {
                        postError(result, "cancel_failed", ex.message ?: "Failed to cancel reminders.")
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_POST_NOTIFICATIONS) {
            return false
        }
        val active = synchronized(lock) {
            val current = pendingPermissionResult
            pendingPermissionResult = null
            current
        } ?: return true

        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        active.success(if (granted) "granted" else "denied")
        return true
    }

    fun shutdown() {
        disposed = true
        channel.setMethodCallHandler(null)
        val dangling = synchronized(lock) {
            val current = pendingPermissionResult
            pendingPermissionResult = null
            current
        }
        dangling?.success("denied")
    }

    private fun handleRequestPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success("notRequired")
            return
        }
        val alreadyGranted = appContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        if (alreadyGranted) {
            result.success("granted")
            return
        }
        val acquired = synchronized(lock) {
            if (pendingPermissionResult != null) {
                false
            } else {
                pendingPermissionResult = result
                true
            }
        }
        if (!acquired) {
            result.success("denied")
            return
        }
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_POST_NOTIFICATIONS,
            )
        } catch (_: Throwable) {
            synchronized(lock) { pendingPermissionResult = null }
            result.success("denied")
        }
    }

    private fun handleSyncSlots(call: MethodCall, result: MethodChannel.Result) {
        val locale = ReminderStrings.normalizeLocale(call.argument<String>("locale"))
        val rawSlots = call.argument<List<*>>("slots").orEmpty()
        if (rawSlots.size > ReminderSlotCryptoStore.MAX_SLOTS) {
            result.error("invalid_args", "Too many reminder slots.", null)
            return
        }
        val parsedSlots = ArrayList<StoredReminderSlot>(rawSlots.size)
        for (entry in rawSlots) {
            val map = entry as? Map<*, *> ?: continue
            val id = (map["id"] as? String)?.trim().orEmpty()
            val wireCode = (map["k"] as? String)?.trim().orEmpty()
            val rawRc = (map["rc"] as? Number)?.toLong() ?: -1L
            val trigger = (map["t"] as? Number)?.toLong() ?: -1L
            if (rawRc !in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong()) continue
            val slot = StoredReminderSlot(
                id = id,
                wireCode = wireCode,
                requestCode = rawRc.toInt(),
                triggerEpochMillis = trigger,
            )
            if (ReminderSlotCryptoStore.isValidSlot(slot)) {
                parsedSlots.add(slot)
            }
        }
        val payload = EncryptedReminderPayload(locale = locale, slots = parsedSlots)
        ReminderScheduler.executor.execute {
            try {
                ReminderScheduler.syncAndArm(appContext, payload)
                postSuccess(result, null)
            } catch (ex: Throwable) {
                postError(result, "sync_failed", ex.message ?: "Failed to sync reminder slots.")
            }
        }
    }

    private fun handleUpdateLocale(call: MethodCall, result: MethodChannel.Result) {
        val locale = ReminderStrings.normalizeLocale(call.argument<String>("locale"))
        ReminderScheduler.executor.execute {
            try {
                ReminderScheduler.updateLocaleAndRearm(appContext, locale)
                postSuccess(result, null)
            } catch (ex: Throwable) {
                postError(result, "locale_failed", ex.message ?: "Failed to update reminder locale.")
            }
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post {
            if (!disposed) {
                result.success(value)
            }
        }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post {
            if (!disposed) {
                result.error(code, message, null)
            }
        }
    }
}
