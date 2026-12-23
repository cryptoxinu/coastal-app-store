package app.coastal.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class VectorTest {
    @Serializable data class Board(val code: Int, val name: String, val count: Int, val miles: Double, val eco: Double)
    @Serializable data class Wheels(val model: Int, val mm: Int, val teeth: Int, val factor: Double)
    @Serializable data class Vectors(
        val tolerance: Double, val ecoTolerance: Double, val mph: Double,
        val speed: List<Int>, val odometer: List<Int>, val unknown: List<Int>,
        val modes: List<String>, val boards: List<Board>, val parts: List<Wheels>
    )

    @Test fun sharedConversions() {
        val json = requireNotNull(javaClass.getResource("/coastal.json")).readText()
        val v = Json.decodeFromString<Vectors>(json)
        val base = Snapshot().ingest(Field.Speed, v.speed.map(Int::toByte).toByteArray(), 0).ingest(Field.Odometer, v.odometer.map(Int::toByte).toByteArray(), 0)
        for (row in v.boards) {
            val board = base.ingest(Field.Model, byteArrayOf(row.code.toByte()), 0)
            val model = requireNotNull(board.model)
            assertEquals(row.name, model.title)
            assertEquals(v.modes.take(row.count), modes.take(model.modeCount))
            assertEquals(v.mph, board.stockMph!!, v.tolerance)
            assertEquals(row.miles, board.stockMiles!!, v.tolerance)
            assertEquals(row.eco, RangeModel(Setup(model)).estimate(1, 100, 0).miles, v.ecoTolerance)
        }
        for (code in v.unknown) {
            val board = base.ingest(Field.Model, byteArrayOf(code.toByte()), 0)
            assertNull(board.model)
            assertNull(board.stockMph)
            assertNull(board.stockMiles)
        }
        for (row in v.parts) {
            val setup = Setup(requireNotNull(BoardModel.from(row.model)), Parts(row.mm, row.teeth))
            assertEquals(row.factor, setup.factor, v.tolerance)
        }
    }
}
