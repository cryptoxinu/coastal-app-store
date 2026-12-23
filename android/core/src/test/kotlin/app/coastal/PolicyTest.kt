package app.coastal.core

import org.junit.Assert.*
import org.junit.Test

class PolicyTest {
    @Test fun packetBoundsAndExpiry() {
        val snapshot = Snapshot().ingest(Field.Count, byteArrayOf(2), 0)
            .ingest(Field.Mode, byteArrayOf(2), 0).ingest(Field.Battery, byteArrayOf(80), 0)
            .ingest(Field.Odometer, byteArrayOf(-1,-1,-1,-1), 0)
        assertEquals(2, snapshot.mode)
        assertNull(snapshot.ingest(Field.Mode, byteArrayOf(1), 0).mode)
        assertNull(snapshot.ingest(Field.Battery, byteArrayOf(101), 1).battery)
        assertEquals(80, snapshot.current(35000).battery)
        assertNull(snapshot.current(35001).battery)
        assertNull(snapshot.current(10001).ticks)
        assertEquals(0xffffffffL, snapshot.current(40000, true).ticks)
    }

    @Test fun advertisementIsOnlyAHint() {
        val bytes = byteArrayOf(2, 5, 1, -1, -1, -1)
        fun ad(name: String, payload: ByteArray = bytes) =
            Advertisement.parse(name, setOf(VEHICLE), true, 2, payload)
        assertEquals("1.5.2", ad("Trevor")?.version)
        assertEquals(true, ad("Trevor")?.pairing)
        assertNull(ad("Boosted Rev123"))
        assertNull(ad("BoostedRemote"))
        assertNull(ad("Board", bytes.copyOf(5))?.pairing)
        assertNull(Advertisement.parse("", emptySet(), true, 2, bytes))
    }

    @Test fun odometerRejectsJumpsAndConfirmsResets() {
        val setup = Setup(BoardModel.Plus)
        val cursor = MileageCursor(setup.model, Mileage(setup.model, 10000).restart(setup))
        val next = cursor.accept(20000, 0)!!
        assertEquals(0.38386, next.trip(setup)!!, 1e-6)
        assertNull(next.trip(setup.copy(parts = Parts(90, 56))))
        assertNull(cursor.accept(100000, 500))
        assertNull(cursor.accept(1, 1000))
        assertNull(cursor.accept(2, 2000)!!.origin)
    }

    @Test fun onlyCleanRidesTrainTheRange() {
        val setup = Setup(BoardModel.MiniX)
        val ride = Ride("demo", setup, 0, 0, 90, null, listOf(Segment(1, 0, 90)),
            end = 900000, ticks = 90000, remaining = 50)
        fun estimate(rides: List<Ride>) = RangeModel(setup, rides).estimate(1, 90, 15)
        assertEquals(estimate(emptyList()), estimate(listOf(ride.copy(interrupted = true))))
        assertTrue(estimate(listOf(ride)).miles < estimate(emptyList()).miles)
        assertEquals(0.0, RangeModel(setup).estimate(1, 10, 15).miles, 0.0)
        assertEquals(1.1, setup.calibrated(2.2, 2.0)!!.factor, 1e-6)
    }

    @Test fun ridesInAModeTheBoardDoesNotHaveTeachNothing() {
        val setup = Setup(BoardModel.MiniX)
        fun ride(mode: Int) = Ride("deck", setup, 0, 0, 90, null, listOf(Segment(mode, 0, 90)),
            end = 900000, ticks = 90000, remaining = 50)
        fun estimate(rides: List<Ride>, slots: Int) = RangeModel(setup, rides, slots = slots).estimate(1, 90, 15)
        assertEquals(estimate(emptyList(), 3), estimate(listOf(ride(4)), 3))
        assertNotEquals(estimate(emptyList(), 5), estimate(listOf(ride(4)), 5))
        assertEquals(1, estimate(listOf(ride(2)), 3).rides)
        assertEquals(3, RangeModel.slots(2, emptyList(), BoardModel.Stealth))
        assertEquals(4, RangeModel.slots(4, listOf(ride(4)), BoardModel.Stealth))
        assertEquals(5, RangeModel.slots(null, listOf(ride(1), ride(4)), BoardModel.MiniX))
        assertEquals(3, RangeModel.slots(null, emptyList(), BoardModel.MiniX))
    }

    @Test fun rideRejectsGapsResetsChargingAndPackChanges() {
        val start = Snapshot().ingest(Field.Model, byteArrayOf(6), 0)
            .ingest(Field.Odometer, byteArrayOf(100,0,0,0), 0)
            .ingest(Field.Mode, byteArrayOf(1), 0).ingest(Field.Count, byteArrayOf(3), 0)
            .ingest(Field.Charging, byteArrayOf(0), 0).ingest(Field.Battery, byteArrayOf(87), 0)
        val ride = requireNotNull(Ride.start("deck", Setup(BoardModel.MiniX), start, 0))
        assertNull(ride.observe(start.current(11000), 11000))
        assertNull(ride.observe(start.ingest(Field.Odometer, byteArrayOf(1,0,0,0), 100), 100))
        assertNull(ride.observe(start.ingest(Field.Odometer, byteArrayOf(1,0,1,0), 100), 100))
        assertNull(ride.observe(start.ingest(Field.Charging, byteArrayOf(2), 100), 100))
        val reported = start.ingest(Field.PackId, byteArrayOf(1,0,0,0), 100)
        assertNotNull(ride.observe(reported, 100))
        assertNull(ride.copy(packId = 2L).observe(reported, 100))
        val next = start.ingest(Field.Speed, byteArrayOf(64,-14), 1000)
            .ingest(Field.Mode, byteArrayOf(2), 1000).ingest(Field.Odometer, byteArrayOf(-56,0,0,0), 1000)
        val observed = requireNotNull(ride.observe(next, 1000))
        assertEquals(10.0, observed.peak, 1e-6)
        assertEquals(2, observed.segments.size)
        assertEquals(0.0036128, observed.miles, 1e-7)
    }
}
