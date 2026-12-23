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
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.style.TextAlign
import kotlin.math.abs

@Composable
fun Welcome(demo: () -> Unit, find: () -> Unit) {
    Page {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Image(painterResource(R.drawable.mark), null, Modifier.size(48.dp))
            Text("Coastal", style = title)
        }
        BoardArt(demoBoard, when { largeText -> 160; windowHeight < 700.dp -> 172; else -> 248 })
        Text("Your board at a glance", style = title)
        Text("Check your Boosted board’s charge, speed and range. Save rides on this phone.", color = quiet)
        Action("Find my board", primary = true, click = find)
        Action("Try the demo", click = demo)
    }
}

@Composable
fun Finder(search: Search, state: BoardState, scan: () -> Unit, connect: (String) -> Unit, pair: () -> Unit) {
    Page {
        Text("Find my board", style = title)
        Panel {
            Text("1   Turn on your board. Leave the remote off.", style = heading)
            Text("2   Press its power button 5 times quickly. Look for a flashing blue light.")
            Text("3   Choose your board and accept the pairing request.")
        }
        Text(if (android.os.Build.VERSION.SDK_INT < 31)
            "Android needs precise location access to scan for nearby boards. Searching doesn’t record a route."
            else "Allow Nearby devices so Coastal can find and read your board.", color = quiet)
        val busy = state.phase in setOf(Phase.Connecting, Phase.Services, Phase.Fields)
        Action(if (search.scanning) "Searching…" else if (busy) "Connecting…" else "Search for 20 seconds",
            primary = true, enabled = !search.scanning && !busy, click = scan)
        search.note?.let { Text(it) }
        state.message?.let { Text(it, color = caution) }
        if (state.phase == Phase.Pairing) {
            Action("Pair in Android", click = pair)
            state.address?.let { Action("Reconnect") { connect(it) } }
        }
        search.results.forEach { result ->
            Panel {
                Text(result.hint.name, style = heading)
                if (result.hint.pairing == true) Label("Pairing signal", charge)
                result.hint.version?.let { Label("Advertised v$it") }
                Action("Connect", enabled = !busy) { connect(result.address) }
            }
        }
    }
}

@Composable
fun Dashboard(
    garage: Garage, state: BoardState, rides: List<Ride>, active: Ride?, paused: Boolean,
    edit: () -> Unit, find: () -> Unit, reconnect: () -> Unit, pair: () -> Unit,
    ride: () -> Unit, restart: () -> Unit
) {
    val profile = garage.board ?: return
    val connected = state.phase in setOf(Phase.Live, Phase.Demo) && state.address == profile.id
    val board = if (connected) state.snapshot else Snapshot()
    val setup = garage.setup
    val metric = garage.metric
    val mode = board.mode
    val battery = board.battery
    val range = remember(setup, rides, profile.id, board.packId, board.capacity, board.pack) {
        setup?.let {
            RangeModel(it, rides.filter { r -> r.board == profile.id && r.packId == board.packId },
                board.capacity, board.pack, System.currentTimeMillis())
        }
    }
    val estimate = if (mode != null && battery != null) range?.estimate(mode, battery, profile.reserve) else null
    val speed = setup?.let { board.stockMph?.times(it.factor)?.let(::abs) }
    val status = when {
        paused -> "Ride paused · Waiting for readings"
        state.phase == Phase.Demo -> "Demo · Simulated readings"
        state.phase == Phase.Live && state.ready -> "Connected"
        state.phase == Phase.Live -> "Connected · Limited readings"
        state.phase in setOf(Phase.Connecting, Phase.Fields, Phase.Services) -> "Connecting…"
        else -> state.message ?: "Disconnected"
    }
    Page {
        Column {
            Text(profile.name, style = title)
            Label(status, if (connected && !paused) charge else caution)
        }
        if (active != null || (speed ?: 0.0) > 0.1) {
            Column {
                Text(speed?.let { number(it, metric) } ?: "—", style = if (largeText) title else lead)
                Label(if (metric(metric)) "Kilometers per hour" else "Miles per hour")
                if (active != null) Text("${formatDistance(active.miles, metric)}  ·  ${elapsed(active.seconds)}", style = heading)
            }
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            BoardArt(profile, when { active != null -> 100; largeText -> 132; else -> 196 })
            if (setup != null) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    garage.kit?.let { Box(Modifier.size(12.dp).background(it.wheel.paint, CircleShape)) }
                    Text("${garage.kit?.name ?: "Stock"} · ${setup.fitted.detail}", style = label,
                        color = quiet, textAlign = TextAlign.Center)
                }
            }
        }
        if (!connected && active == null) {
            if (state.phase == Phase.Pairing) Action("Pair in Android", click = pair)
            if (state.phase != Phase.Changed) Action("Reconnect", primary = true, click = reconnect)
            Action("Find a board", click = find)
        }
        Panel {
            val percent = battery?.let { "$it%" } ?: "—"
            val distance = estimate?.let { formatDistance(it.miles, metric) } ?: "—"
            val chargeLabel = if (board.charging == true) "Charging" else "Charge"
            if (largeText) {
                Label(chargeLabel)
                Text(percent, style = title)
                Label("Estimated range")
                Text(distance, style = title)
            } else {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f)) {
                        Label(chargeLabel)
                        Text(percent, style = if (active == null && windowWidth >= 370.dp &&
                            LocalDensity.current.fontScale <= 1.05f) lead else title)
                    }
                    Column(Modifier.weight(1f)) {
                        Label("Estimated range")
                        Text(distance, style = title)
                    }
                }
            }
            val fill by animateFloatAsState((battery ?: 0) / 100f, tween(300), label = "Charge")
            Canvas(Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(raised)) {
                if (battery != null) drawRect(charge, size = size.copy(width = size.width * fill))
                val x = size.width * profile.reserve / 100f
                drawLine(ink, Offset(x, 0f), Offset(x, size.height), 2.dp.toPx())
            }
            Label("${profile.reserve}% reserve" + when {
                estimate == null -> ""
                estimate.rides > 0 -> " · Based on recorded rides"
                else -> " · Starting estimate"
            })
        }
        if (connected || active != null) {
            val canStart = state.ready && board.charging == false && board.ticks != null && mode != null
            Action(if (active != null) "Finish ride" else "Start ride", primary = true,
                enabled = active != null || canStart, click = ride)
            if (active == null && !canStart) Label(if (board.charging == true) "Unplug the charger first." else "Waiting for complete board readings.")
        }
        Panel {
            if (active == null && (speed ?: 0.0) <= 0.1) {
                Detail("Speed", speed?.let { number(it, metric) + if (metric(metric)) " km/h" else " mph" } ?: "—")
            }
            Detail("Ride mode", mode?.let { modes[it] } ?: "—")
            Detail("Beams", board.lights ?: "—")
            Label("Modes and lights are read-only.")
            HorizontalDivider(color = line)
            val mileage = board.ticks?.let { ticks -> profile.model?.let { profile.mileage?.advance(ticks) ?: Mileage(it, ticks) } }
            Detail("Trip", setup?.let { mileage?.trip(it) }?.let { formatDistance(it, metric) } ?: "—")
            Detail("Odometer", mileage?.let { formatDistance(it.total, metric) } ?: "—")
            if (mileage != null && active == null) Action("Restart trip", click = restart)
        }
        if (active == null) {
            Action("Your board", click = edit)
            if (profile.id == DEMO) Action("Find my board", click = find)
        }
    }
}
