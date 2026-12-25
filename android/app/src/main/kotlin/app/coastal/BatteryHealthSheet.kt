package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import app.coastal.core.*
import kotlin.math.abs
import kotlin.math.roundToInt

/// Why the band is wide. Shown until a step is tapped.
const val HEALTH_WIDE = "Weight and hills look like wear, so the range is wide."

private fun whole(share: Double) = (share * 100).roundToInt()

/// "≈78%", or "Not yet" before there are enough rides.
fun healthFigure(health: BatteryHealth) = health.value?.let { "≈${whole(it)}%" } ?: "Not yet"

/// "Likely 62 to 98%", the range eight packs in ten should fall in. Null when both ends round to the same number.
fun healthBand(health: BatteryHealth) =
    if (health.value != null && whole(health.low) < whole(health.high)) "Likely ${whole(health.low)} to ${whole(health.high)}%" else null

/// "Needs 2 more rides that use 10% or more."
fun healthNeeds(health: BatteryHealth) =
    "Needs ${health.needs} more ride${if (health.needs == 1) " that uses" else "s that use"} 10% or more."

/// "−18%", "+3%" or "0%".
fun healthChange(change: Double) = whole(change).let { if (it == 0) "0%" else (if (it > 0) "+" else "−") + "${abs(it)}%" }

fun healthStepName(kind: HealthStep.Kind) = when (kind) {
    HealthStep.Kind.New -> "New pack"
    HealthStep.Kind.Wheels -> "Your wheels"
    HealthStep.Kind.Riding -> "Riding and hills"
    HealthStep.Kind.Battery -> "Battery"
}

/// One short sentence for a tapped step. `ahead` is a rider who gets more than a new pack's figure.
fun healthSentence(kind: HealthStep.Kind, mode: String, ahead: Boolean = false) = when (kind) {
    HealthStep.Kind.New -> "Boosted’s figure for a new pack in $mode."
    HealthStep.Kind.Wheels -> "Your wheels and pulley change how far a charge goes."
    HealthStep.Kind.Riding -> if (ahead) "Your rides go further than a typical rider’s." else "Coastal assumes a typical rider’s weight, stops and hills."
    HealthStep.Kind.Battery -> "What is left after the rest is put down to the battery."
}

/// "−18% · 11.0 mi", or just the miles for a new pack.
fun healthStepValue(step: HealthStep, metric: Boolean?) =
    (if (step.kind == HealthStep.Kind.New) "" else healthChange(step.change) + " · ") + formatDistance(step.miles, metric)

/// The line on Board. A tap opens how the estimate is worked out.
@Composable
fun HealthRow(report: HealthReport, metric: Boolean?) {
    var open by remember { mutableStateOf(false) }
    Item("Battery health", healthFigure(report.health)) { open = true }
    if (open) HealthSheet(report, metric) { open = false }
}

/// The estimate, its band, and the steps from a new pack's miles down to today's. A tap on a step says what it is.
@Composable
fun HealthSheet(report: HealthReport, metric: Boolean?, close: () -> Unit) {
    AlertDialog(onDismissRequest = close, title = { Heading("Battery health") },
        text = { Column(Modifier.verticalScroll(rememberScrollState())) { HealthSteps(report, metric) } },
        confirmButton = { TextButton(close) { Text("Done", style = heading, color = ink) } })
}

@Composable
fun HealthSteps(report: HealthReport, metric: Boolean?) {
    var chosen by remember { mutableStateOf<HealthStep.Kind?>(null) }
    val health = report.health
    val most = report.steps.maxOf { it.miles }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (health.value == null) Text(healthNeeds(health), style = body, color = quiet)
        else Column(Modifier.semantics(mergeDescendants = true) {}) {
            Label("Estimated from your rides")
            Text(healthFigure(health), style = title, color = ink)
            healthBand(health)?.let { Text(it, style = body, color = quiet) }
        }
        report.steps.forEachIndexed { index, step ->
            val before = if (index > 0) report.steps[index - 1].miles else step.miles
            val sentence = healthSentence(step.kind, modes.getOrElse(report.mode) { "this mode" }, health.value == 1.0)
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                .background(if (chosen == step.kind) raised else Color.Transparent)
                .clickable(role = Role.Button, onClickLabel = sentence) { chosen = if (chosen == step.kind) null else step.kind }
                .heightIn(min = 48.dp).padding(vertical = 6.dp, horizontal = 4.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (largeText) {
                    Text(healthStepName(step.kind), style = body, color = ink)
                    Text(healthStepValue(step, metric), style = body, color = quiet)
                } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(healthStepName(step.kind), Modifier.weight(1f), style = body, color = ink)
                    Text(healthStepValue(step, metric), style = body, color = quiet)
                }
                // The faint part is what the step took.
                Box(Modifier.fillMaxWidth().height(8.dp)) {
                    Box(Modifier.fillMaxWidth((maxOf(before, step.miles) / most).toFloat().coerceIn(0.02f, 1f)).fillMaxHeight()
                        .background(line, CircleShape))
                    Box(Modifier.fillMaxWidth((step.miles / most).toFloat().coerceIn(0.02f, 1f)).fillMaxHeight()
                        .background(if (step.kind == HealthStep.Kind.Battery) charge else quiet, CircleShape))
                }
            }
        }
        val words = chosen?.let { healthSentence(it, modes.getOrElse(report.mode) { "this mode" }, health.value == 1.0) }
            ?: HEALTH_WIDE.takeIf { health.value != null }
        if (words != null) Text(words, live, style = label, color = quiet)
        if (report.rides > 0) Label("Rides counted: ${report.rides}")
    }
}
