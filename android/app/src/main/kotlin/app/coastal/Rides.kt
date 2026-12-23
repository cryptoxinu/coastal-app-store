package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import app.coastal.board.*
import app.coastal.core.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import java.text.DateFormat
import java.util.Date
import kotlin.math.cos

private fun date(ride: Ride) = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(ride.start))

@Composable
private fun Route(points: List<Point>) {
    if (points.size < 2) {
        Label("No route recorded")
        return
    }
    Text("Route", style = heading)
    val projected = remember(points) {
        val scale = cos(Math.toRadians(points.first().latitude))
        val min = points.minOf { it.longitude }
        val top = points.maxOf { it.latitude }
        points.map { Offset(((it.longitude - min) * scale).toFloat(), (top - it.latitude).toFloat()) }
    }
    Canvas(Modifier.fillMaxWidth().height(156.dp).background(road, RoundedCornerShape(16.dp))
        .semantics { contentDescription = "Recorded route, ${points.size} locations" }.padding(16.dp)) {
        val width = projected.maxOf { it.x }.coerceAtLeast(1e-8f)
        val height = projected.maxOf { it.y }.coerceAtLeast(1e-8f)
        val scale = minOf(size.width / width, size.height / height)
        val origin = center - Offset(width, height) * (scale / 2)
        fun location(index: Int) = origin + projected[index] * scale
        for (i in 1..points.lastIndex) {
            if (points[i].segment == points[i - 1].segment)
                drawLine(ember, location(i - 1), location(i), 4.dp.toPx(), StrokeCap.Round)
        }
        drawCircle(ink, 5.dp.toPx(), location(0))
        drawCircle(ember, 6.dp.toPx(), location(points.lastIndex))
        drawCircle(road, 3.dp.toPx(), location(points.lastIndex))
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(10.dp).background(ink, CircleShape))
        Label("Start")
        Spacer(Modifier.width(8.dp))
        Box(Modifier.size(12.dp).border(3.dp, ember, CircleShape))
        Label("End")
    }
}

@Composable
private fun RideSummary(ride: Ride, metric: Boolean?, points: List<Point>, latest: Boolean) {
    Route(points)
    Label(date(ride) + if (ride.board == DEMO) " · Demo" else "")
    Text(formatDistance(ride.miles, metric), style = if (latest && !largeText && ride.miles < 10 &&
        windowWidth >= 390.dp) lead else title)
    Text("${elapsed(ride.seconds)}  ·  ${ride.setup.model.label}", style = heading)
    if (ride.interrupted) Label("Partial ride · Readings were interrupted", caution)
}

@Composable
fun Rides(rides: List<Ride>, metric: Boolean?, route: @Composable (String) -> List<Point>, open: (Ride) -> Unit,
          board: () -> Unit) {
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp)) {
        item { Text("Rides", style = title) }
        if (rides.isEmpty()) item {
            Panel {
                Text("No rides yet", style = heading)
                Text("Start a ride from Board to keep your distance, time and peak speed.", color = quiet)
                Action("Go to Board", true, click = board)
            }
        }
        items(rides, key = { it.id }) { ride ->
            Panel(Modifier.clip(RoundedCornerShape(22.dp)).semantics { contentDescription = "Ride details" }
                .clickable(role = Role.Button, onClickLabel = "Open ride") { open(ride) }) {
                RideSummary(ride, metric, route(ride.id), ride == rides.first())
            }
        }
    }
}

@Composable
fun RideDetail(ride: Ride, metric: Boolean?, points: List<Point>, share: () -> Unit, delete: () -> Unit) {
    var confirm by remember { mutableStateOf(false) }
    Page {
        Panel {
            RideSummary(ride, metric, points, true)
            HorizontalDivider(color = line)
            Detail("Peak speed", if (ride.peak > 0) number(ride.peak, metric) + if (metric(metric)) " km/h" else " mph" else "—")
            Detail("Charge", "${ride.initial}% → ${ride.remaining}%")
            Label("Setup")
            Text("${ride.setupName ?: if (ride.setup.parts == null) "Stock" else "Custom"} · ${ride.setup.fitted.detail}", style = heading)
            ride.wheelColor?.let { Detail("Wheel color", it) }
            Detail("Ride mode", ride.segments.joinToString(" → ") { modes[it.mode] }.ifEmpty { "Unknown" })
        }
        if (points.size >= 2) Action("Share GPX", true, click = share)
        Action("Delete ride", danger = true) { confirm = true }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("Delete this ride?") },
        text = { Text("The ride and its route will be removed from this phone.") },
        confirmButton = { TextButton(onClick = delete) { Text("Delete", color = stop) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Keep ride", color = ink) } })
}
