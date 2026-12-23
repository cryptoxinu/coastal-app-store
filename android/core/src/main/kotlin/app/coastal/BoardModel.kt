package app.coastal.core

import kotlinx.serialization.Serializable

val modes = listOf("Beginner", "Eco", "Expert", "Pro", "Hyper")

@Serializable
enum class BoardModel(val code: Int, val label: String, val modeCount: Int, val stockPack: Int?) {
    Dual(1, "Dual", 3, null), DualPlus(2, "Dual+", 4, null),
    Plus(3, "Plus", 4, 2), Stealth(4, "Stealth", 5, 2),
    MiniS(5, "Mini S", 3, 1), MiniX(6, "Mini X", 3, 2);

    val title get() = "Boosted $label"
    val mini get() = this == MiniS || this == MiniX
    val wheel get() = if (this == Plus || this == Stealth) 85 else 80
    val milesPerTick get() = if (wheel == 85) 0.000038386 else 0.000036128
    fun topMph(mode: Int) = if (this == MiniS && mode == 2) 18.0 else speeds[mode]
    fun rated(pack: Int?) = when (pack ?: stockPack) {
        1 -> 7.0
        2 -> if (code <= 2 || this == MiniS) 12.0 else 14.0
        else -> null
    }
    companion object {
        private val speeds = listOf(11.2, 15.5, 19.9, 21.7, 23.6)
        fun from(code: Int?) = entries.find { it.code == code }
    }
}

@Serializable
data class Parts(val mm: Int, val teeth: Int) {
    init { require(mm in 60..130 && teeth in 40..100) }
    val detail get() = "$mm mm · ${teeth}T"
}

@Serializable
data class Setup(val model: BoardModel, val parts: Parts? = null, val calibration: Double = 1.0,
                 val kitId: String? = null, val reportedModel: BoardModel? = null) {
    init { require(calibration in 0.6..1.5) }
    val fitted get() = parts ?: Parts(model.wheel, 56)
    val controller get() = reportedModel ?: model
    val key get() = kitId ?: parts?.detail ?: "stock-${model.code}"
    val tripKey get() = if (kitId == null) key else "$kitId-${model.code}-${fitted.detail}"
    fun sameParts(other: Setup) = kitId == other.kitId && parts == other.parts && model == other.model
    val factor get() = fitted.mm.toDouble() / model.wheel * 56 / fitted.teeth * calibration
    fun miles(ticks: Long) = ticks * model.milesPerTick * factor
    fun calibrated(reference: Double, measured: Double): Setup? {
        val correction = calibration * reference / measured
        return if (measured >= 1 && correction in 0.6..1.5) copy(calibration = correction) else null
    }
}

@Serializable
data class Mileage(val model: BoardModel, val ticks: Long, val origin: Long? = null, val key: String? = null) {
    val total get() = ticks * model.milesPerTick
    fun restart(setup: Setup) = copy(origin = ticks, key = setup.tripKey)
    fun trip(setup: Setup) = origin?.takeIf { model == setup.controller && key == setup.tripKey && it <= ticks }
        ?.let { setup.miles(ticks - it) }
    fun advance(next: Long) = if (next < ticks) Mileage(model, next) else copy(ticks = next)
}

// One bad packet must not erase a trip. Require two consistent readings to accept a reset.
class MileageCursor(private val model: BoardModel, saved: Mileage?) {
    private var previous = saved?.takeIf { it.model == model }
    private var lastAt: Long? = null
    private var suspect: Pair<Long, Long>? = null

    fun accept(ticks: Long, now: Long): Mileage? {
        fun possible(from: Long, time: Long) =
            (ticks - from) * model.milesPerTick <= 0.03 + (now - time).coerceAtLeast(0) * 50.0 / 3600000
        val last = previous
        if (last != null && ticks < last.ticks) {
            val reset = suspect
            if (reset == null || now <= reset.second || ticks < reset.first || !possible(reset.first, reset.second)) {
                suspect = ticks to now
                return null
            }
        } else if (last != null && lastAt?.let { !possible(last.ticks, it) } == true) return null
        suspect = null
        lastAt = now
        previous = last?.advance(ticks) ?: Mileage(model, ticks)
        return previous
    }
}
