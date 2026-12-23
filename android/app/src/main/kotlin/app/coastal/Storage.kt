package app.coastal.android

import android.content.Context
import android.util.Log
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.room.*
import app.coastal.core.Ride
import kotlinx.coroutines.flow.*
import kotlinx.serialization.json.Json

private val key = stringPreferencesKey("garage")
private val codec = Json { ignoreUnknownKeys = true }

@Entity(tableName = "rides")
data class SavedRide(@PrimaryKey val id: String, val start: Long, val data: String, val recording: Boolean) {
    fun ride(): Ride = codec.decodeFromString<Ride>(data).let {
        // A process that never closed the journal left a partial ride, never a clean training sample.
        if (recording) it.copy(interrupted = true) else it
    }
}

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

@Database(entities = [SavedRide::class, Point::class], version = 1, exportSchema = false)
abstract class RideDatabase : RoomDatabase() {
    abstract fun journal(): Journal
}

class Storage(private val context: Context) {
    internal val preferences = PreferenceDataStoreFactory.create { context.preferencesDataStoreFile("coastal") }
    val error = MutableStateFlow<String?>(null)
    private val db = Room.databaseBuilder(context, RideDatabase::class.java, "coastal.db")
        .openHelperFactory(SafeDatabase { error.value = "The rides database was damaged. We kept a copy and started a new one." })
        .build()
    val journal = db.journal()
    val garage = preferences.data.map { prefs ->
        val raw = prefs[key] ?: return@map Garage()
        try {
            codec.decodeFromString<Garage>(raw)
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

    val rides = journal.history().map { rows ->
        val readable = rows.mapNotNull { row ->
            try { row.ride() } catch (e: IllegalArgumentException) {
                Log.w("Coastal", "Unreadable ride (${e.javaClass.simpleName})")
                null
            }
        }
        val missing = rows.size - readable.size
        if (missing > 0) error.value = "Couldn’t read $missing saved " + if (missing == 1) "ride." else "rides."
        readable
    }.catch { report("Couldn’t open your rides.", it) }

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
}
