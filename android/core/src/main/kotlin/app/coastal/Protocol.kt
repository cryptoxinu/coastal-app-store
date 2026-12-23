package app.coastal.core

import kotlinx.serialization.Serializable
import java.util.UUID

const val FULL_BATTERY = 95
// A dismissed warning comes back only after a real drop, not a small wobble around the warning point.
const val FULL_BATTERY_RESET = FULL_BATTERY - 5
const val VEHICLE = "7DC55A86-C61F-11E5-9912-BA0BE0483C18"
private const val BASE = "-C61F-11E5-9912-BA0BE0483C18"
private const val BEAMS = "-D410-42E2-848A-1218201468FC"
private const val INFO = "-0000-1000-8000-00805F9B34FB"

enum class Field(code: String, val lifetime: Int? = null) {
    Model("7DC59643"), Count("7DC55DEC", 35), Firmware("00002A26"),
    MotorFirmware("7DC5C202"), MotorId("7DC5C201"),
    Battery("65A8EEAE", 35), Charging("65A8F5D4", 25), Mode("7DC55F22", 35),
    Odometer("7DC56594", 10), Speed("7DC56B34", 3), Lights("EA32DCAC", 12),
    Capacity("65A8F3C2"), PackModel("65A8F831"), PackFirmware("65A8F833"), PackId("65A8F834");

    private val prefix = code.take(4)
    val service: UUID = UUID.fromString(when (prefix) {
        "EA32" -> "EA32B817$BEAMS"
        "0000" -> "0000180A$INFO"
        "65A8" -> "65A8EAA8$BASE"
        else -> VEHICLE
    })
    val id: UUID = UUID.fromString(code + when (prefix) {
        "0000" -> INFO
        "EA32" -> BEAMS
        else -> BASE
    })

    fun valid(data: List<Int>) = when (this) {
        Speed -> data.size == 2
        Odometer, Capacity, PackId -> data.size == 4
        Battery -> data.size == 1 && data.first() <= 100
        Count -> data.size == 1 && data.first() in 1..5
        Mode -> data.size == 1 && data.first() < 5
        Model, Charging, Lights -> data.size == 1
        MotorFirmware -> data.size in 3..4
        else -> data.size in 1..64
    }
}

@Serializable
data class Identity(val model: BoardModel, val count: Int, val firmware: List<Int>,
                    val motor: List<Int>, val motorId: List<Int>)

data class Packet(val bytes: List<Int>, val time: Long)
data class Snapshot(private val packets: Map<Field, Packet> = emptyMap()) {
    fun ingest(field: Field, bytes: ByteArray, now: Long): Snapshot {
        val data = bytes.map { it.toInt() and 255 }
        return Snapshot(if (field.valid(data)) packets + (field to Packet(data, now)) else packets - field)
    }

    fun current(now: Long, parked: Boolean = false) = Snapshot(packets.filter { (field, packet) ->
        val limit = if (parked && field == Field.Odometer) 40 else field.lifetime
        limit == null || now - packet.time in 0L..limit * 1000L
    })

    fun time(field: Field) = packets[field]?.time
    fun bytes(field: Field) = packets[field]?.bytes
    fun byte(field: Field) = bytes(field)?.first()
    private fun number(field: Field) = bytes(field)?.foldRight(0L) { byte, acc -> (acc shl 8) + byte }
    val ticks get() = number(Field.Odometer)
    val capacity get() = number(Field.Capacity)
    val packId get() = number(Field.PackId)?.takeIf { it in 1L until 0xffffffffL }
    val model get() = BoardModel.from(byte(Field.Model))
    val stockMiles get() = model?.let { board -> ticks?.times(board.milesPerTick) }
    val stockMph get() = model?.let { speedFor(it) }
    fun speedFor(board: BoardModel) = number(Field.Speed)?.toShort()?.let {
        if (model == null) null else it / 352.0 * (board.milesPerTick / 0.000036128)
    }
    val fullBatteryRisk get() = (battery ?: 0) >= FULL_BATTERY && charging == false
    val battery get() = byte(Field.Battery)
    val charging get() = byte(Field.Charging)?.let { it != 0 }
    val lights get() = byte(Field.Lights)?.let { listOf("Off", "On", "Automatic").getOrNull(it) }
    val mode get() = byte(Field.Mode)?.takeIf {
        when (val count = byte(Field.Count)) {
            null -> false
            2 -> it == 0 || it == 2
            else -> it < count
        }
    }
    private val packName get() = bytes(Field.PackModel).orEmpty().takeWhile { it != 0 }
        .map { it.toChar() }.joinToString("").uppercase()
    val pack: Int? get() {
        val data = bytes(Field.PackModel).orEmpty()
        val name = packName
        val type = when {
            data == listOf(1) || "SR" in name -> 1
            data == listOf(2) || "XR" in name -> 2
            else -> null
        }
        val firmware = bytes(Field.PackFirmware)?.takeIf { it.size >= 3 }?.first()?.takeIf { it in 1..2 }
        return if (type != null && firmware != null && type != firmware) null else type ?: firmware
    }

    // Firmware and capacity can't rule out the 2017 recall. Only a pack that names itself an XR can.
    val identifiedXR get() = pack == 2 &&
        (bytes(Field.PackModel) == listOf(2) || packName in setOf("XR", "B2XR", "B3XR"))

    // Require both motor fields on Android. Incomplete controllers can still display telemetry.
    fun identity(): Identity? {
        val count = byte(Field.Count)?.takeIf { it >= 3 } ?: return null
        return Identity(model ?: return null, count, bytes(Field.Firmware) ?: return null,
            bytes(Field.MotorFirmware) ?: return null, bytes(Field.MotorId) ?: return null)
    }
}
