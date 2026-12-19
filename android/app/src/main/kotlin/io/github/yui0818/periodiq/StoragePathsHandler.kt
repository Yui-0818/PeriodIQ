/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class StoragePathsHandler(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/storage"
        private const val DIR_DATA = "data"
        private const val DIR_SNAPSHOTS = "snapshots"
        private const val LEGACY_DB_FILE = "app.db"
    }

    private val appContext: Context = context.applicationContext
    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "resolveLocations") {
            result.notImplemented()
            return
        }
        val dataDir = File(appContext.filesDir, DIR_DATA)
        val legacyV3Db = File(dataDir, LEGACY_DB_FILE)
        val snapshotsDir = File(dataDir, DIR_SNAPSHOTS)
        result.success(
            mapOf(
                "dataDirPath" to dataDir.absolutePath,
                "legacyV3DbPath" to legacyV3Db.absolutePath,
                "snapshotsDirPath" to snapshotsDir.absolutePath,
            ),
        )
    }

    fun shutdown() {
        channel.setMethodCallHandler(null)
    }
}
