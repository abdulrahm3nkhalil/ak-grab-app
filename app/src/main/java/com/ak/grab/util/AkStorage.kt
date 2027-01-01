package com.ak.grab.util

import android.content.ContentUris
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.util.Locale

/**
 * What AK Grab has actually written to the phone, for the Storage screen.
 *
 * A download is published into MediaStore and the staged copy is deleted, so the MediaStore row is
 * the file: it is what the gallery shows and what a person sees in Files. Listing the public
 * folder with File.listFiles() would come back empty on Android 11 and later, because an app cannot
 * read a directory it does not own; asking MediaStore for rows this package owns is the query that
 * actually answers "what is mine on this phone".
 *
 * Deleting goes back through the same row, so the file leaves the gallery and Files as well, not
 * only our list. On API 29 and later a package may delete its own media without asking anyone.
 */
object AkStorage {

    data class Entry(val uri: Uri, val name: String, val relative: String, val size: Long)

    private val COLLECTION: Uri =
        if (Build.VERSION.SDK_INT >= 29) MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL)
        else MediaStore.Files.getContentUri("external")

    /** The app's own media, biggest first. Empty below API 29, where ownership cannot be filtered. */
    fun entries(context: Context): List<Entry> {
        val out = mutableListOf<Entry>()
        if (Build.VERSION.SDK_INT < 29) return out
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.RELATIVE_PATH
        )
        val selection = "${MediaStore.MediaColumns.OWNER_PACKAGE_NAME}=?"
        runCatching {
            context.contentResolver.query(
                COLLECTION,
                projection,
                selection,
                arrayOf(context.packageName),
                "${MediaStore.MediaColumns.SIZE} DESC"
            )?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getLong(0)
                    out.add(
                        Entry(
                            uri = ContentUris.withAppendedId(COLLECTION, id),
                            name = cursor.getString(1) ?: "",
                            relative = cursor.getString(3) ?: "",
                            size = cursor.getLong(2)
                        )
                    )
                }
            }
        }
        return out
    }

    /** Bytes the app is holding outside MediaStore: staging, cache, the engine's own download. */
    fun privateBytes(context: Context): Long {
        var total = 0L
        listOf(
            runCatching { FileUtil.getDefaultApplicationPath() }.getOrNull(),
            runCatching { FileUtil.getCacheDownloadsPath(context) }.getOrNull(),
            runCatching { FileUtil.getCacheYTDLPPath(context) }.getOrNull()
        ).forEach { path ->
            val root = path?.let { File(it) } ?: return@forEach
            if (root.isDirectory) {
                total += root.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            }
        }
        return total
    }

    fun freeBytes(): Long = runCatching { Environment.getExternalStorageDirectory().usableSpace }.getOrDefault(0L)

    fun delete(context: Context, entry: Entry): Boolean = runCatching {
        context.contentResolver.delete(entry.uri, null, null) > 0
    }.getOrDefault(false)

    /** Sizes a person can read: 1.4 MB, not 1468006. */
    fun format(bytes: Long): String {
        if (bytes < 1024) return "$bytes B"
        val units = listOf("KB", "MB", "GB", "TB")
        var value = bytes / 1024.0
        var unit = 0
        while (value >= 1024 && unit < units.lastIndex) {
            value /= 1024
            unit++
        }
        return String.format(Locale.US, "%.1f %s", value, units[unit])
    }
}
