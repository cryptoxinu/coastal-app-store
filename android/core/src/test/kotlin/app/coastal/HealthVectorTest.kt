package app.coastal.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.roundToLong

class HealthVectorTest {
    @Serializable data class Readings(
        val name: String, val now: Double, val doubt: Double, val readings: List<List<Double>>, val value: Double?,
        val low: Double, val high: Double, val needs: Int, val used: Int, val changed: Double?, val trend: List<List<Double>>,
        val kg: Double? = null
    )
    @Serializable data class Row(val day: Double, val mode: Int, val initial: Int, val spent: Int, val miles: Double)
    @Serializable data class Step(val kind: String, val miles: Double, val change: Double)
    @Serializable data class Rides(
        val name: String, val model: Int, val pack: Int, val mm: Int, val teeth: Int, val mode: Int, val now: Double,
        val rides: List<Row>, val value: Double?, val low: Double, val high: Double, val needs: Int, val counted: Int,
        val steps: List<Step>, val kg: Double? = null
    )
    @Serializable data class Vectors(val tolerance: Double, val readings: List<Readings>, val rideTolerance: Double, val rides: List<Rides>)

    private val vectors = Json.decodeFromString<Vectors>(requireNotNull(javaClass.getResource("/health.json")).readText())

    private fun history(rows: List<Row>, setup: Setup) = rows.map {
        val start = (it.day * 86400000).roundToLong()
        Ride("deck", setup, start, 0, it.initial, null, listOf(Segment(it.mode, 0, it.initial)),
            end = start + 1200000, ticks = (it.miles / setup.miles(1)).roundToLong(), remaining = it.initial - it.spent)
    }

    @Test fun sharedReadings() {
        assertTrue(vectors.readings.isNotEmpty())
        for (row in vectors.readings) {
            val readings = row.readings.map { BatteryHealth.Reading(it[0], it[1], it[2], it[3].toInt()) }
            val health = BatteryHealth.of(readings, row.now, row.doubt, row.kg)
            assertEquals(row.name, row.value == null, health.value == null)
            if (row.value != null) {
                assertEquals(row.name, row.value, health.value!!, vectors.tolerance)
                assertEquals(row.name, row.low, health.low, vectors.tolerance)
                assertEquals(row.name, row.high, health.high, vectors.tolerance)
                assertTrue(row.name, health.value!! <= 1)
            }
            assertEquals(row.name, row.needs, health.needs)
            assertEquals(row.name, row.used, health.readings)
            assertEquals(row.name, row.changed, health.changed)
            val trend = BatteryHealth.trend(readings, row.now, row.doubt, kilograms = row.kg)
            assertEquals(row.name, row.trend.size, trend.size)
            for ((point, expected) in trend.zip(row.trend)) {
                assertEquals(row.name, expected[0], point.first, vectors.tolerance)
                assertEquals(row.name, expected[1], point.second, vectors.tolerance)
            }
        }
    }

    @Test fun sharedRides() {
        assertTrue(vectors.rides.isNotEmpty())
        for (row in vectors.rides) {
            val model = BoardModel.from(row.model)!!
            val setup = Setup(model, Parts(row.mm, row.teeth))
            val report = RangeModel(setup, history(row.rides, setup), pack = row.pack, now = (row.now * 86400000).roundToLong(),
                slots = model.modeCount).wear(row.mode, row.kg)!!
            assertEquals(row.name, row.kg, report.kilograms)
            assertEquals(row.name, row.value == null, report.health.value == null)
            if (row.value != null) {
                assertEquals(row.name, row.value, report.health.value!!, vectors.rideTolerance)
                assertEquals(row.name, row.low, report.health.low, vectors.rideTolerance)
                assertEquals(row.name, row.high, report.health.high, vectors.rideTolerance)
            }
            assertEquals(row.name, row.needs, report.health.needs)
            assertEquals(row.name, row.counted, report.rides)
            assertEquals(row.name, row.steps.map { it.kind }, report.steps.map { it.kind.name.lowercase() })
            for ((step, expected) in report.steps.zip(row.steps)) {
                assertEquals(row.name, expected.miles, step.miles, 0.02)
                assertEquals(row.name, expected.change, step.change, vectors.rideTolerance)
            }
        }
    }

    @Test fun healthNeedsAPackAndIgnoresTheCapacityCount() {
        val setup = Setup(BoardModel.DualPlus)
        val row = vectors.rides.first { it.model == 2 }
        val rides = history(row.rides, setup)
        // A second-generation board came with either pack, so without a report there is no new figure to compare with.
        assertNull(RangeModel(setup, rides, slots = 4).wear(2))
        // The capacity count can say which pack it is. It never says how worn: half a new count reads the same.
        val now = (row.now * 86400000).roundToLong()
        val half = RangeModel(setup, rides, capacity = 2_000_000, pack = 2, now = now, slots = 4).wear(row.mode)
        assertEquals(RangeModel(setup, rides, capacity = 4_000_000, pack = 2, now = now, slots = 4).wear(row.mode), half)
        assertEquals(row.value!!, half!!.health.value!!, vectors.rideTolerance)
        assertNotNull(RangeModel(setup, rides, capacity = 4_000_000, now = now, slots = 4).wear(row.mode))
    }

    @Test fun anotherPacksRidesAreTheCallersToLeaveOut() {
        val setup = Setup(BoardModel.Stealth)
        val none = RangeModel(setup, emptyList(), pack = 2).wear(2)!!
        assertNull(none.health.value)
        assertEquals(4, none.health.needs)
        assertEquals(listOf(HealthStep.Kind.New), none.steps.map { it.kind })
    }
}
