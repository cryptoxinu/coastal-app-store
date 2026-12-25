package app.coastal.core

import kotlin.math.*

data class Estimate(val miles: Double, val low: Double, val high: Double, val rated: Double?, val rides: Int) {
    /// The one number the screens show. Until a ride has taught the model, `miles` is a new pack's figure and every pack is
    /// years old by now, so it is the careful end.
    val shown get() = if (rides == 0) low else miles
}

// Recorded-ride subset of the iPhone filter. No weather, passive trips or planner inputs.
class RangeModel(
    private val setup: Setup, history: List<Ride> = emptyList(), private val capacity: Long? = null,
    private val pack: Int? = null, private val now: Long? = null, private val slots: Int = modes.size
) {
    companion object {
        /// How many mode numbers this board uses. Two modes are Beginner and Expert, numbers 0 and 2, so they need three.
        fun slots(reported: Int?, history: List<Ride>, model: BoardModel?): Int = when (reported) {
            null -> history.flatMap { it.segments }.maxOfOrNull { it.mode }?.plus(1) ?: model?.modeCount ?: 3
            2 -> 3
            else -> reported
        }

        /// A new pack's capacity count, by pack.
        private fun new(pack: Int) = if (pack == 2) 4_000_000.0 else 2_400_000.0

        /// The model's rated range for its pack, scaled by how much of a new pack's capacity is left when that reads
        /// plausibly. The reported pack comes first; without one, the count itself says which it is. A pack that reads
        /// nearly dead still counts as 30%, and one that reads above new counts as new.
        fun ratio(capacity: Long?, model: BoardModel, pack: Int? = null): Double? {
            if (capacity == null || capacity !in 240_000L..8_000_000L) return model.rated(pack)?.div(7)
            val fitted = pack ?: if (capacity >= 3_000_000) 2 else 1
            val rated = model.rated(fitted)?.div(7) ?: if (fitted == 2) 2.0 else 1.0
            return rated * (capacity / new(fitted)).coerceIn(0.3, 1.0)
        }

        fun ratedMiles(mode: Int, ratio: Double, pounds: Double = 170.0) =
            ratio * (9.307 - 1.0949 * (mode + 1) - 0.007478 * pounds / 10)
    }

    private val ratio = ratio(capacity, setup.model, pack)
    private fun rated(mode: Int) = ratedMiles(mode, ratio ?: 1.0)
    private fun prior(mode: Int, wheels: Setup) = rate(mode, wheels.factor, ratio ?: 1.0)

    /// Points per mile a pack with this `ratio` gives in `mode`, on wheels and gearing `factor` times stock: Boosted's
    /// formula, with the air the rider pushes at the new cruising speed.
    private fun rate(mode: Int, factor: Double, ratio: Double): Double {
        val cruise = setup.model.topMph(mode) * 0.75 * 0.44704
        fun force(speed: Double) = 0.015 * 88 * 9.81 + 6 + 0.33 * (cruise * speed).pow(2)
        return 100 / ratedMiles(mode, ratio) * force(factor) / force(1.0)
    }

    private data class Sample(
        val date: Long, val mode: Int, val setup: Setup, val miles: Double, val spent: Int,
        val mid: Int, val low: Int, val count: Int = 1
    ) {
        val length = sqrt(3 / miles.coerceIn(1.0, 12.0))
        val rounding = count / 6.0 / spent / spent
        fun pool(other: Sample) = copy(miles = miles + other.miles, spent = spent + other.spent,
            mid = mid + other.mid, low = low + other.low, count = count + other.count)
    }

    private fun samples(history: List<Ride>): List<Sample> {
        val pools = mutableMapOf<Pair<Int, Setup>, Sample>()
        val result = mutableListOf<Sample>()
        for (ride in history.sortedByDescending { it.end }) {
            val wheels = if (ride.setup.sameParts(setup)) setup else ride.setup
            if (!ride.clean || ride.interrupted || ride.seconds <= 0 ||
                wheels.miles(ride.ticks - ride.startTicks) * 3600 / ride.seconds > 45) continue
            for ((index, part) in ride.segments.withIndex()) {
                val next = ride.segments.getOrNull(index + 1)
                val distance = wheels.miles((next?.ticks ?: ride.ticks) - part.ticks)
                val bottom = next?.battery ?: ride.remaining
                val spent = part.battery - bottom
                if (ride.segments.size == 1 && (spent < 0 || distance < 0.2 || (spent >= 10 && distance < 0.5))) continue
                val piece = Sample(ride.end, part.mode, wheels, distance, spent,
                    max(0, min(part.battery, 60) - max(bottom, 30)), max(0, min(part.battery, 30) - bottom))
                val key = part.mode to wheels
                val sample = if (spent >= 10 && distance >= 0.5) piece else {
                    val group = pools[key]?.pool(piece) ?: piece
                    if (group.spent < 10) {
                        pools[key] = group
                        continue
                    }
                    pools.remove(key)
                    group
                }
                if (sample.miles * 100 / sample.spent in 1.0..25.0) result += sample
            }
        }
        // A mode this board doesn't have can't teach the ones it does.
        return result.filter { it.mode < slots }.sortedBy { it.date }
    }

    private val rows = samples(history)
    private val setups = (listOf(setup) + rows.map { it.setup }).distinct()
    // Shared offset, five correlated modes, setups, then mid and low battery bands.
    private val mid = 6 + setups.size
    private val low = mid + 1
    private val size = low + 1
    private val mean = DoubleArray(size)
    private val covariance = Array(size) { DoubleArray(size) }
    private var scatter = 0.12

    private fun weights(mode: Int, wheels: Setup, middle: Double, lower: Double) = DoubleArray(size).apply {
        this[0] = 1.0
        this[mode + 1] = 1.0
        this[6 + setups.indexOf(wheels)] = 1.0
        this[mid] = middle
        this[low] = lower
    }

    private fun dot(a: DoubleArray, b: DoubleArray) = a.indices.sumOf { a[it] * b[it] }
    private fun product(h: DoubleArray) = DoubleArray(size) { dot(covariance[it], h) }
    private fun reset() {
        mean.fill(0.0)
        covariance.forEach { it.fill(0.0) }
        covariance[0][0] = 0.15.pow(2)
        for (i in 1..5) for (j in 1..5) covariance[i][j] = 0.12.pow(2) * 0.6.pow(abs(i - j))
        for (i in 6 until mid) covariance[i][i] = 0.1.pow(2)
        for (i in mid..low) covariance[i][i] = 0.05.pow(2)
    }

    private fun age(elapsed: Long) {
        val months = max(0L, elapsed) / 2592000000.0
        for (i in 0 until mid) covariance[i][i] += months * if (i == 0) 0.0004 else 0.0001
    }

    private fun median(values: List<Double>): Double {
        val sorted = values.sorted()
        return (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2
    }

    init {
        reset()
        if (rows.isNotEmpty()) fit()
    }

    private fun fit() {
        val inputs = rows.map { weights(it.mode, it.setup, it.mid.toDouble() / it.spent, it.low.toDouble() / it.spent) }
        val outputs = rows.map { ln(it.spent / it.miles) - ln(prior(it.mode, it.setup)) }
        repeat(4) {
            // Reweight against the previous pass before replaying observations oldest first.
            val errors = rows.indices.map { outputs[it] - dot(mean, inputs[it]) }
            val center = median(errors)
            val residuals = errors.map { it - center }
            val robust = 1.4826 * median(rows.mapIndexed { i, row ->
                sqrt(max(0.0, residuals[i].pow(2) - row.rounding) / row.length)
            })
            scatter = sqrt((2 * 0.12.pow(2) + rows.size * robust.pow(2)) / (2 + rows.size)).coerceIn(0.04, 0.35)
            reset()
            var last = rows.first().date
            for ((i, row) in rows.withIndex()) {
                age(row.date - last)
                last = row.date
                val noise = scatter * scatter * row.length + row.rounding
                val outlier = max(1.0, abs(residuals[i]) / sqrt(noise) / 1.5)
                val gain = product(inputs[i])
                val total = noise * outlier + dot(inputs[i], gain)
                val innovation = outputs[i] - dot(mean, inputs[i])
                for (j in mean.indices) {
                    val scale = gain[j] / total
                    mean[j] += scale * innovation
                    for (k in mean.indices) covariance[j][k] -= scale * gain[k]
                }
            }
        }
        now?.let { age(it - rows.last().date) }
    }

    /// How much of a new pack's range this pack still gives, with the steps from a new pack's miles in `mode` to
    /// today's. Null when the pack isn't known. Health is measured against a new pack, so the capacity count plays
    /// no part in what new means. No ride here has a temperature, so a cold ride can't be told from wear and the
    /// band is a little wider than the iPhone's. `kilograms` is the rider's weight if they gave it.
    fun wear(mode: Int, kilograms: Double? = null): HealthReport? {
        val fitted = pack ?: capacity?.takeIf { it in 1_500_000L..8_000_000L }?.let { if (it >= 3_000_000) 2 else 1 }
        val fresh = setup.model.rated(fitted)?.div(7) ?: return null
        if (slots <= 0) return null
        val anchor = mode.coerceIn(0, slots - 1)
        fun day(time: Long) = time / 86400000.0
        val readings = rows.map {
            BatteryHealth.Reading(ln(it.spent / it.miles) - ln(rate(it.mode, it.setup.factor, fresh)),
                0.12.pow(2) * it.length + it.rounding, day(it.date), it.spent)
        }
        val today = day(now ?: rows.lastOrNull()?.date ?: 0L)
        // Boosted rated the extended pack at 12 miles on its older boards and 14 on later ones with the same cells.
        val doubt = hypot(if (fitted == 2 && fresh < 2) 0.08 else 0.0, if (rows.isEmpty()) 0.0 else 0.04)
        val rider = BatteryHealth.weight(kilograms)
        val health = BatteryHealth.of(readings, today, doubt, rider)
        val stock = 100 / rate(anchor, 1.0, fresh)
        val steps = mutableListOf(HealthStep(HealthStep.Kind.New, stock, 0.0))
        var miles = stock
        val wheels = 100 / rate(anchor, setup.factor, fresh)
        if (abs(wheels / stock - 1) >= 0.005) {
            miles = wheels
            steps += HealthStep(HealthStep.Kind.Wheels, miles, wheels / stock - 1)
        }
        health.value?.let { value ->
            // Above a new pack's range the extra is the rider's doing, never the battery's.
            val riding = exp(-health.level) / value
            miles *= riding
            steps += HealthStep(HealthStep.Kind.Riding, miles, riding - 1)
            miles *= value
            steps += HealthStep(HealthStep.Kind.Battery, miles, value - 1)
        }
        val counted = rows.filter { today - day(it.date) in 0.0..BatteryHealth.OLDEST }.takeLast(health.readings).sumOf { it.count }
        return HealthReport(health, steps, anchor, counted, rider)
    }

    fun estimate(mode: Int, charge: Int, reserve: Int): Estimate {
        val top = charge.coerceIn(0, 100)
        val bottom = reserve.coerceIn(0, top)
        val usable = (top - bottom).toDouble()
        val typical = weights(mode, setup, 0.3, 0.3)
        val rate = prior(mode, setup) * exp(dot(mean, typical))
        val band = if (usable == 0.0) 0.0 else
            (max(0, min(top, 60) - max(bottom, 30)) / usable - 0.3) * mean[mid] +
                (max(0, min(top, 30) - bottom) / usable - 0.3) * mean[low]
        val miles = usable / (rate * exp(band))
        val variance = dot(typical, product(typical)) + scatter.pow(2) * sqrt(3 / miles.coerceIn(1.0, 12.0)) +
            (0.1 * max(0, 20 - top) / 20).pow(2)
        val edge = exp(1.28 * sqrt(variance))
        return Estimate(miles, miles / edge, miles * edge, ratio?.let { rated(mode) }, rows.sumOf { it.count })
    }
}
