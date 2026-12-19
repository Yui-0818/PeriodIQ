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
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Offline Android AlarmManager + NotificationManager scheduler (`V4-D13`).
 *
 * Uses `AlarmManager.setAndAllowWhileIdle` (zero `SCHEDULE_EXACT_ALARM`
 * permission required) and compile-time `R.drawable.ic_stat_periodiq_reminder`
 * (Patch #1: R8-safe strong resource reference).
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
        val futureSlots = payload.slots.filter { it.triggerEpochMillis > now }
        if (futureSlots.isEmpty()) {
            cancelAllAlarms(appContext)
            store.clear()
            return
        }
        val cleanPayload = payload.copy(slots = futureSlots)
        store.save(cleanPayload)
        ensureChannel(appContext, cleanPayload.locale)
        rescheduleAlarms(appContext, cleanPayload)
    }

    fun updateLocaleAndRearm(context: Context, locale: String) {
        val appContext = context.applicationContext
        ensureChannel(appContext, locale)
        val store = ReminderSlotCryptoStore(appContext)
        val updated = store.updateLocale(locale) ?: return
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
        val futureSlots = payload.slots.filter { it.triggerEpochMillis > now }
        if (futureSlots.isEmpty()) {
            cancelAllAlarms(appContext)
            store.clear()
            return
        }
        if (futureSlots.size != payload.slots.size) {
            try {
                store.save(payload.copy(slots = futureSlots))
            } catch (_: Throwable) {
                store.clear()
            }
        }
        ensureChannel(appContext, payload.locale)
        rescheduleAlarms(appContext, payload.copy(slots = futureSlots))
    }

    fun cancelAll(context: Context) {
        val appContext = context.applicationContext
        cancelAllAlarms(appContext)
        val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        for (rc in KNOWN_REQUEST_CODES) {
            nm?.cancel(rc)
        }
        ReminderSlotCryptoStore(appContext).clear()
    }

    fun fireNeutralNotification(context: Context, wireCode: String, requestCode: Int) {
        val appContext = context.applicationContext
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = appContext.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
            if (!granted) {
                return
            }
        }

        val store = ReminderSlotCryptoStore(appContext)
        val payload = store.loadOrNull()
        val locale = payload?.locale ?: Locale.getDefault().toLanguageTag()
        ensureChannel(appContext, locale)

        val copy = ReminderStrings.copyFor(locale, wireCode)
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

        val notification = Notification.Builder(appContext, CHANNEL_ID)
            // Patch #1: strict compile-time strong resource reference (never getIdentifier).
            .setSmallIcon(R.drawable.ic_stat_periodiq_reminder)
            .setContentTitle(copy.title)
            .setContentText(copy.body)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .apply {
                if (contentIntent != null) {
                    setContentIntent(contentIntent)
                }
            }
            .build()

        val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
        nm?.notify(requestCode, notification)

        // Prune the delivered slot from slots.enc so later reboots will not replay it.
        if (payload != null) {
            val now = System.currentTimeMillis()
            val remaining = payload.slots.filter { slot ->
                slot.requestCode != requestCode && slot.triggerEpochMillis > now
            }
            if (remaining.isEmpty()) {
                store.clear()
            } else {
                try {
                    store.save(payload.copy(slots = remaining))
                } catch (_: Throwable) {
                    store.clear()
                }
            }
        }
    }

    private fun rescheduleAlarms(context: Context, payload: EncryptedReminderPayload) {
        cancelAllAlarms(context)
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val now = System.currentTimeMillis()
        for (slot in payload.slots) {
            if (slot.triggerEpochMillis <= now) continue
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

    private fun ensureChannel(context: Context, locale: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            ReminderStrings.channelName(locale),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = ReminderStrings.channelDescription(locale)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }
}
