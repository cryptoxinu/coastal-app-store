package app.coastal.core

import kotlin.math.*

/// How much of a new pack's range this pack still gives, worked out from the rider's own rides.
/// docs/BATTERY.md gives the reasoning and the simulated riders behind each constant. The iPhone's `BatteryHealth`
/// is the same arithmetic, and both read shared/vectors/health.json.
///
/// `value` is a share of a new pack's range, at most 1, and null while there is too little to go on. `needs` is then
/// the rides of 10% or more still needed. `level` is log(points per mile now ÷ a new pack's). `changed` is the day
/// of a step the estimate restarted from.
data class BatteryHealth(
    val value: Double?, val low: Double, val high: Double, val needs: Int, val level: Double, val readings: Int,
    val changed: Double?
) {
    /// One measured stretch of riding: a ride that used 10 points or more, or shorter rides added together.
    /// `level` is log(points per mile seen ÷ points per mile a new pack gives in that mode on those wheels), `noise`
    /// its variance, `day` when it ended.
    data class Reading(val level: Double, val noise: Double, val day: Double, val spent: Int)

    private class Split(val index: Int, val cost: Double, val jump: Double, val error: Double)

    companion object {
        /// Days. A year always stays in view, so a season can't read as wear.
        private const val HALF_LIFE = 365.0
        /// Days. Older readings are dropped.
        const val OLDEST = 730.0
        private const val MOST = 120
        /// A step this many standard errors high, and at least this large (log), restarts the estimate from the step.
        private const val STEP_SCORE = 4.0
        private const val STEP_SIZE = 0.18
        /// Readings needed on each side of a step.
        private const val STEP_READINGS = 3
        private const val MINIMUM_READINGS = 3
        private const val MINIMUM_POINTS = 40
        /// How much more per mile riders use than Boosted's figure (log), and how much they differ. Weight, stops
        /// and hills look exactly like wear, so this spread is most of the band.
        private const val DEMAND = 0.20
        private const val DEMAND_SPREAD = 0.27
        /// The same two once the rider has given their weight, for a rider of `USUAL_KILOGRAMS`. Clothes and a bag
        /// are inside them: they were fitted on body weight.
        private const val WEIGHED_DEMAND = 0.19
        private const val WEIGHED_SPREAD = 0.23
        /// How much of the energy follows the weight of rider and board (log per log).
        private const val WEIGHT_SHARE = 0.70
        const val USUAL_KILOGRAMS = 82.0
        private const val BOARD_KILOGRAMS = 8.0
        /// Weights a rider can give. Anything else counts as not given.
        val KILOGRAMS = 30.0..180.0
        /// What the method itself can be off by: the formula per mode, the gauge's shape, the odometer.
        private const val METHOD_DOUBT = 0.05
        /// A pack nobody rode may have lost this much a year (log).
        private const val DRIFT = 0.03
        /// Eight packs in ten fall inside the band.
        private const val Z = 1.2816

        private fun recent(readings: List<Reading>, now: Double) =
            readings.filter { now - it.day in 0.0..OLDEST && it.noise > 0 }.takeLast(MOST)

        /// The first value at which half the weight is reached.
        private fun middle(values: List<Pair<Double, Double>>): Double {
            val sorted = values.sortedBy { it.first }
            val half = sorted.sumOf { it.second } / 2
            var run = 0.0
            for ((value, weight) in sorted) {
                run += weight
                if (run >= half) return value
            }
            return sorted.last().first
        }

        /// The weight if it is one a rider can give, else null.
        fun weight(kilograms: Double?) = kilograms?.takeIf { it in KILOGRAMS }

        /// `readings` are oldest first. `doubt` is extra spread the caller knows of: an uncertain new-pack figure,
        /// rides with no temperature. `kilograms` is the rider's weight if they gave it: a heavier rider uses more
        /// a mile, so less of the gap to a new pack is the battery's.
        fun of(readings: List<Reading>, now: Double, doubt: Double = 0.0, kilograms: Double? = null): BatteryHealth {
            val recent = recent(readings, now)
            val start = step(recent)
            val used = recent.drop(start)
            val points = used.sumOf { it.spent }
            val changed = if (start > 0) recent[start].day else null
            if (used.size < MINIMUM_READINGS || points < MINIMUM_POINTS) {
                val needs = maxOf(1, MINIMUM_READINGS - used.size, ceil((MINIMUM_POINTS - points) / 10.0).toInt())
                return BatteryHealth(null, 0.0, 0.0, needs, 0.0, used.size, changed)
            }
            // The middle reading, newer and surer ones counting more. A median, so a wild ride moves it no further
            // than an ordinary one would.
            val weights = used.map { 0.5.pow(max(0.0, now - it.day) / HALF_LIFE) / it.noise }
            val total = weights.sum()
            val age = used.indices.sumOf { weights[it] * max(0.0, now - used[it].day) } / total
            val middle = middle(used.indices.map { used[it].level to weights[it] })
            val rider = weight(kilograms)
            val demand = if (rider == null) DEMAND
                else WEIGHED_DEMAND + WEIGHT_SHARE * ln((rider + BOARD_KILOGRAMS) / (USUAL_KILOGRAMS + BOARD_KILOGRAMS))
            val differ = if (rider == null) DEMAND_SPREAD else WEIGHED_SPREAD
            val mean = demand - middle
            val spread = sqrt(1 / total + differ.pow(2) + METHOD_DOUBT.pow(2) + doubt.pow(2) + (DRIFT * age / 365).pow(2))
            val health = min(1.0, exp(mean))
            return BatteryHealth(health, min(health, exp(mean - Z * spread)), min(1.0, exp(mean + Z * spread)), 0, middle,
                used.size, changed)
        }

        /// Where the newest lasting step begins, or 0. A new pack, a failed cell group and a changed wheel setting
        /// all look like this: every reading after it sits at a new level. The split is the one that leaves both
        /// sides closest to their own middles. It counts only if the jump is large and far beyond what the readings'
        /// noise allows, and each side has readings of its own: two odd rides in a row are not a change.
        fun step(readings: List<Reading>): Int {
            var start = 0
            repeat(3) {
                val rest = readings.drop(start)
                var best: Split? = null
                for (split in 1 until rest.size) {
                    val left = rest.take(split)
                    val right = rest.drop(split)
                    val before = middle(left.map { it.level to 1 / it.noise })
                    val after = middle(right.map { it.level to 1 / it.noise })
                    val cost = left.sumOf { abs(it.level - before) / it.noise } + right.sumOf { abs(it.level - after) / it.noise }
                    if (cost < (best?.cost ?: Double.POSITIVE_INFINITY)) {
                        best = Split(split, cost, after - before, sqrt(1 / left.sumOf { 1 / it.noise } + 1 / right.sumOf { 1 / it.noise }))
                    }
                }
                val found = best ?: return start
                if (min(found.index, rest.size - found.index) < STEP_READINGS || abs(found.jump) < STEP_SIZE ||
                    abs(found.jump) / found.error < STEP_SCORE) return start
                start += found.index
            }
            return start
        }

        /// Health as it stood after each reading, oldest first, thinned to `most` points: day and value.
        fun trend(readings: List<Reading>, now: Double, doubt: Double = 0.0, most: Int = 12,
                  kilograms: Double? = null): List<Pair<Double, Double>> {
            val recent = recent(readings, now)
            val every = (MINIMUM_READINGS..recent.size).toList()
            val stride = (every.size - 1).toDouble() / max(1, most - 1)
            val ends = if (every.size > most) List(most) { every[(it * stride + 0.5).toInt()] } else every
            return ends.mapNotNull { end ->
                val day = recent[end - 1].day
                of(recent.take(end), day, doubt, kilograms).value?.let { day to it }
            }
        }
    }
}

/// One step from a new pack's miles to today's. `miles` is a full charge after the step, and `change` what the step
/// did: −0.18 is 18% fewer miles.
data class HealthStep(val kind: Kind, val miles: Double, val change: Double) {
    enum class Kind { New, Wheels, Riding, Battery }
}

/// What the battery health sheet shows. `mode` is the mode the steps' miles are for, `rides` the rides behind the
/// estimate, and `kilograms` the rider's weight when they gave one and it was used.
data class HealthReport(
    val health: BatteryHealth, val steps: List<HealthStep>, val mode: Int, val rides: Int, val kilograms: Double? = null
)
