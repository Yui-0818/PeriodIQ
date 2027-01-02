/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.app.Activity
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.file.Files
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * Zero-permission Android Storage Access Framework (SAF) file picker/saver and
 * one-shot read-only share bridge on `io.github.yui0818.periodiq/file_io`.
 *
 * Migrated to AndroidX Activity Result API (`AND-007`), clamps native import
 * reads strictly to `8 MiB`, reports `Long` byte counts without overflow,
 * distinguishes `n == 0` from EOF `-1`, and clears share cache on launch errors.
 */
class FileIoHandler(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "io.github.yui0818.periodiq/file_io"
        const val DEFAULT_MAX_IMPORT_BYTES = 8 * 1024 * 1024
        private const val READ_BUFFER_BYTES = 16 * 1024
        private val UNSAFE_FILE_CHARS = Regex("[^A-Za-z0-9._-]")
    }

    private sealed class PendingRequest {
        abstract val result: MethodChannel.Result

        data class Pick(
            override val result: MethodChannel.Result,
            val format: String,
            val maxBytes: Int,
        ) : PendingRequest()

        data class Save(
            override val result: MethodChannel.Result,
            val suggestedFileName: String,
            val content: String,
        ) : PendingRequest()
    }

    private val appContext: Context = activity.applicationContext
    private val channel: MethodChannel = MethodChannel(messenger, CHANNEL_NAME)
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "piq-file-io").apply { isDaemon = true }
    }
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
    private val lock = Any()

    private val pickLauncher: ActivityResultLauncher<Intent>? =
        (activity as? ComponentActivity)?.registerForActivityResult(
            ActivityResultContracts.StartActivityForResult(),
        ) { res ->
            handleActivityResult(res.resultCode, res.data, expectPick = true)
        }

    private val saveLauncher: ActivityResultLauncher<Intent>? =
        (activity as? ComponentActivity)?.registerForActivityResult(
            ActivityResultContracts.StartActivityForResult(),
        ) { res ->
            handleActivityResult(res.resultCode, res.data, expectPick = false)
        }

    @Volatile
    private var disposed: Boolean = false
    private var pending: PendingRequest? = null

    init {
        channel.setMethodCallHandler(this)
        // Purge any residual one-shot share files left over from prior sessions.
        runBackground { clearShareCacheSync() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed || executor.isShutdown) {
            result.success(mapOf("status" to "failed", "errorMessage" to "File IO handler disposed."))
            return
        }
        when (call.method) {
            "pickBackupFile" -> handlePickBackupFile(call, result)
            "saveExportFile" -> handleSaveExportFile(call, result)
            "shareExportFile" -> handleShareExportFile(call, result)
            "clearShareCache" -> {
                val scheduled = runBackground(runEvenIfDisposed = true) {
                    clearShareCacheSync()
                    postResult { result.success(null) }
                }
                if (!scheduled) {
                    result.success(null)
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        disposed = true
        channel.setMethodCallHandler(null)
        val dangling = synchronized(lock) {
            val current = pending
            pending = null
            current
        }
        dangling?.result?.success(mapOf("status" to "cancelled"))
        // AND-010: drain queued share-cache wipes instead of aborting via shutdownNow().
        executor.shutdown()
    }

    private fun handleActivityResult(resultCode: Int, data: Intent?, expectPick: Boolean) {
        val active = synchronized(lock) {
            val current = pending
            val matches = if (expectPick) current is PendingRequest.Pick else current is PendingRequest.Save
            if (!matches) {
                return
            }
            pending = null
            current
        } ?: return

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            active.result.success(mapOf("status" to "cancelled"))
            return
        }

        when (active) {
            is PendingRequest.Pick -> readPickedUriAsync(uri, active)
            is PendingRequest.Save -> writeExportUriAsync(uri, active)
        }
    }

    private fun handlePickBackupFile(call: MethodCall, result: MethodChannel.Result) {
        val launcher = pickLauncher
        if (launcher == null) {
            result.success(
                mapOf(
                    "status" to "failed",
                    "errorMessage" to "Activity Result API unavailable.",
                ),
            )
            return
        }
        val format = (call.argument<String>("format") ?: "json").lowercase()
        val rawMax = call.argument<Number>("maxBytes")?.toLong() ?: DEFAULT_MAX_IMPORT_BYTES.toLong()
        val maxBytes = rawMax.coerceIn(1L, DEFAULT_MAX_IMPORT_BYTES.toLong()).toInt()

        val acquired = synchronized(lock) {
            if (pending != null) {
                false
            } else {
                pending = PendingRequest.Pick(result = result, format = format, maxBytes = maxBytes)
                true
            }
        }
        if (!acquired) {
            result.success(
                mapOf(
                    "status" to "failed",
                    "errorMessage" to "Another file dialog is already open.",
                ),
            )
            return
        }

        val mimeTypes = when (format) {
            "csv" -> arrayOf(
                "text/csv",
                "text/comma-separated-values",
                "text/plain",
                "application/octet-stream",
            )
            else -> arrayOf(
                "application/json",
                "text/plain",
                "application/octet-stream",
            )
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, mimeTypes)
        }
        try {
            launcher.launch(intent)
        } catch (ex: Exception) {
            synchronized(lock) { pending = null }
            result.success(
                mapOf(
                    "status" to "failed",
                    "errorMessage" to (ex.message ?: "Unable to open document picker."),
                ),
            )
        }
    }

    private fun handleSaveExportFile(call: MethodCall, result: MethodChannel.Result) {
        val launcher = saveLauncher
        if (launcher == null) {
            result.success(
                mapOf(
                    "status" to "failed",
                    "errorMessage" to "Activity Result API unavailable.",
                ),
            )
            return
        }
        val format = (call.argument<String>("format") ?: "json").lowercase()
        val suggestedRaw = call.argument<String>("suggestedFileName") ?: "periodiq_backup.$format"
        val content = call.argument<String>("content")
        if (content == null) {
            result.success(
                mapOf("status" to "failed", "errorMessage" to "Missing export content."),
            )
            return
        }
        val safeName = sanitizeFileName(suggestedRaw, format)
        val acquired = synchronized(lock) {
            if (pending != null) {
                false
            } else {
                pending = PendingRequest.Save(
                    result = result,
                    suggestedFileName = safeName,
                    content = content,
                )
                true
            }
        }
        if (!acquired) {
            result.success(
                mapOf(
                    "status" to "failed",
                    "errorMessage" to "Another file dialog is already open.",
                ),
            )
            return
        }

        val mimeType = if (format == "csv") "text/csv" else "application/json"
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            putExtra(Intent.EXTRA_TITLE, safeName)
        }
        try {
            launcher.launch(intent)
        } catch (ex: Exception) {
            synchronized(lock) { pending = null }
            result.success(
                mapOf(
                    "status" to "failed",
                    "errorMessage" to (ex.message ?: "Unable to open save document dialog."),
                ),
            )
        }
    }

    private fun handleShareExportFile(call: MethodCall, result: MethodChannel.Result) {
        val format = (call.argument<String>("format") ?: "json").lowercase()
        val suggestedRaw = call.argument<String>("suggestedFileName") ?: "periodiq_backup.$format"
        val content = call.argument<String>("content")
        if (content == null) {
            result.success(
                mapOf("status" to "failed", "errorMessage" to "Missing export content."),
            )
            return
        }
        val safeName = sanitizeFileName(suggestedRaw, format)
        val mimeType = if (format == "csv") "text/csv" else "application/json"

        val scheduled = runBackground {
            if (disposed) return@runBackground
            try {
                // Zero-and-delete previous share payload before writing the new one.
                clearShareCacheSync()
                val exportsDir = File(appContext.cacheDir, ExportShareProvider.EXPORTS_DIR_NAME)
                if (!exportsDir.exists() && !exportsDir.mkdirs()) {
                    throw IllegalStateException("Unable to create export share cache directory.")
                }
                val target = File(exportsDir, safeName)
                val bytes = content.toByteArray(Charsets.UTF_8)
                try {
                    FileOutputStream(target).use { fos ->
                        fos.write(bytes)
                        fos.flush()
                        fos.fd.sync()
                    }
                } finally {
                    bytes.fill(0)
                }
                val shareUri = Uri.Builder()
                    .scheme("content")
                    .authority("${appContext.packageName}.export_share")
                    .appendPath(safeName)
                    .build()

                postResult {
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = mimeType
                            putExtra(Intent.EXTRA_STREAM, shareUri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            clipData = ClipData.newRawUri(safeName, shareUri)
                        }
                        val chooser = Intent.createChooser(sendIntent, null)
                        activity.startActivity(chooser)
                        result.success(
                            mapOf(
                                "status" to "ok",
                                "savedPath" to safeName,
                            ),
                        )
                    } catch (ex: Exception) {
                        // AND-010: never run synchronous random-access overwrite on Main thread.
                        runBackground(runEvenIfDisposed = true) { clearShareCacheSync() }
                        result.success(
                            mapOf(
                                "status" to "failed",
                                "errorMessage" to (ex.message ?: "Unable to launch share sheet."),
                            ),
                        )
                    }
                }
            } catch (ex: Exception) {
                clearShareCacheSync()
                postResult {
                    result.success(
                        mapOf(
                            "status" to "failed",
                            "errorMessage" to (ex.message ?: "Failed to prepare share file."),
                        ),
                    )
                }
            }
        }
        if (!scheduled) {
            result.success(mapOf("status" to "failed", "errorMessage" to "File IO handler disposed."))
        }
    }

    private fun readPickedUriAsync(uri: Uri, request: PendingRequest.Pick) {
        val scheduled = runBackground {
            if (disposed) return@runBackground
            val buffer = ByteArray(READ_BUFFER_BYTES)
            try {
                val meta = queryMetadata(uri)
                val reportedSize = meta.second
                if (reportedSize != null && reportedSize > request.maxBytes.toLong()) {
                    postResult {
                        request.result.success(
                            mapOf(
                                "status" to "tooLarge",
                                "sizeBytes" to reportedSize,
                            ),
                        )
                    }
                    return@runBackground
                }

                val out = ZeroingByteBuffer()
                var totalRead = 0L
                val payload: ByteArray
                try {
                    val stream = appContext.contentResolver.openInputStream(uri)
                        ?: throw IllegalStateException("Unable to open selected document.")
                    stream.use { input ->
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            if (n == 0) continue
                            totalRead += n.toLong()
                            if (totalRead > request.maxBytes.toLong()) {
                                postResult {
                                    request.result.success(
                                        mapOf(
                                            "status" to "tooLarge",
                                            "sizeBytes" to totalRead,
                                        ),
                                    )
                                }
                                return@runBackground
                            }
                            out.write(buffer, 0, n)
                        }
                    }
                    payload = out.toByteArray()
                } finally {
                    out.wipe()
                }
                val fileName = meta.first?.takeIf { it.isNotBlank() }
                    ?: "backup.${request.format}"
                // AND-010: guarantee payload.fill(0) runs even if Activity destroys before Main post executes.
                mainHandler.post {
                    try {
                        if (!disposed) {
                            request.result.success(
                                mapOf(
                                    "status" to "ok",
                                    "fileName" to fileName,
                                    "sizeBytes" to payload.size.toLong(),
                                    "bytes" to payload,
                                ),
                            )
                        }
                    } finally {
                        payload.fill(0)
                    }
                }
            } catch (ex: Exception) {
                postResult {
                    request.result.success(
                        mapOf(
                            "status" to "failed",
                            "errorMessage" to (ex.message ?: "Failed to read selected document."),
                        ),
                    )
                }
            } finally {
                buffer.fill(0)
            }
        }
        if (!scheduled) {
            request.result.success(mapOf("status" to "cancelled"))
        }
    }

    private fun writeExportUriAsync(uri: Uri, request: PendingRequest.Save) {
        val scheduled = runBackground {
            if (disposed) return@runBackground
            val bytes = request.content.toByteArray(Charsets.UTF_8)
            try {
                val outStream = try {
                    appContext.contentResolver.openOutputStream(uri, "wt")
                } catch (_: Exception) {
                    appContext.contentResolver.openOutputStream(uri, "w")
                } ?: throw IllegalStateException("Unable to open destination document for write.")
                outStream.use { output ->
                    output.write(bytes)
                    output.flush()
                }
                val displayName = queryMetadata(uri).first?.takeIf { it.isNotBlank() }
                    ?: request.suggestedFileName
                postResult {
                    request.result.success(
                        mapOf(
                            "status" to "ok",
                            "savedPath" to displayName,
                        ),
                    )
                }
            } catch (ex: Exception) {
                postResult {
                    request.result.success(
                        mapOf(
                            "status" to "failed",
                            "errorMessage" to (ex.message ?: "Failed to write export document."),
                        ),
                    )
                }
            } finally {
                bytes.fill(0)
            }
        }
        if (!scheduled) {
            request.result.success(mapOf("status" to "cancelled"))
        }
    }

    private fun queryMetadata(uri: Uri): Pair<String?, Long?> {
        var displayName: String? = null
        var size: Long? = null
        try {
            appContext.contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                        displayName = cursor.getString(nameIdx)
                    }
                    val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                        val candidate = cursor.getLong(sizeIdx)
                        if (candidate >= 0L) {
                            size = candidate
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Fall back to streaming size enforcement and suggested filename.
        }
        return displayName to size
    }

    private fun sanitizeFileName(raw: String, format: String): String {
        val base = raw.substringAfterLast('/').substringAfterLast('\\')
            .replace(UNSAFE_FILE_CHARS, "_")
            .trim('.')
            .take(100)
        val ext = if (format == "csv") ".csv" else ".json"
        val resolved = if (base.isEmpty()) "periodiq_backup$ext" else base
        return if (resolved.lowercase().endsWith(ext)) resolved else "$resolved$ext"
    }

    private fun clearShareCacheSync() {
        val exportsDir = File(appContext.cacheDir, ExportShareProvider.EXPORTS_DIR_NAME)
        if (!exportsDir.isDirectory) {
            return
        }
        val children = exportsDir.listFiles() ?: return
        for (child in children) {
            if (Files.isSymbolicLink(child.toPath())) {
                child.delete()
            } else if (child.isFile) {
                zeroAndDeleteFile(child)
            }
        }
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
        } catch (_: Exception) {
            // Always attempt deletion even if secure overwrite fails on cache FS.
        } finally {
            file.delete()
        }
    }

    private fun runBackground(runEvenIfDisposed: Boolean = false, task: () -> Unit): Boolean {
        if ((disposed && !runEvenIfDisposed) || executor.isShutdown) {
            return false
        }
        return try {
            executor.execute(task)
            true
        } catch (_: RejectedExecutionException) {
            false
        }
    }

    private fun postResult(action: () -> Unit) {
        mainHandler.post {
            if (!disposed) {
                action()
            }
        }
    }
}

/**
 * Pure-Kotlin growable byte buffer that zeroes superseded backing arrays on
 * growth and zeroes active storage on [wipe] (`AND-010`).
 */
internal class ZeroingByteBuffer(initialCapacity: Int = 16 * 1024) {
    private var buf: ByteArray = ByteArray(maxOf(initialCapacity, 64))
    private var count: Int = 0

    fun write(src: ByteArray, offset: Int, length: Int) {
        if (length <= 0) return
        ensureCapacity(count + length)
        src.copyInto(buf, destinationOffset = count, startIndex = offset, endIndex = offset + length)
        count += length
    }

    fun toByteArray(): ByteArray = buf.copyOfRange(0, count)

    internal fun backingArrayForTest(): ByteArray = buf

    fun wipe() {
        buf.fill(0)
        count = 0
    }

    private fun ensureCapacity(minCapacity: Int) {
        if (minCapacity <= buf.size) return
        var newCap = buf.size * 2
        if (newCap < minCapacity) newCap = minCapacity
        val next = ByteArray(newCap)
        buf.copyInto(next, destinationOffset = 0, startIndex = 0, endIndex = count)
        buf.fill(0)
        buf = next
    }
}
