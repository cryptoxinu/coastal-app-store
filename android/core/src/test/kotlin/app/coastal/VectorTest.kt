package app.coastal.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class VectorTest {
    @Serializable data class Board(val code: Int, val name: String, val count: Int, val miles: Double, val eco: Double,
        val mph: Double, val sr: Double, val xr: Double, val topMPH: List<Double>)
    @Serializable data class Pack(val model: List<Int>, val firmware: List<Int>, val code: Int?, val recall: Boolean)
    @Serializable data class Ad(val name: String, val services: Set<String>, val kind: String,
        val manufacturer: List<Int> = emptyList(), val pairing: Boolean? = null, val version: String? = null)
    @Serializable data class Boundary(val percent: Int, val charging: Boolean, val warn: Boolean)
    @Serializable data class Safety(val fullBatteryPercent: Int, val cases: List<Boundary>)
    @Serializable data class Wheels(val model: Int, val mm: Int, val teeth: Int, val factor: Double)
    @Serializable data class Vectors(
        val tolerance: Double, val ecoTolerance: Double, val advertisements: List<Ad>, val packs: List<Pack>,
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
            assertEquals(row.topMPH, List(row.count) { model.topMph(it) })
            assertEquals(row.sr, model.rated(1))
            assertEquals(row.xr, model.rated(2))
            assertEquals(row.mph, board.stockMph!!, v.tolerance)
            assertEquals(row.miles, board.stockMiles!!, v.tolerance)
            assertEquals(row.eco, RangeModel(Setup(model)).estimate(1, 100, 0).miles, v.ecoTolerance)
        }
        for (pack in v.packs) {
            val board = base.ingest(Field.PackModel, pack.model.map(Int::toByte).toByteArray(), 0)
                .ingest(Field.PackFirmware, pack.firmware.map(Int::toByte).toByteArray(), 0)
            assertEquals(pack.code, board.pack)
            assertEquals(pack.toString(), !pack.recall, board.identifiedXR)
        }
        for (row in v.advertisements) {
            val raw = row.manufacturer
            val hint = Advertisement.parse(row.name, row.services, true, raw.firstOrNull(), raw.drop(2).map(Int::toByte).toByteArray())
            assertEquals(row.kind, Advertisement.kind(row.name, row.services))
            assertEquals(row.kind == "board", hint != null)
            assertEquals(row.version, hint?.version)
            assertEquals(row.pairing, hint?.pairing)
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

    @Test fun batteryThresholdAndFreshness() {
        val v = Json.decodeFromString<Safety>(requireNotNull(javaClass.getResource("/safety.json")).readText())
        assertEquals(v.fullBatteryPercent, FULL_BATTERY)
        for (row in v.cases) {
            val board = Snapshot().ingest(Field.Charging, byteArrayOf(if (row.charging) 1 else 0), 0)
                .ingest(Field.Battery, byteArrayOf(row.percent.toByte()), 0)
            assertEquals(row.warn, board.fullBatteryRisk)
            assertFalse(board.current(36000).fullBatteryRisk)
        }
        assertEquals(5, Field.Mode.pollSeconds(false))
    }

}
