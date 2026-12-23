package app.coastal.core

private val excluded = setOf(
    "F4C4772C-0056-11E6-8D22-5E5517507C66", "AFC05DA0-0CD4-11E6-A148-3E1D05DEFE78",
    "DA2B84F1-6279-48DE-BDC0-AFBEA0226079"
)

data class Advertisement(val name: String, val pairing: Boolean?, val version: String?) {
    companion object {
        fun parse(name: String, services: Set<String>, connectable: Boolean,
                  manufacturer: Int?, payload: ByteArray?): Advertisement? {
            val words = name.lowercase().split(Regex("[^\\p{L}]+"))
            val compact = words.joinToString("")
            if (!connectable || VEHICLE !in services || services.any { it in excluded } ||
                "rev" in words || "remote" in words || compact.startsWith("boostedrev") ||
                compact.startsWith("boostedremote")) return null
            val label = name.filterNot { it.isISOControl() }.take(48).ifBlank { "Boosted board" }
            if (manufacturer != null && payload?.size == 6) {
                val frame = listOf(manufacturer and 255, manufacturer ushr 8) + payload.map { it.toInt() and 255 }
                if (frame[0] in setOf(0, 2) && frame[1] == 0 && frame[2] < 100 &&
                    frame[3] < 100 && frame[4] in 1..2) {
                    return Advertisement(label, frame[0] == 2, frame.slice(4 downTo 2).joinToString("."))
                }
            }
            return Advertisement(label, null, null)
        }
    }
}

enum class Phase { Idle, Scanning, Waiting, Connecting, Services, Fields, Live, Pairing, Changed, Unsupported, Demo }
data class Link(val phase: Phase = Phase.Idle, val deadline: Long? = null) {
    fun expired(now: Long) = deadline?.let { now >= it } == true
}

class RetryLadder {
    private var step = 0
    fun next(): Long {
        val delay = listOf(1, 2, 5, 15)[step]
        step = minOf(step + 1, 3)
        return delay * 1000L
    }
    fun reset() { step = 0 }
}

fun Field.pollSeconds(recording: Boolean): Int? = when (this) {
    Field.Speed -> if (recording) 1 else 2
    Field.Odometer -> if (recording) 3 else 30
    Field.Mode -> if (recording) 4 else 25
    Field.Count -> if (recording) 24 else 30
    Field.Charging -> if (recording) 10 else 18
    Field.Battery -> if (recording) 15 else 30
    Field.Lights -> 8
    else -> null
}
