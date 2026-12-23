package app.coastal.android

import androidx.sqlite.db.SupportSQLiteDatabase
import androidx.sqlite.db.SupportSQLiteOpenHelper
import androidx.sqlite.db.framework.FrameworkSQLiteOpenHelperFactory
import java.io.File
import java.util.UUID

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
                if (file.length() > 0) {
                    val header = ByteArray(16)
                    val size = file.inputStream().use { it.read(header) }
                    if (size != 16 || !header.contentEquals("SQLite format 3\u0000".toByteArray())) quarantine(file)
                }
                helper
            }
            override val writableDatabase get() = checked.writableDatabase
            override val readableDatabase get() = checked.readableDatabase
        }
    }

    private fun quarantine(file: File) {
        val backup = file.path + ".damaged-" + UUID.randomUUID()
        for (suffix in listOf("-wal", "-shm", "-journal", "")) {
            val source = File(file.path + suffix)
            val copy = File(backup + suffix)
            if (source.exists()) {
                check(source.renameTo(copy))
                // The 30 days start now, not when the last ride was saved.
                copy.setLastModified(System.currentTimeMillis())
            }
        }
        warn()
    }
}
