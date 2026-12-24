package app.coastal.android

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import app.coastal.core.*

/// The charge, with a mark at the reserve.
@Composable
fun ChargeBar(battery: Int?, reserve: Int, color: Color = charge) = Canvas(
    Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(raised)) {
    if (battery == null) return@Canvas
    drawRect(color, size = size.copy(width = size.width * battery / 100f))
    val x = size.width * reserve / 100f
    drawLine(ink, Offset(x, 0f), Offset(x, size.height), 2.dp.toPx())
}

/// As large as the width allows. It always leaves room for three digits and a decimal, so it never changes size mid-ride.
@Composable
private fun Speed(speed: Double?, metric: Boolean?, room: Dp) = BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val size = remember(maxWidth, room, density) {
        val sample = measurer.measure("888.8", lead.copy(fontSize = with(density) { 100.dp.toSp() }), maxLines = 1).size.width
        val widest = with(density) { maxWidth.toPx() } * 98f / sample
        with(density) { minOf(widest, room.value).dp.toSp() }
    }
    // Digits have nothing below their line, so the unit moves up into that space. Large words need more of it.
    val tuck = with(density) { (size * if (largeText) 0.05f else 0.14f).toDp() }
    Column(Modifier.semantics(mergeDescendants = true) { contentDescription = "Speed" },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(-tuck)) {
        Text(speed?.let { number(it, metric) } ?: "—",
            if (speed == null) Modifier.semantics { contentDescription = "Unavailable" } else Modifier,
            style = lead.copy(fontSize = size, lineHeight = 1.em), color = if (speed == null) quiet else ink, maxLines = 1, softWrap = false)
        Text(if (metric(metric)) "km/h" else "mph", style = title, color = quiet)
    }
}

@Composable
private fun Told(shown: String, spoken: String) = Text(shown, Modifier.clearAndSetSemantics { contentDescription = spoken }, style = title)

/// Charge and range in one strip. A gap in readings empties it, and nothing moves.
@Composable
private fun Strip(battery: Int?, reserve: Int, estimate: Estimate?, metric: Boolean?) {
    val range = estimate?.let { formatDistance(it.shown, metric) }
    val figures = @Composable {
        Told(battery?.let { "$it%" } ?: "—", "Charge, ${battery?.let { "$it%" } ?: "unavailable"}")
        Told(range?.let { "≈$it left" } ?: "—", "Estimated range, ${range ?: "unavailable"}")
    }
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (largeText) figures() else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) { figures() }
        ChargeBar(battery, reserve)
    }
}

/// The screen during a ride. The speed is what it's for, and everything else steps back.
@Composable
fun RideView(name: String, status: String, color: Color, speed: Double?, ride: Ride, metric: Boolean?, mode: Int?, lights: String?,
             battery: Int?, reserve: Int, estimate: Estimate?, notice: @Composable () -> Unit = {},
             actions: @Composable ColumnScope.() -> Unit) {
    val header = @Composable {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Heading(name)
            Text(status, live, style = label, color = color, textAlign = TextAlign.Center)
        }
    }
    val hero = @Composable { room: Dp ->
        Column(Modifier.padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Speed(speed, metric, room)
            Text("${formatDistance(ride.miles, metric)}  ·  ${elapsed(ride.seconds)}", style = title, textAlign = TextAlign.Center)
        }
    }
    val foot = @Composable {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Strip(battery, reserve, estimate, metric)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                // TalkBack says a new mode, since the remote changes it mid-ride.
                Text(mode?.let { "${modes[it]} mode" } ?: "Mode —", live.semantics { if (mode == null) contentDescription = "Ride mode unavailable" },
                    style = label, color = quiet)
                if (lights != null) {
                    Text("·", Modifier.clearAndSetSemantics {}, style = label, color = quiet)
                    Label("Beams ${lights.lowercase()}")
                }
            }
            notice()
        }
    }
    val scroll = Modifier.verticalScroll(rememberScrollState())
    if (windowWidth > windowHeight) Row(Modifier.fillMaxSize()) {
        BoxWithConstraints(Modifier.weight(1.2f).fillMaxHeight()) {
            val room = maxHeight * if (largeText) 0.4f else 0.55f
            Column(scroll.heightIn(min = maxHeight).padding(horizontal = 20.dp), verticalArrangement = Arrangement.Center) {
                hero(room)
            }
        }
        Column(Modifier.weight(1f)) {
            BoxWithConstraints(Modifier.weight(1f)) {
                Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(horizontal = 20.dp, vertical = 16.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween) {
                    header()
                    foot()
                }
            }
            Footer(content = actions)
        }
    } else Column(Modifier.fillMaxSize()) {
        BoxWithConstraints(Modifier.weight(1f)) {
            val room = maxHeight * 0.45f
            Column(scroll.heightIn(min = maxHeight).padding(horizontal = 20.dp, vertical = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.SpaceBetween) {
                header()
                hero(room)
                foot()
            }
        }
        Footer(content = actions)
    }
}
