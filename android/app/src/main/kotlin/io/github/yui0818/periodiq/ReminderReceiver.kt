/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Non-exported receiver handling fired local alarms and the 4 OS reschedule
 * broadcasts (`BOOT_COMPLETED`, `TIMEZONE_CHANGED`, `TIME_SET`,
 * `MY_PACKAGE_REPLACED`).
 *
 * Uses `goAsync()` with an idempotent `finishOnce()` guard, enforces native
 * wire-code / request-code allowlists, and swallows any KeyStore/IO error
 * safely so background broadcasts never crash.
 */
class ReminderReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context?, intent: Intent?) {
        val appContext = context?.applicationContext ?: return
        val action = intent?.action ?: return

        val pendingResult = goAsync()
        val finished = AtomicBoolean(false)
        fun finishOnce() {
            if (finished.compareAndSet(false, true)) {
                try {
                    pendingResult.finish()
                } catch (_: Throwable) {
                    // Ignore duplicate or already-completed finish calls.
                }
            }
        }

        val wireCode = intent.getStringExtra(ReminderScheduler.EXTRA_WIRE_CODE) ?: ""
        val requestCode = intent.getIntExtra(ReminderScheduler.EXTRA_REQUEST_CODE, -1)

        try {
            ReminderScheduler.executor.execute {
                try {
                    when (action) {
                        ReminderScheduler.ACTION_REMIND -> {
                            if (wireCode in ReminderSlotCryptoStore.ALLOWED_WIRE_CODES &&
                                requestCode in ReminderSlotCryptoStore.ALLOWED_REQUEST_CODES
                            ) {
                                ReminderScheduler.fireNeutralNotification(
                                    appContext,
                                    wireCode,
                                    requestCode,
                                )
                            }
                        }
                        Intent.ACTION_BOOT_COMPLETED,
                        Intent.ACTION_TIMEZONE_CHANGED,
                        Intent.ACTION_TIME_CHANGED,
                        Intent.ACTION_MY_PACKAGE_REPLACED,
                        -> {
                            ReminderScheduler.rearmFromEncryptedStore(appContext)
                        }
                    }
                } catch (_: Throwable) {
                    // Fail safely in background receiver without crashing.
                } finally {
                    finishOnce()
                }
            }
        } catch (_: Throwable) {
            finishOnce()
        }
    }
}
