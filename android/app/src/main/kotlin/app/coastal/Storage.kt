package app.coastal.android

import android.content.Context
import android.util.Log
import java.io.File
import java.util.UUID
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

@OptIn(ExperimentalCoroutinesApi::class)
class Storage(private val context: Context) {
    val error = MutableStateFlow<String?>(null)
    private val settings = context.preferencesDataStoreFile("coastal")
    internal val preferences = PreferenceDataStoreFactory.create(corruptionHandler = ReplaceFileCorruptionHandler {
        settings.copyTo(File(settings.path + ".damaged-" + UUID.randomUUID()))
        error.value = "Your settings were damaged. We kept a copy and opened an empty garage. Your rides are still here."
        emptyPreferences()
    }) { settings }
    private fun open() = Room.databaseBuilder(context, RideDatabase::class.java, "coastal.db")
        .openHelperFactory(SafeDatabase { error.value = "The rides database was damaged. We kept a copy and started a new one." })
        .build()
    private val database = MutableStateFlow(open())
    val journal get() = database.value.journal()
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

    val rides = database.flatMapLatest { it.journal().history() }.map { rows ->
        val readable = rows.mapNotNull { row ->
            try { row.ride() } catch (e: IllegalArgumentException) {
                Log.w("Coastal", "Unreadable ride (${e.javaClass.simpleName})")
                null
            }
        }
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

    suspend fun export(garage: Garage): String = withContext(Dispatchers.IO) {
        val aliases = mutableMapOf<String, String>()
        fun alias(id: String) = aliases.getOrPut(id) { if (id == DEMO) DEMO else "board-${aliases.size + 1}" }
        val safe = garage.copy(boards = garage.boards.map {
            it.copy(id = alias(it.id), identity = null, last = it.last?.copy(packId = null), photo = null)
        }, selected = garage.selected?.let(::alias))
        val history = rides.first().map { it.copy(board = alias(it.board), packId = null) }
        val points = history.flatMap { journal.route(it.id).first() }
        Json { prettyPrint = true; encodeDefaults = true; explicitNulls = false }
            .encodeToString(Export(safe, history, points))
    }

    private fun remove(file: File) {
        if (file.exists()) check(file.deleteRecursively()) { "Local copy could not be removed" }
    }

    private fun removeBackups(before: Long) {
        for (live in listOf(context.getDatabasePath("coastal.db"), settings)) {
            live.parentFile?.listFiles().orEmpty().filter { it.name.startsWith(live.name + ".damaged-") &&
                it.lastModified() <= before }.forEach(::remove)
        }
    }

    suspend fun cleanup() = withContext(Dispatchers.IO) {
        val cutoff = System.currentTimeMillis() - 30L * 86400000
        remove(File(context.cacheDir, "exports"))
        removeBackups(cutoff)
        preferences.edit { prefs ->
            for (key in prefs.asMap().keys) {
                if (key.name.startsWith("damaged-garage-") &&
                    (key.name.substringAfterLast('-').toLongOrNull() ?: Long.MAX_VALUE) <= cutoff)
                    prefs.remove(stringPreferencesKey(key.name))
            }
        }
    }

    suspend fun erase(everything: Boolean) = withContext(Dispatchers.IO) {
        val old = database.value
        old.clearAllTables()
        if (everything) {
            old.close()
            try {
                val db = context.getDatabasePath("coastal.db")
                check(context.deleteDatabase(db.name) || !db.exists())
            } finally { database.value = open() }
            preferences.edit { it.clear() }
            removeBackups(Long.MAX_VALUE)
            context.noBackupFilesDir.listFiles().orEmpty().filter { it.extension == "jpg" }.forEach(::remove)
            context.cacheDir.listFiles().orEmpty().forEach(::remove)
        } else remove(File(context.cacheDir, "exports"))
    }

}
