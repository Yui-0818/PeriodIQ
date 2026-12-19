/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * Strictly scoped read-only ContentProvider for one-shot backup export sharing.
 *
 * Only serves sanitized single-segment filenames residing inside
 * `cacheDir/exports/`. Never exported globally; access is granted strictly
 * per-URI via `Intent.FLAG_GRANT_READ_URI_PERMISSION`.
 */
class ExportShareProvider : ContentProvider() {

    companion object {
        const val EXPORTS_DIR_NAME = "exports"
        private val SAFE_NAME_REGEX = Regex("^[A-Za-z0-9._-]{1,128}$")
    }

    override fun onCreate(): Boolean = true

    override fun getType(uri: Uri): String {
        val name = uri.lastPathSegment?.lowercase().orEmpty()
        return when {
            name.endsWith(".json") -> "application/json"
            name.endsWith(".csv") -> "text/csv"
            else -> "application/octet-stream"
        }
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor? {
        val file = resolveSafeFile(uri) ?: return null
        val cols = projection?.takeIf { it.isNotEmpty() }
            ?: arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        val cursor = MatrixCursor(cols, 1)
        val row = Array<Any?>(cols.size) { index ->
            when (cols[index]) {
                OpenableColumns.DISPLAY_NAME -> file.name
                OpenableColumns.SIZE -> file.length()
                else -> null
            }
        }
        cursor.addRow(row)
        return cursor
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") {
            throw SecurityException("ExportShareProvider is strictly read-only.")
        }
        val file = resolveSafeFile(uri)
            ?: throw FileNotFoundException("Requested export file is unavailable.")
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        throw UnsupportedOperationException("ExportShareProvider is read-only.")
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
        throw UnsupportedOperationException("ExportShareProvider is read-only.")
    }

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int {
        throw UnsupportedOperationException("ExportShareProvider is read-only.")
    }

    private fun resolveSafeFile(uri: Uri): File? {
        val ctx = context ?: return null
        val segments = uri.pathSegments
        if (segments.size != 1) {
            return null
        }
        val fileName = segments[0]
        if (fileName == "." || fileName == ".." || !SAFE_NAME_REGEX.matches(fileName)) {
            return null
        }
        val exportsRoot = File(ctx.cacheDir, EXPORTS_DIR_NAME).canonicalFile
        val candidate = File(exportsRoot, fileName).canonicalFile
        val rootPrefix = exportsRoot.path.let { path ->
            if (path.endsWith(File.separator)) path else path + File.separator
        }
        if (!candidate.path.startsWith(rootPrefix)) {
            return null
        }
        if (!candidate.isFile) {
            return null
        }
        return candidate
    }
}
