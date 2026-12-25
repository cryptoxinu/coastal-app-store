package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import app.coastal.core.*
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToInt

/// Why the band is wide. Shown until a step is tapped.
const val HEALTH_WIDE = "Extra weight or hills look like wear, so the estimate is wide."
/// The same once the rider's weight is known.
const val HEALTH_WIDE_WEIGHED = "Extra hills or stops look like wear, so the estimate is wide."
private const val POUNDS_PER_KILOGRAM = 2.20462

private fun whole(share: Double) = (share * 100).roundToInt()

/// "≈78%", or "4 more rides" before there are enough.
fun healthFigure(health: BatteryHealth) = health.value?.let { "≈${whole(it)}%" }
    ?: "${health.needs} more ride${if (health.needs == 1) "" else "s"}"

/// "Likely 62 to 98%", the range eight packs in ten should fall in. Null when both ends round to the same number.
fun healthBand(health: BatteryHealth) =
    if (health.value != null && whole(health.low) < whole(health.high)) "Likely ${whole(health.low)} to ${whole(health.high)}%" else null

/// "Needs 2 more rides that use 10% or more."
fun healthNeeds(health: BatteryHealth) =
    "Needs ${health.needs} more ride${if (health.needs == 1) " that uses" else "s that use"} 10% or more."

/// "−18%", "+3%" or "0%".
fun healthChange(change: Double) = whole(change).let { if (it == 0) "0%" else (if (it > 0) "+" else "−") + "${abs(it)}%" }

/// `ahead` is a rider who gets more than a new pack’s figure, so nothing about them is typical.
fun healthStepName(kind: HealthStep.Kind, ahead: Boolean = false) = when (kind) {
    HealthStep.Kind.New -> "New pack"
    HealthStep.Kind.Wheels -> "Your wheels"
    HealthStep.Kind.Riding -> if (ahead) "Your riding" else "Typical riding"
    HealthStep.Kind.Battery -> "Battery"
}

/// One short sentence for a tapped step. `ahead` is a rider who gets more than a new pack's figure, and `weighed`
/// one who gave their weight.
fun healthSentence(kind: HealthStep.Kind, mode: String, ahead: Boolean = false, weighed: Boolean = false) = when (kind) {
    HealthStep.Kind.New -> "Boosted’s figure for a new pack in $mode."
    HealthStep.Kind.Wheels -> "Your wheels and pulley change how far a charge goes."
    HealthStep.Kind.Riding -> when {
        ahead -> "Your rides go further than a typical rider’s."
        weighed -> "Coastal uses your weight and assumes typical stops and hills."
        else -> "Coastal assumes a typical rider’s weight, stops and hills."
    }
    HealthStep.Kind.Battery -> "Any range the rest can’t explain counts as battery wear."
}

/// "−18% · 11.0 mi", or just the miles for a new pack.
fun healthStepValue(step: HealthStep, metric: Boolean?) =
    (if (step.kind == HealthStep.Kind.New) "" else healthChange(step.change) + " · ") + formatDistance(step.miles, metric)

/// "82 kg", "181 lb" or "Not set".
fun healthWeight(kilograms: Double?, choice: Boolean?) = when {
    kilograms == null -> "Not set"
    metric(choice) -> "${kilograms.roundToInt()} kg"
    else -> "${(kilograms * POUNDS_PER_KILOGRAM).roundToInt()} lb"
}

/// One whole kilogram or pound up or down, kept to what a rider can give. The first tap starts from a typical rider.
fun healthWeightStep(kilograms: Double?, up: Boolean, choice: Boolean?): Double {
    val scale = if (metric(choice)) 1.0 else POUNDS_PER_KILOGRAM
    val limits = BatteryHealth.KILOGRAMS
    val shown = ((kilograms ?: BatteryHealth.USUAL_KILOGRAMS) * scale).roundToInt() + if (up) 1 else -1
    return shown.coerceIn(ceil(limits.start * scale).toInt(), floor(limits.endInclusive * scale).toInt()) / scale
}

/// Lets a row's highlight reach past its column on both sides, so its words still line up with the rest.
private fun Modifier.outset(by: Dp) = layout { measurable, constraints ->
    val extra = if (constraints.hasBoundedWidth) by.roundToPx() * 2 else 0
    val placeable = measurable.measure(constraints.copy(maxWidth = constraints.maxWidth + extra))
    layout(placeable.width - extra, placeable.height) { placeable.place(-extra / 2, 0) }
}

/// The line on Board, set like the readings around it. A tap opens how the estimate is worked out.
@Composable
fun HealthRow(report: HealthReport, metric: Boolean?, weigh: (Double?) -> Unit = {}) {
    var open by remember { mutableStateOf(false) }
    val value = healthFigure(report.health)
    val row = Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Show how it is worked out") { open = true }
    if (largeText) Row(row.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) { Label("Battery health"); Figure(value) }
        Icon(painterResource(R.drawable.chevron), null, Modifier.size(16.dp), tint = quiet)
    } else Row(row.heightIn(min = 48.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Label("Battery health")
        Figure(value, Modifier.weight(1f), TextAlign.End)
        Icon(painterResource(R.drawable.chevron), null, Modifier.size(16.dp), tint = quiet)
    }
    if (open) HealthSheet(report, metric, weigh) { open = false }
}

/// The estimate, its band, and the steps from a new pack's miles down to today's. A tap on a step says what it is.
@Composable
fun HealthSheet(report: HealthReport, metric: Boolean?, weigh: (Double?) -> Unit = {}, close: () -> Unit) {
    AlertDialog(onDismissRequest = close, title = { Heading("Battery health") },
        text = { Column(Modifier.verticalScroll(rememberScrollState())) { HealthSteps(report, metric, weigh) } },
        confirmButton = { TextButton(close) { Text("Done", style = heading, color = ink) } })
}

@Composable
fun HealthSteps(report: HealthReport, metric: Boolean?, weigh: (Double?) -> Unit = {}) {
    var chosen by remember { mutableStateOf<HealthStep.Kind?>(null) }
    val health = report.health
    val most = report.steps.maxOf { it.miles }
    val weighed = report.kilograms != null
    val ahead = health.value == 1.0
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (health.value == null) Text(healthNeeds(health), style = body, color = quiet)
        else Column(Modifier.semantics(mergeDescendants = true) {}) {
            Label("Estimated from your rides")
            Text(healthFigure(health), style = title, color = ink)
            // As plain to see as the estimate: one number alone would promise too much.
            healthBand(health)?.let { Text(it, style = heading, color = ink) }
        }
        report.steps.forEachIndexed { index, step ->
            val before = if (index > 0) report.steps[index - 1].miles else step.miles
            val sentence = healthSentence(step.kind, modes.getOrElse(report.mode) { "this mode" }, ahead, weighed)
            Column(Modifier.outset(8.dp).fillMaxWidth().clip(RoundedCornerShape(12.dp))
                .background(if (chosen == step.kind) raised else Color.Transparent)
                .clickable(role = Role.Button, onClickLabel = sentence) { chosen = if (chosen == step.kind) null else step.kind }
                .heightIn(min = 48.dp).padding(vertical = 6.dp, horizontal = 8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (largeText) {
                    Text(healthStepName(step.kind, ahead), style = body, color = ink)
                    Text(healthStepValue(step, metric), style = body, color = quiet)
                } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(healthStepName(step.kind, ahead), Modifier.weight(1f), style = body, color = ink)
                    Text(healthStepValue(step, metric), style = body, color = quiet)
                }
                // The faint part is what the step took. Before an estimate, one full bar would look like a perfect pack.
                if (health.value != null) Box(Modifier.fillMaxWidth().height(8.dp)) {
                    Box(Modifier.fillMaxWidth((maxOf(before, step.miles) / most).toFloat().coerceIn(0.02f, 1f)).fillMaxHeight()
                        .background(line, CircleShape))
                    Box(Modifier.fillMaxWidth((step.miles / most).toFloat().coerceIn(0.02f, 1f)).fillMaxHeight()
                        .background(if (step.kind == HealthStep.Kind.Battery) charge else quiet, CircleShape))
                }
            }
        }
        val words = chosen?.let { healthSentence(it, modes.getOrElse(report.mode) { "this mode" }, ahead, weighed) }
            ?: (if (weighed) HEALTH_WIDE_WEIGHED else HEALTH_WIDE).takeIf { health.value != null }
        if (words != null) Text(words, live, style = label, color = quiet)
        if (report.rides > 0) Label("Rides counted: ${report.rides}")
        WeightRow(report.kilograms, metric, weigh)
    }
}

/// Optional, and kept on this phone. With it the estimate stops charging a heavier rider's extra use to the battery.
@Composable
private fun WeightRow(kilograms: Double?, metric: Boolean?, weigh: (Double?) -> Unit) {
    val words = Modifier.semantics(mergeDescendants = true) {}
    if (largeText) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(words) { Label("Your weight"); Figure(healthWeight(kilograms, metric)) }
        WeightButtons(kilograms, metric, weigh)
    } else Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(words.weight(1f)) { Label("Your weight"); Figure(healthWeight(kilograms, metric)) }
        WeightButtons(kilograms, metric, weigh)
    }
    if (kilograms != null) Quiet("Clear weight") { weigh(null) }
}

@Composable
private fun WeightButtons(kilograms: Double?, metric: Boolean?, weigh: (Double?) -> Unit) {
    val down = healthWeightStep(kilograms, false, metric)
    val up = healthWeightStep(kilograms, true, metric)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        IconButton({ weigh(down) }, Modifier.background(raised, CircleShape), enabled = kilograms == null || down < kilograms) {
            Icon(painterResource(R.drawable.minus), "Decrease weight")
        }
        IconButton({ weigh(up) }, Modifier.background(raised, CircleShape), enabled = kilograms == null || up > kilograms) {
            Icon(painterResource(R.drawable.add), "Increase weight")
        }
    }
}
