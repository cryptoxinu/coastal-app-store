package app.coastal.android

import android.app.Application
import androidx.room.Room
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import app.coastal.core.*
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class StorageTest {
    private fun storageTest(block: suspend () -> Unit) = runBlocking { withTimeout(20000) { block() } }

    @Test fun checkpointsKeepRoutesAndRecoverAsPartial() = storageTest {
        val db = Room.inMemoryDatabaseBuilder(RuntimeEnvironment.getApplication(), RideDatabase::class.java).build()
        try {
            val journal = db.journal()
            val ride = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, listOf(Segment(1, 0, 90)))
            val row = SavedRide(ride.id, 0, Json.encodeToString(ride), true)
            journal.checkpoint(row)
            journal.append(Point(ride.id, 1, 0.0, 0.0, 0))
            assertTrue(journal.history().first().single().ride().interrupted)
            journal.checkpoint(row.copy(recording = false))
            assertEquals(ride, journal.history().first().single().ride())
            assertEquals(1, journal.route(ride.id).first().size)
            journal.delete(ride.id)
            assertTrue(journal.route(ride.id).first().isEmpty())
        } finally { db.close() }
    }

    @Test fun partsAreSharedButCalibrationAndReserveAreLocal() {
        val kit = Kit("Street", Parts(92, 56), Wheel.Blue)
        val first = demoBoard.copy(kit = kit.id, calibration = mapOf(kit.parts.detail to 1.1))
        val second = Profile("other", "Deck", BoardModel.Dual, kit = kit.id, reserve = 25)
        val garage = Garage().save(kit).save(first).save(second)
        val restored = Json.decodeFromString<Garage>(Json.encodeToString(garage))
        assertEquals(1.0, restored.setup!!.calibration, 0.0)
        assertEquals(25, restored.board!!.reserve)
        assertEquals(1.1, restored.copy(selected = DEMO).setup!!.calibration, 0.0)
    }

    @Test fun gpxDoesNotJoinAReadingGapOrIncludeBoardIdentity() {
        val points = listOf(Point("private", 0, 0.0, 0.0, 0), Point("private", 60000, 0.01, 0.0, 1))
        val export = gpx(points)
        assertEquals(2, export.lines().count { it == "<trkseg>" })
        assertTrue(export.contains("1970-01-01T00:01:00Z"))
        assertFalse(export.contains("private"))
    }

    @Test fun damagedGarageIsPreservedAndStartsEmpty() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val storage = Storage(context)
        storage.preferences.edit { it[stringPreferencesKey("garage")] = "broken" }
        assertEquals(Garage(), storage.garage.first())
        assertTrue(storage.preferences.data.first().asMap().values.contains("broken"))
        assertNotNull(storage.error.value)
    }

    @Test fun damagedSettingsFileOpensAnEmptyGarageAndKeepsACopy() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val file = java.io.File(context.filesDir, "datastore/coastal.preferences_pb")
        file.parentFile!!.mkdirs()
        val bytes = ByteArray(64) { -1 }
        file.writeBytes(bytes)
        val storage = Storage(context)
        assertEquals(Garage(), storage.garage.first())
        fun copies() = file.parentFile!!.listFiles().orEmpty().filter { it.name.contains(".damaged-") }
        assertArrayEquals(bytes, copies().single().readBytes())
        assertNotNull(storage.error.value)
        storage.erase(true)
        assertTrue(copies().isEmpty())
    }

    @Test fun aDamagedRouteTableLeavesTheRidesReadable() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val storage = Storage(context)
        val ride = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, listOf(Segment(1, 0, 90)))
        storage.checkpoint(ride, false)
        android.database.sqlite.SQLiteDatabase.openDatabase(context.getDatabasePath("coastal.db").path, null,
            android.database.sqlite.SQLiteDatabase.OPEN_READWRITE).use { it.execSQL("DROP TABLE points") }
        assertTrue(storage.route(ride.id).first().isEmpty())
        assertTrue(storage.error.value.orEmpty().contains("route"))
        assertEquals(listOf(ride), storage.rides.first())
    }

    @Test fun deletingEveryRideAlsoRemovesCopiesOfADamagedDatabase() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val storage = Storage(context)
        storage.checkpoint(Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, emptyList()), false)
        val copy = damagedCopy(context.getDatabasePath("coastal.db")).apply { writeText("old rides") }
        assertTrue(storage.erase(false))
        assertFalse(copy.exists())
    }

    @Test fun deletingARideRemovesItsSharedRoute() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val storage = Storage(context)
        val ride = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, emptyList())
        storage.checkpoint(ride, false)
        val shared = java.io.File(context.cacheDir, "exports/route.gpx").apply { parentFile!!.mkdirs(); writeText("route") }
        storage.delete(ride.id)
        assertTrue(storage.rides.first().isEmpty())
        assertFalse(shared.exists())
    }

    @Test fun damagedRowDoesNotHideTheOtherRides() = storageTest {
        val storage = Storage(RuntimeEnvironment.getApplication())
        val ride = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, listOf(Segment(1, 0, 90)))
        storage.checkpoint(ride, false)
        storage.journal.checkpoint(SavedRide("invalid", 1, "{", false))
        assertEquals(listOf(ride), storage.rides.first())
        assertTrue(storage.error.value.orEmpty().contains("1"))
    }

    @Test fun anUnreadableRideIsCountedAndItsRouteStillExported() = storageTest {
        val storage = Storage(RuntimeEnvironment.getApplication())
        val ride = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, listOf(Segment(1, 0, 90)))
        storage.checkpoint(ride, false)
        storage.journal.checkpoint(SavedRide("invalid", 1, "{", false))
        storage.journal.append(Point("invalid", 1, 12.5, 0.0, 0))
        val file = storage.export(Garage())
        assertEquals(1, file.leftOut)
        assertTrue(file.json.contains(ride.id))
        assertTrue(file.json.contains("12.5"))
        storage.delete("invalid")
        assertEquals(0, storage.export(Garage()).leftOut)
    }

    @Test fun aShortReadOrAShortFileIsNotDamage() {
        val healthy = "SQLite format 3\u0000".toByteArray() + ByteArray(84)
        fun trickle(bytes: ByteArray) = object : java.io.ByteArrayInputStream(bytes) {
            override fun read(b: ByteArray, off: Int, len: Int) = super.read(b, off, minOf(len, 1))
        }
        assertFalse(notDatabase(trickle(healthy)))
        assertFalse(notDatabase(trickle(healthy.copyOf(9))))
        assertTrue(notDatabase(trickle(ByteArray(100) { 17 })))
    }

    @Test fun anInterruptedMoveIsFinishedAtTheNextLaunch() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val db = context.getDatabasePath("coastal.db")
        db.parentFile!!.mkdirs()
        val copy = damagedCopy(db)
        // The app stopped after the journal moved and before the database did.
        db.writeBytes(ByteArray(4096) { 17 })
        java.io.File(copy.path + "-wal").writeText("journal")
        java.io.File(copy.path + ".moving").createNewFile()
        val storage = Storage(context)
        assertTrue(storage.rides.first().isEmpty())
        assertEquals(4096L, copy.length())
        assertEquals("journal", java.io.File(copy.path + "-wal").readText())
        assertFalse(java.io.File(copy.path + ".moving").exists())
        assertEquals(1, damagedCopies(db, Long.MAX_VALUE).count { "-wal" !in it.name })
        assertNotNull(storage.error.value)
    }

    @Test fun aCopyIsKeptByItsOwnDateNotTheFiles() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val db = context.getDatabasePath("coastal.db")
        db.parentFile!!.mkdirs()
        val copy = damagedCopy(db).apply { writeText("rides"); setLastModified(1) }
        val expired = java.io.File(db.path + ".damaged-1700000000000-copy").apply { writeText("old") }
        Storage(context).cleanup()
        assertTrue(copy.exists())
        assertFalse(expired.exists())
    }

    @Test fun damagedDatabaseIsKept() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val db = context.getDatabasePath("coastal.db")
        db.parentFile!!.mkdirs()
        val bytes = ByteArray(4096) { 17 }
        db.writeBytes(bytes)
        // Last ridden before the winter. The copy still lasts 30 days from today.
        db.setLastModified(1)
        val storage = Storage(context)
        assertTrue(storage.rides.first().isEmpty())
        storage.cleanup()
        assertTrue(db.parentFile!!.listFiles().orEmpty().any { it.name.startsWith("coastal.db.damaged") &&
            it.readBytes().contentEquals(bytes) })
    }

    @Test fun photoRotationAndReplacement() = storageTest {
        val source = android.graphics.Bitmap.createBitmap(8, 4, android.graphics.Bitmap.Config.ARGB_8888)
        val rotated = source.oriented(90, false)
        assertEquals(4, rotated.width)
        assertEquals(8, rotated.height)
        val context = RuntimeEnvironment.getApplication()
        val storage = Storage(context)
        val old = java.io.File(context.noBackupFilesDir, "prior.jpg").apply { writeBytes(byteArrayOf(1)) }
        storage.save(Garage().save(demoBoard.copy(photo = old.name)))
        storage.save(Garage().save(demoBoard.copy(photo = "next.jpg")))
        assertFalse(old.exists())
    }

    @Test fun newWheelsOnASetupEndItsDistanceAdjustment() {
        val kit = Kit("Street", Parts(90, 56), Wheel.Blue)
        val garage = Garage().save(kit).save(demoBoard.copy(kit = kit.id, calibration = mapOf(kit.id to 0.95, "other" to 1.1)))
        assertEquals(0.95, garage.save(kit.copy(name = "Commute")).setup!!.calibration, 0.0)
        val changed = garage.save(kit.copy(parts = Parts(105, 68)))
        assertEquals(1.0, changed.setup!!.calibration, 0.0)
        assertEquals(mapOf("other" to 1.1), changed.board!!.calibration)
        // Your board is saved after the setup, from a draft made before it.
        val wheels = kit.copy(parts = Parts(105, 68))
        assertEquals(1.0, changed.save(garage.fit(wheels, garage.board!!)).setup!!.calibration, 0.0)
        assertEquals(0.95, garage.save(garage.fit(kit.copy(name = "Commute"), garage.board!!)).setup!!.calibration, 0.0)
    }

    @Test fun deletingASharedSetupPreservesRideParts() {
        val kit = Kit("Street", Parts(92, 56), Wheel.Blue)
        val garage = Garage().save(kit).save(demoBoard.copy(kit = kit.id))
            .save(Profile("other", "Second", BoardModel.Plus, kit = kit.id))
        val ride = Ride("other", garage.setup!!, 0, 0, 80, null, emptyList())
        val duplicate = garage.duplicate(kit)
        val updated = garage.save(duplicate).remove(kit)
        assertTrue(updated.boards.all { it.kit == null })
        assertEquals(duplicate, updated.kits.single())
        assertNotEquals(kit.id, duplicate.id)
        assertEquals(kit.parts, ride.setup.parts)
        assertEquals(DEMO, updated.forget("other").selected)
    }

    @Test fun forgettingOfflineBoardKeepsItsRidesAfterRelaunch() = storageTest {
        val storage = Storage(RuntimeEnvironment.getApplication())
        val profile = demoBoard.copy(id = "retired")
        val garage = Garage().save(profile)
        storage.save(garage)
        val ride = Ride(profile.id, garage.setup!!, 0, 0, 90, null, emptyList())
        storage.checkpoint(ride, false)
        storage.save(garage.forget(profile.id))
        assertNull(storage.garage.first().board)
        assertEquals(ride, storage.rides.first().single())
    }


    @Test fun opensVersionOneWithARideAndRoute() = storageTest {
        val context = RuntimeEnvironment.getApplication()
        val schema = java.io.File("schemas/app.coastal.android.RideDatabase/1.json")
        val database = org.json.JSONObject(schema.readText()).getJSONObject("database")
        assertEquals(1, database.getInt("version"))
        val ride = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, emptyList())
        val name = "schema-test.db"
        try {
            context.openOrCreateDatabase(name, 0, null).use { db ->
                val tables = database.getJSONArray("entities")
                for (i in 0 until tables.length()) {
                    val table = tables.getJSONObject(i)
                    db.execSQL(table.getString("createSql").replace("\${TABLE_NAME}", table.getString("tableName")))
                }
                db.version = 1
                db.execSQL("INSERT INTO rides (id, start, data, recording) VALUES (?, 0, ?, 0)",
                    arrayOf(ride.id, Json.encodeToString(ride)))
                db.execSQL("INSERT INTO points (rideId, time, latitude, longitude, segment) VALUES (?, 1, 0, 0, 0)",
                    arrayOf(ride.id))
            }
            val current = Room.databaseBuilder(context, RideDatabase::class.java, name).build()
            try {
                assertEquals(ride, current.journal().history().first().single().ride())
                assertEquals(1, current.journal().route(ride.id).first().size)
            } finally { current.close() }
        } finally { context.deleteDatabase(name) }
    }


    @Test fun theRideListKeepsUpdatingAfterEverythingIsDeleted() = storageTest {
        val storage = Storage(RuntimeEnvironment.getApplication())
        val short = Ride(DEMO, Setup(BoardModel.Plus), 0, 0, 90, null, emptyList())
        // Long rows keep a read running while the database closes.
        val long = short.copy(setupName = "x".repeat(200000))
        coroutineScope {
            val shown = MutableStateFlow(emptyList<Ride>())
            val list = launch { storage.rides.collect { shown.value = it } }
            suspend fun shows(ride: Ride, round: Int) = assertNotNull("Round $round. ${storage.error.value}",
                withTimeoutOrNull(4000) { shown.first { it == listOf(ride) } })
            repeat(100) { round ->
                val ride = short.copy(id = "before-$round")
                storage.checkpoint(ride, false)
                shows(ride, round)
                if (round % 2 == 1) repeat(6) { storage.checkpoint(long.copy(id = "$round-$it"), false) }
                storage.erase(true)
            }
            storage.checkpoint(short, false)
            shows(short, 100)
            list.cancel()
        }
    }

    @Test fun durationReadsAsTimeSpent() {
        assertEquals("13 min", elapsed(780.0))
        assertEquals("1 hr 4 min", elapsed(3840.0))
    }

    @Test fun legacyCalibrationGoesOnlyToTheFittedSetup() {
        val item = Kit("Sunrise", Parts(92, 56), Wheel.Orange)
        val twin = item.copy(id = "evening")
        val board = demoBoard.copy(kit = item.id, calibration = mapOf(item.parts.detail to 1.2))
        val migrated = Garage(boards = listOf(board), kits = listOf(twin, item), selected = board.id).migrateCalibrations()
        assertEquals(mapOf(item.id to 1.2), migrated.board!!.calibration)
        assertEquals(migrated, migrated.migrateCalibrations())
    }

    @Test fun identicalPartsDoNotMergeSetupsOrTrips() {
        val first = Kit("Morning", Parts(92, 56), Wheel.Blue)
        val other = first.copy(id = "another", name = "Evening")
        val garage = Garage().save(first).save(other).save(demoBoard.copy(kit = first.id))
        val setup = requireNotNull(garage.setup)
        val changed = requireNotNull(garage.save(demoBoard.copy(kit = other.id)).setup)
        assertNotEquals(setup.key, changed.key)
        assertNull(Mileage(setup.model, 0).restart(setup).advance(1000).trip(changed))
        val profile = demoBoard.copy(kit = other.id, calibration = mapOf(setup.key to 1.1))
        assertEquals(1.0, garage.save(profile).setup!!.calibration, 0.0)
    }

    @Test fun modelChoiceChangesScaleWithoutChangingController() {
        val board = Profile("deck", "Mini", BoardModel.Stealth, modelOverride = BoardModel.MiniX)
        val setup = Garage().save(board).setup!!
        assertEquals(BoardModel.MiniX, setup.model)
        assertEquals(80, setup.fitted.mm)
        assertEquals(0.36128, setup.miles(10000), 1e-6)
        val data = Snapshot().ingest(Field.Model, byteArrayOf(4), 0)
            .ingest(Field.Battery, byteArrayOf(80), 0).ingest(Field.Charging, byteArrayOf(0), 0)
            .ingest(Field.Odometer, byteArrayOf(0,0,0,0), 0).ingest(Field.Speed, byteArrayOf(64,-14), 0)
        val ride = requireNotNull(Ride.start("deck", setup, data, 0))
        assertEquals(10.0, ride.observe(data, 1000)!!.peak, 1e-6)
        assertNull(ride.observe(data.ingest(Field.Model, byteArrayOf(6), 1000), 1000))
    }

}
