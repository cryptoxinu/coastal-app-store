package app.coastal.core

import kotlinx.serialization.Serializable
import java.util.UUID
import kotlin.math.abs

@Serializable
data class Segment(val mode: Int, val ticks: Long, val battery: Int) {
    init { require(mode in modes.indices && battery in 0..100 && ticks in 0L..0xffffffffL) }
}

@Serializable
data class Ride(
    val board: String, val setup: Setup, val start: Long, val startTicks: Long,
    val initial: Int, val packId: Long?, val segments: List<Segment>,
    val id: String = UUID.randomUUID().toString(),
    val end: Long = start, val ticks: Long = startTicks, val remaining: Int = initial,
    val peak: Double = 0.0, val interrupted: Boolean = false, val clean: Boolean = true,
    val setupName: String? = null, val wheelColor: String? = null
) {
    val miles get() = setup.miles((ticks - startTicks).coerceAtLeast(0))
    val seconds get() = (end - start).coerceAtLeast(0) / 1000.0
    val spent get() = initial - remaining

    fun packChanged(snapshot: Snapshot) = packId != null && snapshot.packId != null && snapshot.packId != packId

    fun observe(snapshot: Snapshot, now: Long): Ride? {
        val counter = snapshot.ticks ?: return null
        if (snapshot.model != setup.controller || snapshot.charging == true || counter < ticks ||
            packChanged(snapshot) || now < end ||
            setup.miles(counter - startTicks) > 0.03 + (now - start) * 50.0 / 3600000) return null
        val charge = snapshot.battery
        val mode = snapshot.mode
        val speed = snapshot.speedFor(setup.model)?.let { abs(it) * setup.factor }?.takeIf { it < 50 }
        val change = mode != null && mode != segments.lastOrNull()?.mode
        return copy(ticks = counter, remaining = charge ?: remaining, end = now,
            peak = maxOf(peak, speed ?: 0.0),
            clean = clean && snapshot.charging == false && charge != null && charge <= remaining + 2 && mode != null,
            segments = if (change) segments + Segment(requireNotNull(mode), counter, charge ?: remaining) else segments)
    }

    companion object {
        fun start(board: String, setup: Setup, snapshot: Snapshot, now: Long): Ride? {
            if (snapshot.model != setup.controller || snapshot.charging != false) return null
            val ticks = snapshot.ticks ?: return null
            val battery = snapshot.battery ?: return null
            val mode = snapshot.mode
            val segments = mode?.let { listOf(Segment(it, ticks, battery)) }.orEmpty()
            return Ride(board, setup, now, ticks, battery, snapshot.packId, segments, clean = mode != null)
        }
    }
}
