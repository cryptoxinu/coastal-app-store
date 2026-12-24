package app.coastal.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.roundToLong

class RangeVectorTest {
    @Serializable data class History(val rides: Int, val mode: Int, val initial: Int, val spent: Int,
                                     val miles: Double, val seconds: Long)
    @Serializable data class Case(val mode: Int, val charge: Int, val reserve: Int, val trained: Boolean,
                                 val expected: Double, val tolerance: Double)
    @Serializable data class Pack(val model: Int, val capacity: Long, val pack: Int?, val ratio: Double)
    @Serializable data class Board(val model: Int, val pack: Int, val mode: Int,
                                  val starting: Double, val low: Double, val learned: Double)
    @Serializable data class TwoMode(val count: Int, val slot: Int, val name: String, val excluded: Int)
    @Serializable data class Trip(val start: Long, val end: Long, val distance: Double, val total: Double,
                                 val reset: Double, val tolerance: Double)
    @Serializable data class Vectors(
        val model: Int, val mm: Int, val teeth: Int, val capacity: List<Long>, val ratios: List<Double>,
        val modes: List<Int>, val unweighted: List<Double>, val formulaTolerance: Double,
        val history: History, val cases: List<Case>, val packs: List<Pack>, val boardHistory: History,
        val boards: List<Board>, val twoMode: TwoMode, val trip: Trip
    )

    @Test fun sharedRangeAndTrip() {
        val v = Json.decodeFromString<Vectors>(requireNotNull(javaClass.getResource("/range.json")).readText())
        val model = requireNotNull(BoardModel.from(v.model))
        val setup = Setup(model, Parts(v.mm, v.teeth))
        for ((i, capacity) in v.capacity.withIndex()) assertEquals(v.ratios[i], RangeModel.ratio(capacity, model))
        for (mode in v.modes) assertEquals(v.unweighted[mode], RangeModel.ratedMiles(mode, 1.0, 0.0), v.formulaTolerance)
        for (row in v.packs)
            assertEquals("$row", row.ratio, RangeModel.ratio(row.capacity, BoardModel.from(row.model)!!, row.pack)!!, 0.00001)
        fun rides(h: History, setup: Setup) = List(h.rides) { day ->
            val start = day * 86400000L
            Ride("deck", setup, start, 0, h.initial, null, listOf(Segment(h.mode, 0, h.initial)),
                end = start + h.seconds * 1000, ticks = (h.miles / setup.miles(1)).roundToLong(),
                remaining = h.initial - h.spent)
        }
        for (row in v.boards) {
            val stock = Setup(BoardModel.from(row.model)!!)
            fun range(history: List<Ride>) = RangeModel(stock, history, pack = row.pack).estimate(row.mode, 100, 15)
            assertEquals("$row", row.starting, range(emptyList()).miles, 0.001)
            assertEquals("Nothing learned shows the careful end: $row", row.low, range(emptyList()).shown, 0.001)
            assertEquals("$row", row.learned, range(rides(v.boardHistory, stock)).shown, 0.001)
        }
        val h = v.history
        val rides = rides(h, setup)
        for (row in v.cases) {
            val range = RangeModel(setup, if (row.trained) rides else emptyList())
            val estimate = range.estimate(row.mode, row.charge, row.reserve)
            assertEquals(row.expected, estimate.miles, row.tolerance)
            assertEquals(if (row.trained) h.rides else 0, estimate.rides)
        }
        with(v.twoMode) {
            val board = Snapshot().ingest(Field.Count, byteArrayOf(count.toByte()), 0)
            assertEquals(name, modes[board.ingest(Field.Mode, byteArrayOf(slot.toByte()), 0).mode!!])
            assertNull(board.ingest(Field.Mode, byteArrayOf(excluded.toByte()), 0).mode)
        }
        with(v.trip) {
            val stock = Setup(model)
            val mileage = Mileage(model, start).restart(stock).advance(end)
            assertEquals(distance, mileage.trip(stock)!!, tolerance)
            assertEquals(total, mileage.total, tolerance)
            assertEquals(reset, mileage.restart(stock).trip(stock)!!, tolerance)
            assertNull(mileage.advance(start).trip(stock))
        }
    }
}
