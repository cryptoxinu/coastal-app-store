package app.coastal.android

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.time.Instant
import java.util.UUID

suspend fun Context.copyPhoto(uri: Uri): String = withContext(Dispatchers.IO) {
    require(uri.scheme == "content")
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    require(options.outWidth in 1..32768 && options.outHeight in 1..32768)
    options.inJustDecodeBounds = false
    while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 2048) {
        options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
    }
    val bitmap = requireNotNull(contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) })
    val photo = File(noBackupFilesDir, "${UUID.randomUUID()}.jpg")
    try {
        photo.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 90, it)) }
        photo.name
    } finally { bitmap.recycle() }
}

fun gpx(points: List<Point>) = buildString {
    appendLine("""<?xml version="1.0" encoding="UTF-8"?>""")
    appendLine("""<gpx version="1.1" creator="Coastal" xmlns="http://www.topografix.com/GPX/1/1"><trk>""")
    for (segment in points.groupBy { it.segment }.values) {
        appendLine("<trkseg>")
        for (fix in segment) {
            appendLine("""<trkpt lat="${fix.latitude}" lon="${fix.longitude}"><time>${Instant.ofEpochMilli(fix.time)}</time></trkpt>""")
        }
        appendLine("</trkseg>")
    }
    appendLine("</trk></gpx>")
}

suspend fun Context.shareRoute(points: List<Point>) {
    val uri = withContext(Dispatchers.IO) {
        val folder = File(cacheDir, "exports").apply { mkdirs() }
        folder.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86400000 }?.forEach { it.delete() }
        val file = File(folder, "${UUID.randomUUID()}.gpx")
        file.writeText(gpx(points))
        FileProvider.getUriForFile(this@shareRoute, "$packageName.routes", file)
    }
    val share = Intent(Intent.ACTION_SEND).setType("application/gpx+xml")
        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    startActivity(Intent.createChooser(share, "Share route"))
}
