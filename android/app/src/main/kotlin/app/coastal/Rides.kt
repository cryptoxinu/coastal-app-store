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
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import java.text.DateFormat
import java.util.Date
import kotlin.math.cos

private fun date(ride: Ride) = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(ride.start))

/// A thumbnail in a row, the latest ride's map, or the whole route with its ends named.
private enum class Drawn { Thumb, Lead, Detail }

@Composable
private fun Route(points: List<Point>, drawn: Drawn) {
    val compact = drawn == Drawn.Thumb
    if (points.size < 2) return
    val projected = remember(points) {
        val scale = cos(Math.toRadians(points.first().latitude))
        val min = points.minOf { it.longitude }
        val top = points.maxOf { it.latitude }
        points.map { Offset(((it.longitude - min) * scale).toFloat(), (top - it.latitude).toFloat()) }
    }
    val bounds = if (compact) Modifier.size(if (windowWidth < 360.dp || largeText) 64.dp else 72.dp)
        else Modifier.fillMaxWidth().height(if (drawn == Drawn.Detail) 208.dp else 156.dp)
    Canvas(bounds.background(surface, RoundedCornerShape(if (compact) 16.dp else 22.dp))
        // In a list the row already says which ride it is.
        .then(if (drawn != Drawn.Detail) Modifier else Modifier.semantics { contentDescription = "Recorded route, ${points.size} locations" }).padding(if (compact) 12.dp else 20.dp)) {
        val width = projected.maxOf { it.x }.coerceAtLeast(1e-8f)
        val height = projected.maxOf { it.y }.coerceAtLeast(1e-8f)
        val scale = minOf(size.width / width, size.height / height)
        val origin = center - Offset(width, height) * (scale / 2)
        fun location(index: Int) = origin + projected[index] * scale
        for (i in 1..points.lastIndex) {
            if (points[i].segment == points[i - 1].segment)
                drawLine(ember, location(i - 1), location(i), (if (compact) 2.dp else 4.dp).toPx(), StrokeCap.Round)
        }
        if (!compact) {
            drawCircle(ink, 5.dp.toPx(), location(0))
            drawCircle(ember, 6.dp.toPx(), location(points.lastIndex))
            drawCircle(surface, 3.dp.toPx(), location(points.lastIndex))
        }
    }
    if (drawn != Drawn.Detail) return
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(10.dp).background(ink, CircleShape))
        Label("Start")
        Spacer(Modifier.width(8.dp))
        Box(Modifier.size(12.dp).border(3.dp, ember, CircleShape))
        Label("End")
    }
}

@Composable
private fun RideSummary(ride: Ride, metric: Boolean?, leads: Boolean = false) {
    Column {
        Text(formatDistance(ride.miles, metric), style = if (!leads) heading else if (!largeText && ride.miles < 10 &&
            windowWidth >= 390.dp) lead else title)
        Text("${elapsed(ride.seconds)}  ·  ${ride.setup.model.label}", style = if (leads) heading else label,
            color = if (leads) ink else quiet)
        Label(date(ride) + if (ride.board == DEMO) " · Demo" else "")
        if (ride.interrupted) Label("Partial ride · Readings were interrupted", caution)
    }
}

@Composable
fun Rides(rides: List<Ride>, metric: Boolean?, route: @Composable (String) -> List<Point>, open: (Ride) -> Unit,
          board: () -> Unit) {
    if (rides.isEmpty()) {
        Column(Modifier.fillMaxSize()) {
            Box(Modifier.weight(1f)) {
                Page {
                    Heading("Rides", title)
                    Text("No rides yet", color = quiet)
                }
            }
            Footer { Action("Go to Board", true, click = board) }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(horizontal = 20.dp, vertical = 16.dp)) {
        item { Heading("Rides", title) }
        itemsIndexed(rides, key = { _, ride -> ride.id }) { index, ride ->
            val points = route(ride.id)
            val tap = Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = "Open ride") { open(ride) }
            if (index == 0) Column(tap.padding(vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Route(points, Drawn.Lead)
                RideSummary(ride, metric, leads = true)
            } else {
                HorizontalDivider(color = line)
                Row(tap.heightIn(min = 72.dp).padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Box(Modifier.weight(1f)) { RideSummary(ride, metric) }
                    Route(points, Drawn.Thumb)
                }
            }
        }
    }
}

@Composable
fun RideDetail(ride: Ride, metric: Boolean?, points: List<Point>, share: () -> Unit, delete: () -> Unit) {
    var confirm by remember { mutableStateOf(false) }
    Page {
        if (points.size < 2) Label("No route recorded")
        else Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { Route(points, Drawn.Detail) }
        RideSummary(ride, metric, leads = true)
        Column {
            Detail("Peak speed", if (ride.peak > 0) number(ride.peak, metric) + if (metric(metric)) " km/h" else " mph" else "—")
            Detail("Charge", "${ride.initial}% → ${ride.remaining}%")
            Detail("Ride mode", ride.segments.joinToString(" → ") { modes[it.mode] }.ifEmpty { "Unknown" })
            Detail("Setup", "${ride.setupName ?: if (ride.setup.parts == null) "Stock" else "Custom"} · ${ride.setup.fitted.detail}")
            ride.wheelColor?.let { Detail("Wheel color", it) }
        }
        if (points.size >= 2) Action("Share route", true, click = share)
        Quiet("Delete ride", danger = true) { confirm = true }
    }
    if (confirm) Confirm("Delete this ride?", "Removes the ride and its route from this phone.", "Delete", "Keep ride",
        { confirm = false }, delete)
}
