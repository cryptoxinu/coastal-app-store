package app.coastal.android

import android.content.Intent
import android.os.Looper
import android.os.SystemClock
import app.coastal.board.*
import app.coastal.core.*
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowPowerManager
import org.robolectric.shadows.ShadowSystemClock
import java.time.Duration

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Coastal::class)
class RecordingTest {
    private val app get() = RuntimeEnvironment.getApplication() as Coastal
    private val identity = Identity(BoardModel.MiniX, 3, listOf(1), listOf(1,2,3), listOf(4))
    private val profile = Profile("board", "My board", BoardModel.MiniX, identity)

    /// Saves finish on another thread and answer on this one. The test clock doesn't move meanwhile.
    private fun settle(what: String, done: () -> Boolean) {
        repeat(2000) {
            shadowOf(Looper.getMainLooper()).idle()
            if (done()) return
            Thread.sleep(5)
        }
        fail("Timed out: $what. ${app.storage.error.value}")
    }

    private fun begin(): Boolean {
        var started: Boolean? = null
        app.begin { started = it }
        settle("start") { started != null }
        return started == true
    }

    private fun finish(interrupted: Boolean = false) {
        var saved = false
        app.finish(interrupted) { saved = true }
        settle("finish") { saved }
        assertNull(app.active.value)
        assertNull(app.step.value)
    }

    private fun rides() = runBlocking { app.storage.rides.first() }

    private fun board(age: Long = 0): BoardState {
        val now = SystemClock.elapsedRealtime()
        val data = Snapshot().ingest(Field.Model, byteArrayOf(6), now)
            .ingest(Field.Firmware, byteArrayOf(1), now).ingest(Field.MotorId, byteArrayOf(4), now)
            .ingest(Field.MotorFirmware, byteArrayOf(1,2,3), now)
            .ingest(Field.Count, byteArrayOf(3), now).ingest(Field.Mode, byteArrayOf(2), now)
            .ingest(Field.Battery, byteArrayOf(90), now).ingest(Field.Charging, byteArrayOf(0), now)
            .ingest(Field.Speed, byteArrayOf(0,0), now).ingest(Field.Odometer, byteArrayOf(2,0,0,0), now - age)
            .ingest(Field.PackId, byteArrayOf(2,0,0,0), now)
        return BoardState(Phase.Live, data, address = profile.id, ready = true, rideStart = now)
    }

    private fun open(age: Long = 0) {
        // The first load would otherwise replace the garage set here.
        settle("load") { !app.loading.value }
        app.visible(true)
        app.garage.value = Garage(agreement = app.policies.record(1, true, true)).save(profile)
        app.received(board(age))
    }

    @Test fun serviceHoldsCpuOnlyDuringRecording() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        val service = controller.get()
        try {
            // Service creation drains pending startup work, including the initial garage load.
            open()
            service.onStartCommand(Intent(), 0, 1)
            settle("recording") { app.active.value != null }
            val lock = ShadowPowerManager.getLatestWakeLock()
            assertTrue(lock?.isHeld == true)
            service.onStartCommand(Intent(RideService.STOP), 0, 2)
            settle("saved") { app.active.value == null }
            assertFalse(lock.isHeld)
        } finally { controller.destroy() }
    }

    @Test fun lapsedLocationAccessIsReportedWhenRoutesAreOn() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        try {
            open()
            app.garage.value = app.garage.value!!.copy(routes = true)
            controller.get().onStartCommand(Intent(), 0, 1)
            settle("recording") { app.active.value != null }
            assertTrue(app.storage.error.value.orEmpty().contains("without a route"))
        } finally { controller.destroy() }
    }

    @Test fun destroyingServiceEndsRecordingAndReleasesLock() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        val lock = try {
            open()
            controller.get().onStartCommand(Intent(), 0, 1)
            settle("recording") { app.active.value != null }
            requireNotNull(ShadowPowerManager.getLatestWakeLock()).also { assertTrue(it.isHeld) }
        } finally { controller.destroy() }
        assertFalse(lock.isHeld)
        settle("saved") { app.active.value == null }
        assertTrue(rides().single().interrupted)
    }

    @Test fun staleOdometerCannotStartARide() {
        open(20000)
        assertFalse(begin())
    }

    @Test fun briefGapIsUncleanButNotPartial() {
        open()
        assertTrue(begin())
        app.received(BoardState(Phase.Waiting, address = profile.id))
        assertNotNull(app.sample())
        assertTrue(app.paused.value)
        assertFalse(app.active.value!!.interrupted)
        assertFalse(app.active.value!!.clean)
        app.received(board())
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        app.received(BoardState(Phase.Waiting, address = profile.id))
        app.sample()
        val vector = org.json.JSONObject(requireNotNull(javaClass.getResource("/gap.json")).readText())
        ShadowSystemClock.advanceBy(Duration.ofSeconds(vector.getLong("seconds")))
        app.received(board())
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        assertEquals(vector.getBoolean("partial"), app.active.value!!.interrupted)
        assertEquals(vector.getBoolean("clean"), app.active.value!!.clean)
        finish()
        assertNull(app.active.value)
    }

    @Test fun unknownPackIsNotAReplacement() {
        open()
        assertTrue(begin())
        val state = board()
        app.received(state.copy(snapshot = state.snapshot.ingest(Field.PackId, byteArrayOf(), 0)))
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        app.received(state.copy(snapshot = state.snapshot.ingest(Field.PackId, byteArrayOf(3,0,0,0), 0)))
        assertNull(app.sample())
    }

    @Test fun selectingDemoIgnoresPreviousBoardCallback() {
        open()
        app.choose(demoBoard)
        app.received(board())
        assertEquals(DEMO, app.garage.value!!.selected)
        assertEquals(Phase.Demo, app.live.value.phase)
    }

    @Test @Config(sdk = [30])
    fun legacySearchNeedsLocationEnabled() {
        val manager = app.getSystemService(android.location.LocationManager::class.java)
        org.robolectric.Shadows.shadowOf(manager).setLocationEnabled(false)
        app.visible(true)
        app.garage.value = Garage(agreement = app.policies.record(1, true, true))
        app.scan()
        assertTrue(app.search.value.locationOff)
        assertFalse(app.search.value.scanning)
    }

    @Test fun missingChargeStateStillCountsDistanceWithoutTrainingRange() {
        open()
        assertTrue(begin())
        val state = board()
        val now = SystemClock.elapsedRealtime()
        app.received(state.copy(snapshot = state.snapshot.ingest(Field.Charging, byteArrayOf(), now)
            .ingest(Field.Odometer, byteArrayOf(12,0,0,0), now)))
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        assertFalse(app.active.value!!.clean)
        assertEquals(12L, app.active.value!!.ticks)
        finish()
    }

    @Test fun rideKeepsSetupAfterEditingAndDeletion() {
        open()
        val kit = Kit("Sunrise", Parts(105, 68), Wheel.Orange)
        app.garage.value = Garage(agreement = app.policies.record(1, true, true)).save(kit).save(profile.copy(kit = kit.id))
        assertTrue(begin())
        app.garage.value = app.garage.value!!.save(kit.copy(name = "Lime", wheel = Wheel.Lime)).remove(kit)
        val ride = requireNotNull(app.active.value)
        assertEquals("Sunrise", ride.setupName)
        assertEquals("Orange", ride.wheelColor)
        assertEquals(kit.parts, ride.setup.parts)
        finish()
    }

    @Test fun chargerSampleBeforeStartIsInsufficient() {
        open()
        app.received(board().copy(rideStart = null))
        assertFalse(begin())
        assertNull(app.active.value)
    }


    @Test fun missingMotorDetailsAndLostModesCanStillRecord() {
        for (count in 1..2) {
            open()
            val state = board()
            val now = SystemClock.elapsedRealtime()
            app.received(state.copy(ready = false, snapshot = state.snapshot
                .ingest(Field.MotorId, byteArrayOf(), now)
                .ingest(Field.Count, byteArrayOf(count.toByte()), now)))
            assertTrue(begin())
            assertNotNull(app.sample())
            assertFalse(app.paused.value)
            if (count == 1) assertFalse(app.active.value!!.clean)
            finish()
        }
    }


    @Test fun aGapLongerThanTenMinutesEndsRecording() {
        open()
        assertTrue(begin())
        app.received(BoardState(Phase.Waiting, address = profile.id))
        assertNotNull(app.sample())
        ShadowSystemClock.advanceBy(Duration.ofSeconds(601))
        app.received(board())
        assertNull(app.sample())
        finish(true)
        assertNull(app.active.value)
    }


    @Test fun processRestartAndServiceCannotBypassConsent() {
        app.garage.value = Garage(declined = true).save(profile)
        app.visible(true)
        app.scan()
        app.connect(profile.id)
        app.pair()
        app.received(board())
        app.startRide()
        assertFalse(begin())
        assertNull(app.active.value)
        assertFalse(app.search.value.scanning)
        assertTrue(app.review.value)
        open()
        assertTrue(begin())
        app.garage.value = Garage(declined = true).save(profile)
        app.erase(true)
        assertNotNull(app.active.value)
        finish()
        assertNull(app.active.value)
    }


    @Test fun wallClockCorrectionDoesNotPauseRide() {
        open()
        assertTrue(begin())
        val current = requireNotNull(app.active.value)
        // The recorded start is now ahead of the wall clock, while elapsed time still advances.
        app.active.value = current.copy(start = current.start + 60000, end = current.end + 60000)
        ShadowSystemClock.advanceBy(Duration.ofSeconds(2))
        app.received(board())
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        assertEquals(2.0, app.active.value!!.seconds, 0.01)
        finish()
    }


    @Test fun recallAcknowledgementIsLocalToOneBoardAndResetsOnPackChange() {
        open()
        val dual = profile.copy(model = BoardModel.DualPlus, identity = null)
        val other = dual.copy(id = "other")
        app.garage.value = requireNotNull(app.garage.value).save(other).save(dual)
        fun current() = requireNotNull(app.garage.value?.board)
        fun report(id: Int?) {
            val now = SystemClock.elapsedRealtime()
            val state = board()
            val data = state.snapshot.ingest(Field.Model, byteArrayOf(2), now)
                .ingest(Field.PackId, id?.let { byteArrayOf(it.toByte(), 0, 0, 0) } ?: byteArrayOf(), now)
            app.received(state.copy(snapshot = data))
        }
        report(2)
        app.acknowledgeRecall(current())
        assertTrue(current().recallAcknowledged)
        assertFalse(requireNotNull(app.garage.value).boards.single { it.id == other.id }.recallAcknowledged)
        val original = current()
        report(null)
        report(2)
        assertTrue(current().recallAcknowledged)
        report(3)
        assertFalse(current().recallAcknowledged)
        app.acknowledgeRecall(original)
        assertFalse(current().recallAcknowledged)
        app.acknowledgeRecall(current())
        assertTrue(current().recallAcknowledged)
    }

    private fun ticks(state: BoardState, value: Int) = state.copy(snapshot = state.snapshot
        .ingest(Field.Odometer, byteArrayOf(value.toByte(), 0, 0, 0), SystemClock.elapsedRealtime()))

    @Test fun aRideShowsOnlyOnceItsFirstSaveIsOnThePhone() {
        open()
        val disk = CompletableDeferred<Unit>()
        app.store = { _, _ -> disk.await() }
        var started: Boolean? = null
        app.begin { started = it }
        shadowOf(Looper.getMainLooper()).idle()
        assertNull(app.active.value)
        assertEquals(RideStep.Starting, app.step.value)
        disk.complete(Unit)
        settle("start") { started == true }
        assertNotNull(app.active.value)
        assertNull(app.step.value)
        finish()
    }

    @Test fun aFailedFirstSaveStartsNoRide() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        try {
            open()
            app.store = { _, _ -> throw android.database.sqlite.SQLiteFullException("full") }
            controller.get().onStartCommand(Intent(), 0, 1)
            settle("answer") { app.step.value == null }
            assertNull(app.active.value)
            assertTrue(app.storage.error.value.orEmpty().contains("No ride started"))
            assertTrue(shadowOf(controller.get()).isStoppedBySelf)
        } finally { controller.destroy() }
    }

    @Test fun aFailedLastSaveKeepsTheRideAndItsServiceUntilARetryWorks() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        try {
            open()
            val service = controller.get()
            service.onStartCommand(Intent(), 0, 1)
            settle("recording") { app.active.value != null }
            val id = app.active.value!!.id
            val save = app.store
            app.store = { _, _ -> throw android.database.sqlite.SQLiteFullException("full") }
            service.onStartCommand(Intent(RideService.STOP), 0, 2)
            settle("failure") { app.step.value == RideStep.Unsaved }
            assertEquals(id, app.active.value?.id)
            assertTrue(app.storage.error.value.orEmpty().startsWith("Ride not saved."))
            assertFalse(shadowOf(service).isStoppedBySelf)
            assertFalse(shadowOf(service).isForegroundStopped)
            assertEquals("Ride not saved. Open Coastal.", app.sample())
            assertFalse(begin())
            app.store = save
            ShadowSystemClock.advanceBy(Duration.ofSeconds(20))
            settle("retry") { app.active.value == null }
            assertTrue(shadowOf(service).isStoppedBySelf)
            assertEquals(id, rides().single().id)
        } finally { controller.destroy() }
    }

    @Test fun givingUpOnTheLastSaveStopsTheServiceAndKeepsThePartialRide() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        try {
            open()
            val service = controller.get()
            service.onStartCommand(Intent(), 0, 1)
            settle("recording") { app.active.value != null }
            val id = app.active.value!!.id
            app.store = { _, _ -> throw android.database.sqlite.SQLiteFullException("full") }
            service.onStartCommand(Intent(RideService.STOP), 0, 2)
            settle("failure") { app.step.value == RideStep.Unsaved }
            app.keepCheckpoint()
            assertNull(app.active.value)
            assertNull(app.step.value)
            assertTrue(shadowOf(service).isStoppedBySelf)
            assertEquals(id, rides().single().id)
            assertTrue(rides().single().interrupted)
        } finally { controller.destroy() }
    }

    @Test fun theNotificationSaysWhenARideIsNoLongerBeingSaved() {
        open()
        assertTrue(begin())
        val save = app.store
        fun later(what: String, stuck: Boolean) {
            ShadowSystemClock.advanceBy(Duration.ofSeconds(5))
            app.received(board())
            settle(what) { (app.sample() == "Can’t save. Free up space on this phone.") == stuck }
        }
        app.store = { _, _ -> throw android.database.sqlite.SQLiteFullException("full") }
        later("failing", true)
        app.store = { _, _ -> }
        later("saving again", false)
        app.store = save
        finish()
    }

    @Test fun routesTurnedOffDuringTheFirstSaveRecordNoRoute() {
        val manager = app.getSystemService(android.location.LocationManager::class.java)
        shadowOf(app).grantPermissions(android.Manifest.permission.ACCESS_FINE_LOCATION)
        shadowOf(manager).setProviderEnabled(android.location.LocationManager.GPS_PROVIDER, true)
        val controller = Robolectric.buildService(RideService::class.java).create()
        try {
            open()
            app.garage.value = app.garage.value!!.copy(routes = true)
            val disk = CompletableDeferred<Unit>()
            app.store = { _, _ -> disk.await() }
            controller.get().onStartCommand(Intent(), 0, 1)
            app.garage.value = app.garage.value!!.copy(routes = false)
            disk.complete(Unit)
            settle("recording") { app.active.value != null }
            assertTrue(shadowOf(manager).getLocationRequests(android.location.LocationManager.GPS_PROVIDER).isEmpty())
        } finally { controller.destroy() }
    }

    @Test fun savingAgainByHandKeepsTheRide() {
        open()
        assertTrue(begin())
        val id = app.active.value!!.id
        val save = app.store
        app.store = { _, _ -> throw android.database.sqlite.SQLiteFullException("full") }
        var saved = false
        app.finish(true) { saved = true }
        settle("failure") { app.step.value == RideStep.Unsaved }
        assertFalse(saved)
        app.store = save
        app.stopRide()
        settle("retry") { saved }
        assertEquals(id, rides().single().id)
    }

    @Test fun finishWaitsForAReadingTakenAfterTheTap() {
        open()
        assertTrue(begin())
        app.askDistance = { true }
        val tap = SystemClock.elapsedRealtime()
        var saved = false
        app.finish(false) { saved = true }
        // The board can still be sending readings asked for earlier.
        app.received(ticks(board(), 5))
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(RideStep.Finishing, app.step.value)
        assertFalse(saved)
        app.received(ticks(board(), 9).copy(distanceRead = tap))
        // A drop after the reading changes nothing.
        app.received(BoardState(Phase.Waiting, address = profile.id))
        settle("saved") { saved }
        val ride = rides().single()
        assertEquals(9L, ride.ticks)
        assertFalse(ride.interrupted)
    }

    @Test fun aDropBeforeTheFinalReadingLeavesAPartialRide() {
        open()
        assertTrue(begin())
        app.askDistance = { true }
        val tap = SystemClock.elapsedRealtime()
        var saved = false
        app.finish(false) { saved = true }
        app.received(BoardState(Phase.Waiting, address = profile.id))
        app.received(ticks(board(), 9).copy(distanceRead = tap))
        settle("saved") { saved }
        val ride = rides().single()
        assertEquals(2L, ride.ticks)
        assertTrue(ride.interrupted)
    }

    @Test fun noFinalReadingWithinSixSecondsLeavesAPartialRide() {
        open()
        assertTrue(begin())
        app.askDistance = { true }
        var saved = false
        app.finish(false) { saved = true }
        ShadowSystemClock.advanceBy(Duration.ofMillis(DISTANCE_WAIT + 1000))
        settle("saved") { saved }
        assertTrue(rides().single().interrupted)
    }

    @Test fun aNewTripStartsFromAReadingTakenAfterTheTap() {
        open()
        app.askDistance = { true }
        val tap = SystemClock.elapsedRealtime()
        app.restartTrip()
        app.received(ticks(board(), 5))
        assertNull(app.garage.value!!.board!!.mileage?.origin)
        app.received(ticks(board(), 9).copy(distanceRead = tap))
        assertEquals(9L, app.garage.value!!.board!!.mileage?.origin)
        app.restartTrip()
        app.received(BoardState(Phase.Waiting, address = profile.id))
        assertEquals("No odometer reading. Nothing changed.", app.storage.error.value)
        app.received(ticks(board(), 12).copy(distanceRead = tap))
        assertEquals(9L, app.garage.value!!.board!!.mileage?.origin)
    }

    @Test fun deletedDataStaysDeletedWhenAFileIsLeftBehind() {
        open()
        val stuck = java.io.File(app.cacheDir, "stuck").apply { mkdirs() }
        java.io.File(stuck, "copy.gpx").writeText("route")
        assertTrue(stuck.setWritable(false))
        try {
            app.erase(true)
            settle("erased") { !app.busy.value }
            assertTrue(app.garage.value!!.boards.isEmpty())
            assertEquals("Some data couldn’t be deleted. Try again.", app.storage.error.value)
            app.received(board())
            settle("saved") { true }
            assertTrue(app.garage.value!!.boards.none { it.name == profile.name })
            assertTrue(runBlocking { app.storage.garage.first() }.boards.none { it.name == profile.name })
        } finally { stuck.setWritable(true) }
    }

    @Test fun exportSaysWhatItLeftOut() {
        open()
        runBlocking { app.storage.journal.checkpoint(SavedRide("damaged", 1, "{", false)) }
        val uri = android.net.Uri.parse("content://test/export")
        val file = java.io.ByteArrayOutputStream()
        shadowOf(app.contentResolver).registerOutputStream(uri, file)
        app.export(uri)
        settle("exported") { !app.busy.value }
        assertEquals("Export saved. 1 ride file couldn’t be read, so your export doesn’t include it.", app.storage.error.value)
        assertTrue(file.size() > 0)
    }

    @Test fun aDismissedBatteryWarningNeedsARealDrop() {
        open()
        fun report(percent: Int): Boolean {
            val state = board()
            app.received(state.copy(snapshot = state.snapshot.ingest(Field.Battery, byteArrayOf(percent.toByte()), SystemClock.elapsedRealtime())))
            return fullBatteryNotice.id in app.garage.value!!.board!!.seenNotices
        }
        report(98)
        app.garage.value = app.garage.value!!.save(app.garage.value!!.board!!.copy(seenNotices = setOf(fullBatteryNotice.id)))
        assertTrue(report(94))
        assertTrue(report(90))
        assertFalse(report(89))
    }

    @Test fun onlyAPackThatNamesItselfClearsTheRecallWhileDisconnected() {
        open()
        fun report(model: ByteArray): Boolean {
            val now = SystemClock.elapsedRealtime()
            val state = board()
            app.received(state.copy(snapshot = state.snapshot.ingest(Field.Model, byteArrayOf(2), now)
                .ingest(Field.PackModel, model, now).ingest(Field.PackFirmware, byteArrayOf(2, 5, 1), now)))
            return app.garage.value!!.board!!.last!!.xr
        }
        assertFalse(report(byteArrayOf()))
        assertTrue(report("B2XR".toByteArray()))
        assertFalse(report("B2SR".toByteArray()))
    }

    @Test fun preciseLocationIsAlwaysAskedForWithApproximate() {
        val fine = android.Manifest.permission.ACCESS_FINE_LOCATION
        val coarse = android.Manifest.permission.ACCESS_COARSE_LOCATION
        val shadow = shadowOf(app)
        shadow.grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS, coarse)
        assertEquals(listOf(coarse, fine), app.ridePermissions(true))
        assertEquals(emptyList<String>(), app.ridePermissions(false))
        shadow.grantPermissions(fine)
        assertEquals(emptyList<String>(), app.ridePermissions(true))
    }

    private fun reconnected(field: Field, changed: Byte): Mileage {
        open()
        val garage = app.garage.value!!
        val trip = Mileage(BoardModel.MiniX, 2, 1, garage.setup!!.tripKey)
        app.garage.value = garage.save(garage.board!!.copy(mileage = trip))
        ShadowSystemClock.advanceBy(Duration.ofSeconds(6))
        val state = ticks(board(), 9)
        app.received(state.copy(snapshot = state.snapshot.ingest(field, byteArrayOf(changed), SystemClock.elapsedRealtime())))
        return app.garage.value!!.board!!.mileage!!
    }

    @Test fun aReplacementMotorControllerEndsTheTrip() {
        val mileage = reconnected(Field.MotorId, 5)
        assertEquals(9L, mileage.ticks)
        assertNull(mileage.origin)
    }

    @Test fun aFirmwareUpdateKeepsTheTrip() {
        val mileage = reconnected(Field.Firmware, 2)
        assertEquals(listOf(2), app.garage.value!!.board!!.identity!!.firmware)
        assertEquals(9L, mileage.ticks)
        assertEquals(1L, mileage.origin)
    }

    /// Writes run in order, so once this photo is gone everything queued before it has been tried.
    private fun flush() {
        val marker = java.io.File(app.noBackupFilesDir, "marker.jpg").apply { writeText("photo") }
        app.discardDraftPhoto(marker.name)
        settle("writes") { !marker.exists() }
    }

    private fun reports(write: () -> Unit): Boolean {
        app.storage.error.value = null
        write()
        flush()
        return app.storage.error.value != null
    }

    @Test fun aRouteThatCannotBeSavedIsReportedOnceUntilASaveWorks() {
        open()
        val save = app.store
        app.store = { _, _ -> }
        assertTrue(begin())
        val ride = app.active.value!!
        fun point() = reports {
            ShadowSystemClock.advanceBy(Duration.ofSeconds(3))
            app.position(android.location.Location("gps").apply {
                elapsedRealtimeNanos = SystemClock.elapsedRealtimeNanos()
            })
        }
        // A point can't be saved without its ride. That stands in for a full phone.
        assertTrue(point())
        assertFalse(point())
        runBlocking { app.storage.checkpoint(ride, true) }
        assertFalse(point())
        runBlocking { app.storage.journal.delete(ride.id) }
        assertTrue(point())
        app.store = save
        finish()
    }

    @Test fun readingsThatCannotBeSavedAreReportedOnceButTheRidersOwnChangeAlways() {
        open()
        flush()
        fun reading(percent: Int) = reports {
            val state = board()
            app.received(state.copy(snapshot = state.snapshot
                .ingest(Field.Battery, byteArrayOf(percent.toByte()), SystemClock.elapsedRealtime())))
        }
        val folder = java.io.File(app.filesDir, "datastore")
        assertTrue(folder.setWritable(false))
        try {
            assertTrue(reading(80))
            assertFalse(reading(79))
            assertTrue(reports { app.save(app.garage.value!!.copy(metric = true)) })
        } finally { folder.setWritable(true) }
        assertFalse(reading(78))
        assertEquals(78, runBlocking { app.storage.garage.first() }.board!!.last!!.charge)
    }

    @Test @Config(sdk = [30])
    fun legacyBoardReconnectsWithoutLocation() {
        settle("load") { !app.loading.value }
        @Suppress("DEPRECATION")
        app.getSystemService(android.bluetooth.BluetoothManager::class.java).adapter.enable()
        app.garage.value = Garage(agreement = app.policies.record(1, true, true)).save(profile.copy(id = "00:11:22:33:AA:BB"))
        app.visible(true)
        assertNull(app.live.value.message)
        assertEquals(Phase.Connecting, app.live.value.phase)
    }

    @Test @Config(sdk = [30])
    fun legacySearchWithoutLocationAccessNamesLocation() {
        settle("load") { !app.loading.value }
        shadowOf(app.getSystemService(android.location.LocationManager::class.java)).setLocationEnabled(true)
        app.garage.value = Garage(agreement = app.policies.record(1, true, true))
        app.visible(true)
        app.scan()
        assertFalse(app.search.value.scanning)
        assertEquals("Allow Location access to search for nearby boards.", app.search.value.note)
    }

}
