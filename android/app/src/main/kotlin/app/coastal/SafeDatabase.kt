package app.coastal.android

import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID

private const val DAMAGED = ".damaged-"
private const val MOVING = ".moving"
private val header = "SQLite format 3\u0000".toByteArray()

/// The name carries when the copy was made. A file's own date can be older, or fail to change.
internal fun damagedCopy(file: File) = File("${file.path}$DAMAGED${System.currentTimeMillis()}-${UUID.randomUUID()}")

/// Older copies were named without a time, so those fall back to the file's date.
internal fun damagedCopies(file: File, before: Long): List<File> = file.parentFile?.listFiles().orEmpty().filter {
    it.name.startsWith(file.name + DAMAGED) && madeAt(it, file) <= before
}

private fun madeAt(copy: File, original: File): Long =
    copy.name.removePrefix(original.name + DAMAGED).substringBefore('-').takeIf { it.length == 13 }?.toLongOrNull()
        ?: copy.lastModified()

/// True only for 16 bytes that aren't SQLite's. One read can return fewer bytes than asked for, and a file that is
/// short or unreadable proves nothing. SQLite makes its own check when it opens the file.
internal fun notDatabase(input: InputStream): Boolean {
    val start = ByteArray(header.size)
    var size = 0
    while (size < start.size) {
        val count = input.read(start, size, start.size - size)
        if (count < 0) return false
        size += count
    }
    return !start.contentEquals(header)
}

// Android's default corruption callback removes the database. Keep it and its journal together.
internal class SafeDatabase(private val warn: () -> Unit) : SupportSQLiteOpenHelper.Factory {
    override fun create(configuration: SupportSQLiteOpenHelper.Configuration): SupportSQLiteOpenHelper {
        val original = configuration.callback
        val file = configuration.context.getDatabasePath(requireNotNull(configuration.name))
        val callback = object : SupportSQLiteOpenHelper.Callback(original.version) {
            override fun onConfigure(db: SupportSQLiteDatabase) = original.onConfigure(db)
            override fun onCreate(db: SupportSQLiteDatabase) = original.onCreate(db)
            override fun onUpgrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) =
                original.onUpgrade(db, oldVersion, newVersion)
            override fun onDowngrade(db: SupportSQLiteDatabase, oldVersion: Int, newVersion: Int) =
                original.onDowngrade(db, oldVersion, newVersion)
            override fun onOpen(db: SupportSQLiteDatabase) = original.onOpen(db)
            override fun onCorruption(db: SupportSQLiteDatabase) {
                if (db.isOpen) db.close()
                quarantine(file)
            }
        }
        val config = SupportSQLiteOpenHelper.Configuration.builder(configuration.context)
            .name(configuration.name).callback(callback).build()
        val helper = FrameworkSQLiteOpenHelperFactory().create(config)
        return object : SupportSQLiteOpenHelper by helper {
            private val checked by lazy {
                resume(file)
                val damaged = try { file.length() > 0 && file.inputStream().use(::notDatabase) }
                    catch (_: IOException) { false }
                if (damaged) quarantine(file)
                helper
            }
            override val writableDatabase get() = checked.writableDatabase
            override val readableDatabase get() = checked.readableDatabase
        }
    }

    // The marker is written before the first file moves, and no database opens until it's gone. If the app stops
    // halfway, the next launch finishes the move, so the journal is never separated from its database.
    private fun quarantine(file: File) {
        val backup = damagedCopy(file)
        check(File(backup.path + MOVING).createNewFile())
        move(file, backup)
    }

    private fun resume(file: File) {
        for (marker in damagedCopies(file, Long.MAX_VALUE).filter { it.name.endsWith(MOVING) })
            move(file, File(marker.path.removeSuffix(MOVING)))
    }

    private fun move(file: File, backup: File) {
        // The database goes last. Once it has moved, anything under the original name is new.
        if (!backup.exists()) for (suffix in listOf("-wal", "-shm", "-journal", "")) {
            val source = File(file.path + suffix)
            if (source.exists()) check(source.renameTo(File(backup.path + suffix)))
        }
        check(File(backup.path + MOVING).delete())
        warn()
    }
}
