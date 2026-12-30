/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Offline Android AlarmManager + NotificationManager scheduler (`V4-D13`).
 *
 * Uses `AlarmManager.setAndAllowWhileIdle` (zero `SCHEDULE_EXACT_ALARM`
 * permission required), verifies `slots.enc` contains the firing slot before
 * displaying any notification (`AND-006`), keeps lock-screen visibility
 * `VISIBILITY_PRIVATE` with neutral copy (`AND-010`), and deletes the
 * dedicated KeyStore wrap alias on `cancelAll` / vault wipe (`SEAM1-005`).
 */
object ReminderScheduler {
    const val CHANNEL_ID = "periodiq_local_reminders"
    const val ACTION_REMIND = "io.github.yui0818.periodiq.action.REMIND"
    const val EXTRA_WIRE_CODE = "k"
    const val EXTRA_REQUEST_CODE = "rc"
    const val EXTRA_NAV_TARGET = "piq_nav"

    val KNOWN_REQUEST_CODES: IntArray = intArrayOf(4201, 4202, 4203, 4204, 4205)

    val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "piq-reminder-worker").apply { isDaemon = true }
    }

    fun syncAndArm(context: Context, payload: EncryptedReminderPayload) {
        val appContext = context.applicationContext
        val store = ReminderSlotCryptoStore(appContext)
        val now = System.currentTimeMillis()
        val futureSlots = payload.slots
            .filter { ReminderSlotCryptoStore.isValidSlot(it) && it.triggerEpochMillis > now }
            .take(ReminderSlotCryptoStore.MAX_SLOTS)
        if (futureSlots.isEmpty()) {
            cancelAllAlarms(appContext)
            store.clear()
            return
        }
        val safeLocale = ReminderStrings.normalizeLocale(payload.locale)
        val cleanPayload = EncryptedReminderPayload(locale = safeLocale, slots = futureSlots)
        store.save(cleanPayload)
        ensureChannel(appContext, cleanPayload.locale)
        rescheduleAlarms(appContext, cleanPayload)
    }

    fun updateLocaleAndRearm(context: Context, locale: String) {
        val appContext = context.applicationContext
        val safeLocale = ReminderStrings.normalizeLocale(locale)
        ensureChannel(appContext, safeLocale)
        val store = ReminderSlotCryptoStore(appContext)
        val updated = store.updateLocale(safeLocale) ?: return
        rescheduleAlarms(appContext, updated)
    }

    fun rearmFromEncryptedStore(context: Context) {
        val appContext = context.applicationContext
        val store = ReminderSlotCryptoStore(appContext)
        val payload = store.loadOrNull()
        if (payload == null) {
            cancelAllAlarms(appContext)
            return
        }
        val now = System.currentTimeMillis()
        val futureSlots = payload.slots
            .filter { ReminderSlotCryptoStore.isValidSlot(it) && it.triggerEpochMillis > now }
            .take(ReminderSlotCryptoStore.MAX_SLOTS)
        if (futureSlots.isEmpty()) {
            cancelAllAlarms(appContext)
            store.clear()
            return
        }
        val cleanPayload = payload.copy(
            locale = ReminderStrings.normalizeLocale(payload.locale),
            slots = futureSlots,
        )
        if (futureSlots.size != payload.slots.size) {
            try {
                store.save(cleanPayload)
            } catch (_: Throwable) {
                store.clear()
            }
        }
        ensureChannel(appContext, cleanPayload.locale)
        rescheduleAlarms(appContext, cleanPayload)
    }

    fun cancelAll(context: Context) {
        val appContext = context.applicationContext
        var firstError: Throwable? = null
        try {
            cancelAllAlarms(appContext)
        } catch (ex: Throwable) {
            firstError = ex
        }
        val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        for (rc in KNOWN_REQUEST_CODES) {
            runCatching { nm?.cancel(rc) }.onFailure { ex ->
                if (firstError == null) firstError = ex
            }
        }
        try {
            ReminderSlotCryptoStore(appContext).clearAndDeleteKey()
        } catch (ex: Throwable) {
            if (firstError == null) firstError = ex
        }
        if (firstError != null) {
            throw firstError
        }
    }

    fun fireNeutralNotification(context: Context, wireCode: String, requestCode: Int) {
        val appContext = context.applicationContext
        if (wireCode !in ReminderSlotCryptoStore.ALLOWED_WIRE_CODES ||
            requestCode !in ReminderSlotCryptoStore.ALLOWED_REQUEST_CODES
        ) {
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = appContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) {
                return
            }
        }

        // AND-006: Abort ghost notifications if slots.enc is absent or no longer holds this slot.
        val store = ReminderSlotCryptoStore(appContext)
        val payload = store.loadOrNull() ?: return
        val matchingSlot = payload.slots.firstOrNull { slot ->
            slot.requestCode == requestCode && slot.wireCode == wireCode
        } ?: return

        val locale = ReminderStrings.normalizeLocale(payload.locale)
        ensureChannel(appContext, locale)

        val copy = ReminderStrings.copyFor(locale, matchingSlot.wireCode)
        val launchIntent = appContext.packageManager.getLaunchIntentForPackage(appContext.packageName)
            ?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                putExtra(EXTRA_NAV_TARGET, "calendar")
            }
        val contentIntent = launchIntent?.let { intent ->
            PendingIntent.getActivity(
                appContext,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        val publicVersion = Notification.Builder(appContext, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_periodiq_reminder)
            .setContentTitle(ReminderStrings.neutralTitle(locale))
            .setContentText(copy.body)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .build()

        val notification = Notification.Builder(appContext, CHANNEL_ID)
            // Patch #1: strict compile-time strong resource reference (never getIdentifier).
            .setSmallIcon(R.drawable.ic_stat_periodiq_reminder)
            .setContentTitle(copy.title)
            .setContentText(copy.body)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .apply {
                if (contentIntent != null) {
                    setContentIntent(contentIntent)
                }
            }
            .build()

        val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.notify(requestCode, notification)

        // Prune the delivered slot from slots.enc so later reboots will not replay it.
        val now = System.currentTimeMillis()
        val remaining = payload.slots.filter { slot ->
            slot.requestCode != requestCode && slot.triggerEpochMillis > now
        }
        if (remaining.isEmpty()) {
            store.clear()
        } else {
            try {
                store.save(payload.copy(locale = locale, slots = remaining))
            } catch (_: Throwable) {
                store.clear()
            }
        }
    }

    private fun rescheduleAlarms(context: Context, payload: EncryptedReminderPayload) {
        cancelAllAlarms(context)
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val now = System.currentTimeMillis()
        for (slot in payload.slots) {
            if (!ReminderSlotCryptoStore.isValidSlot(slot) || slot.triggerEpochMillis <= now) {
                continue
            }
            val intent = Intent(context, ReminderReceiver::class.java).apply {
                action = ACTION_REMIND
                putExtra(EXTRA_WIRE_CODE, slot.wireCode)
                putExtra(EXTRA_REQUEST_CODE, slot.requestCode)
            }
            val pi = PendingIntent.getBroadcast(
                context,
                slot.requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            alarmManager.setAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                slot.triggerEpochMillis,
                pi,
            )
        }
    }

    private fun cancelAllAlarms(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        for (rc in KNOWN_REQUEST_CODES) {
            runCatching {
                val intent = Intent(context, ReminderReceiver::class.java).apply {
                    action = ACTION_REMIND
                }
                val existing = PendingIntent.getBroadcast(
                    context,
                    rc,
                    intent,
                    PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
                )
                if (existing != null) {
                    alarmManager.cancel(existing)
                    existing.cancel()
                }
            }
        }
    }

    private fun ensureChannel(context: Context, locale: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            ReminderStrings.channelName(locale),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = ReminderStrings.channelDescription(locale)
            lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }
}
