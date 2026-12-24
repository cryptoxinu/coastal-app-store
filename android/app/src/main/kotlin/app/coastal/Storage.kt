package app.coastal.android

import android.content.Context
import android.database.sqlite.SQLiteException
import android.util.Log
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.room.*
import app.coastal.core.Ride
import kotlinx.coroutines.flow.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.coroutines.ExperimentalCoroutinesApi

private val key = stringPreferencesKey("garage")
private val codec = Json { ignoreUnknownKeys = true }

@Entity(tableName = "rides")
data class SavedRide(@PrimaryKey val id: String, val start: Long, val data: String, val recording: Boolean) {
    fun ride(): Ride = codec.decodeFromString<Ride>(data).let {
        // A process that never closed the journal left a partial ride, never a clean training sample.
        if (recording) it.copy(interrupted = true) else it
    }
}

@Serializable
@Entity(tableName = "points", primaryKeys = ["rideId", "time"], foreignKeys = [
    ForeignKey(entity = SavedRide::class, parentColumns = ["id"], childColumns = ["rideId"],
        onDelete = ForeignKey.CASCADE)
])
data class Point(val rideId: String, val time: Long, val latitude: Double, val longitude: Double, val segment: Int)

@Dao
interface Journal {
    @Query("SELECT * FROM rides ORDER BY start DESC")
    fun history(): Flow<List<SavedRide>>

    @Upsert suspend fun checkpoint(row: SavedRide)
    @Insert(onConflict = OnConflictStrategy.IGNORE) suspend fun append(point: Point)
    @Query("SELECT * FROM points WHERE rideId = :id ORDER BY time")
    fun route(id: String): Flow<List<Point>>
    @Query("DELETE FROM rides WHERE id = :id")
    suspend fun delete(id: String)
}

@Database(entities = [SavedRide::class, Point::class], version = 1, exportSchema = true)
abstract class RideDatabase : RoomDatabase() {
    abstract fun journal(): Journal
}

@Serializable
private data class Export(val garage: Garage, val rides: List<Ride>, val routes: List<Point>)

/// `leftOut` counts rides and routes that couldn't be read. One of them never stops the export.
class ExportFile(val json: String, val leftOut: Int)

@OptIn(ExperimentalCoroutinesApi::class)
class Storage(private val context: Context) {
    val error = MutableStateFlow<String?>(null)
    private val settings = context.preferencesDataStoreFile("coastal")
    internal val preferences = PreferenceDataStoreFactory.create(corruptionHandler = ReplaceFileCorruptionHandler {
        settings.copyTo(damagedCopy(settings))
        error.value = "Your settings were damaged. We kept a copy and opened an empty garage. Your rides are still here."
        emptyPreferences()
    }) { settings }
    private fun open() = Room.databaseBuilder(context, RideDatabase::class.java, "coastal.db")
        .openHelperFactory(SafeDatabase { error.value = "The rides database was damaged. We kept a copy and started a new one." })
        .build()
    private val database = MutableStateFlow(open())
    /// The database being closed for "Delete all Coastal data".
    @Volatile private var closing: RideDatabase? = null
    val journal get() = database.value.journal()
    /// A damaged route leaves its ride, and every other route, readable.
    fun route(id: String) = journal.route(id).catch {
        report("Couldn’t read this ride’s route.", it)
        emit(emptyList())
    }
    val garage = preferences.data.map { prefs ->
        val raw = prefs[key] ?: return@map Garage()
        try {
            codec.decodeFromString<Garage>(raw).migrateCalibrations()
        } catch (e: IllegalArgumentException) {
            preferences.edit {
                if (it[key] == raw) {
                    it[stringPreferencesKey("damaged-garage-${System.currentTimeMillis()}")] = raw
                    it.remove(key)
                }
            }
            report("Couldn’t read your garage. We kept a copy and opened an empty garage.", e)
            Garage()
        }
    }.catch { report("Couldn’t open your garage.", it) }

    private fun readable(rows: List<SavedRide>) = rows.mapNotNull { row ->
        try { row.ride() } catch (e: IllegalArgumentException) {
            Log.w("Coastal", "Unreadable ride (${e.javaClass.simpleName})")
            null
        }
    }

    // Closing a database can break off a read of it. The list then waits for the new one instead of ending.
    val rides = database.flatMapLatest { db ->
        db.journal().history().catch { if (db !== closing && db === database.value) throw it }
    }.map { rows ->
        val readable = readable(rows)
        val missing = rows.size - readable.size
        if (missing > 0) error.value = "Couldn’t read $missing saved " + if (missing == 1) "ride." else "rides."
        readable
    }.flowOn(Dispatchers.IO).catch { report("Couldn’t open your rides.", it) }

    fun report(message: String, cause: Throwable) {
        Log.e("Coastal", "$message (${cause.javaClass.simpleName})")
        error.value = message
    }

    suspend fun save(value: Garage) {
        var replaced = emptyList<String>()
        preferences.edit { prefs ->
            val prior = prefs[key]?.let { codec.decodeFromString<Garage>(it) }
            replaced = prior?.boards.orEmpty().mapNotNull { it.photo } - value.boards.mapNotNull { it.photo }.toSet()
            prefs[key] = codec.encodeToString(value)
        }
        for (name in replaced) removePhoto(name)
    }

    internal suspend fun removePhoto(name: String) = withContext(Dispatchers.IO) {
        if (name != File(name).name || !name.endsWith(".jpg")) return@withContext
        val photo = File(context.noBackupFilesDir, name)
        if (photo.exists() && !photo.delete()) error.value = "Couldn’t remove the old board photo."
    }

    suspend fun checkpoint(ride: Ride, recording: Boolean) {
        journal.checkpoint(SavedRide(ride.id, ride.start, codec.encodeToString(ride), recording))
    }

    /// A route shared from this ride goes with it.
    suspend fun delete(id: String) = withContext(Dispatchers.IO) {
        journal.delete(id)
        remove(File(context.cacheDir, "exports"))
    }

    suspend fun export(garage: Garage): ExportFile = withContext(Dispatchers.IO) {
        val aliases = mutableMapOf<String, String>()
        fun alias(id: String) = aliases.getOrPut(id) { if (id == DEMO) DEMO else "board-${aliases.size + 1}" }
        val safe = garage.copy(boards = garage.boards.map {
            it.copy(id = alias(it.id), identity = null, last = it.last?.copy(packId = null), photo = null)
        }, selected = garage.selected?.let(::alias))
        val rows = journal.history().first()
        val history = readable(rows).map { it.copy(board = alias(it.board), packId = null) }
        var leftOut = rows.size - history.size
        // A ride that can't be read may still have a route that can.
        val points = rows.flatMap { row ->
            try { journal.route(row.id).first() } catch (e: SQLiteException) {
                Log.w("Coastal", "Unreadable route (${e.javaClass.simpleName})")
                leftOut++
                emptyList()
            }
        }
        ExportFile(Json { prettyPrint = true; encodeDefaults = true; explicitNulls = false }
            .encodeToString(Export(safe, history, points)), leftOut)
    }

    private fun removed(file: File) = !file.exists() || file.deleteRecursively()
    private fun remove(file: File) = check(removed(file)) { "Local copy could not be removed" }
    private fun backups(before: Long) =
        listOf(context.getDatabasePath("coastal.db"), settings).flatMap { damagedCopies(it, before) }

    suspend fun cleanup() = withContext(Dispatchers.IO) {
        val cutoff = System.currentTimeMillis() - 30L * 86400000
        remove(File(context.cacheDir, "exports"))
        backups(cutoff).forEach(::remove)
        preferences.edit { prefs ->
            for (key in prefs.asMap().keys) {
                if (key.name.startsWith("damaged-garage-") &&
                    (key.name.substringAfterLast('-').toLongOrNull() ?: Long.MAX_VALUE) <= cutoff)
                    prefs.remove(stringPreferencesKey(key.name))
            }
        }
    }

    /// `cleared` runs as soon as the saved data is gone, before any file is removed. False means some files are left.
    suspend fun erase(everything: Boolean, cleared: () -> Unit = {}): Boolean {
        withContext(Dispatchers.IO) {
            val old = database.value
            old.clearAllTables()
            if (everything) {
                closing = old
                old.close()
                try {
                    val db = context.getDatabasePath("coastal.db")
                    check(context.deleteDatabase(db.name) || !db.exists())
                } finally { database.value = open() }
                preferences.edit { it.clear() }
            }
        }
        cleared()
        return withContext(Dispatchers.IO) {
            val files = if (everything) backups(Long.MAX_VALUE) + context.cacheDir.listFiles().orEmpty() +
                context.noBackupFilesDir.listFiles().orEmpty().filter { it.extension == "jpg" }
                // Copies of a damaged rides database hold rides and routes too.
                else listOf(File(context.cacheDir, "exports")) +
                    damagedCopies(context.getDatabasePath("coastal.db"), Long.MAX_VALUE)
            // One stubborn file doesn't keep the others.
            files.count { !removed(it) } == 0
        }
    }

}
