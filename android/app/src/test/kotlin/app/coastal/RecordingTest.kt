package app.coastal.android

import android.content.Intent
import android.os.SystemClock
import app.coastal.board.*
import app.coastal.core.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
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
            assertNotNull(app.storage.error.value ?: "Service did not start recording", app.active.value)
            val lock = ShadowPowerManager.getLatestWakeLock()
            assertTrue(lock?.isHeld == true)
            service.onStartCommand(Intent(RideService.STOP), 0, 2)
            assertFalse(lock.isHeld)
            assertNull(app.active.value)
        } finally { controller.destroy() }
    }

    @Test fun lapsedLocationAccessIsReportedWhenRoutesAreOn() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        try {
            open()
            app.garage.value = app.garage.value!!.copy(routes = true)
            controller.get().onStartCommand(Intent(), 0, 1)
            assertNotNull(app.active.value)
            assertTrue(app.storage.error.value.orEmpty().contains("without a route"))
        } finally { controller.destroy() }
    }

    @Test fun destroyingServiceEndsRecordingAndReleasesLock() {
        val controller = Robolectric.buildService(RideService::class.java).create()
        val lock = try {
            open()
            controller.get().onStartCommand(Intent(), 0, 1)
            assertNotNull(app.storage.error.value, app.active.value)
            requireNotNull(ShadowPowerManager.getLatestWakeLock()).also { assertTrue(it.isHeld) }
        } finally { controller.destroy() }
        assertFalse(lock.isHeld)
        assertNull(app.active.value)
    }

    @Test fun staleOdometerCannotStartARide() {
        open(20000)
        assertFalse(app.begin())
    }

    @Test fun briefGapIsUncleanButNotPartial() {
        open()
        assertTrue(app.begin())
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
        app.finish(false)
        assertNull(app.active.value)
    }

    @Test fun unknownPackIsNotAReplacement() {
        open()
        assertTrue(app.begin())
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
        assertTrue(app.begin())
        val state = board()
        val now = SystemClock.elapsedRealtime()
        app.received(state.copy(snapshot = state.snapshot.ingest(Field.Charging, byteArrayOf(), now)
            .ingest(Field.Odometer, byteArrayOf(12,0,0,0), now)))
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        assertFalse(app.active.value!!.clean)
        assertEquals(12L, app.active.value!!.ticks)
        app.finish(false)
    }

    @Test fun rideKeepsSetupAfterEditingAndDeletion() {
        open()
        val kit = Kit("Sunrise", Parts(105, 68), Wheel.Orange)
        app.garage.value = Garage(agreement = app.policies.record(1, true, true)).save(kit).save(profile.copy(kit = kit.id))
        assertTrue(app.begin())
        app.garage.value = app.garage.value!!.save(kit.copy(name = "Lime", wheel = Wheel.Lime)).remove(kit)
        val ride = requireNotNull(app.active.value)
        assertEquals("Sunrise", ride.setupName)
        assertEquals("Orange", ride.wheelColor)
        assertEquals(kit.parts, ride.setup.parts)
        app.finish(false)
    }

    @Test fun chargerSampleBeforeStartIsInsufficient() {
        open()
        app.received(board().copy(rideStart = null))
        assertFalse(app.begin())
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
            assertTrue(app.begin())
            assertNotNull(app.sample())
            assertFalse(app.paused.value)
            if (count == 1) assertFalse(app.active.value!!.clean)
            app.finish(false)
        }
    }


    @Test fun aGapLongerThanTenMinutesEndsRecording() {
        open()
        assertTrue(app.begin())
        app.received(BoardState(Phase.Waiting, address = profile.id))
        assertNotNull(app.sample())
        ShadowSystemClock.advanceBy(Duration.ofSeconds(601))
        app.received(board())
        assertNull(app.sample())
        app.finish(true)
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
        assertFalse(app.begin())
        assertNull(app.active.value)
        assertFalse(app.search.value.scanning)
        assertTrue(app.review.value)
        open()
        assertTrue(app.begin())
        app.garage.value = Garage(declined = true).save(profile)
        app.erase(true)
        assertNotNull(app.active.value)
        app.finish(false)
        assertNull(app.active.value)
    }


    @Test fun wallClockCorrectionDoesNotPauseRide() {
        open()
        assertTrue(app.begin())
        val current = requireNotNull(app.active.value)
        // The recorded start is now ahead of the wall clock, while elapsed time still advances.
        app.active.value = current.copy(start = current.start + 60000, end = current.end + 60000)
        ShadowSystemClock.advanceBy(Duration.ofSeconds(2))
        app.received(board())
        assertNotNull(app.sample())
        assertFalse(app.paused.value)
        assertEquals(2.0, app.active.value!!.seconds, 0.01)
        app.finish(false)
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

}
