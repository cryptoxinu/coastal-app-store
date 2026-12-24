package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import app.coastal.board.*
import app.coastal.core.*
import androidx.compose.ui.graphics.graphicsLayer
import android.content.Intent
import android.provider.Settings
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.style.TextAlign
import java.text.DateFormat
import java.util.Date
import kotlin.math.abs
import kotlinx.coroutines.delay

@Composable
fun Welcome(demo: () -> Unit, find: () -> Unit, declined: Boolean = false,
            settings: () -> Unit = {}) {
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Image(painterResource(R.drawable.mark), null, Modifier.size(36.dp).graphicsLayer { scaleX = 1.55f; scaleY = 1.55f })
                Heading("Coastal", title)
            }
            BoardArt(demoBoard, when { largeText -> 168; windowHeight < 700.dp -> if (declined) 124 else 172; else -> 280 },
                Modifier.clearAndSetSemantics {})
            Heading("Your board at a glance", title)
            Text("Check your Boosted board’s charge, speed and range. Save rides on this phone.", color = quiet)
        }
        Footer {
            if (declined) Label("Review terms to connect a board and record rides.")
            Action("Connect a board", primary = true, click = find)
            Action("Try the demo", click = demo)
            Action("Settings and privacy", click = settings)
        }
    }
}

@Composable
private fun SettingsButton(location: Boolean) {
    val context = LocalContext.current
    Action(if (location) "Location settings" else "Bluetooth settings") {
        val intent = Intent(if (location) Settings.ACTION_LOCATION_SOURCE_SETTINGS else Settings.ACTION_BLUETOOTH_SETTINGS)
        if (intent.resolveActivity(context.packageManager) != null) context.startActivity(intent)
        else context.startActivity(Intent(Settings.ACTION_SETTINGS))
    }
}

@Composable
private fun Pairing(state: BoardState, pair: () -> Unit) {
    if (state.forgetPairing) SettingsButton(false) else Action("Pair in Android", click = pair)
}

val pairingSteps = listOf(
    "Turn on your board. Leave the remote off.",
    "Press the board's power button 5 times quickly. The light flashes blue."
)

@Composable
fun Finder(search: Search, state: BoardState, scan: () -> Unit, connect: (String) -> Unit, pair: () -> Unit,
           saved: List<Profile> = emptyList()) {
    val busy = state.phase in setOf(Phase.Connecting, Phase.Services, Phase.Fields)
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            Page {
                Panel {
                    (pairingSteps + "Tap Search, then pick your board.").forEachIndexed { i, step ->
                        Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text((i + 1).toString(), style = heading, color = quiet)
                            Text(step, style = if (i == 0) heading else body)
                        }
                    }
                }
                Text(if (android.os.Build.VERSION.SDK_INT < 31)
                    "Android needs precise location access to scan for nearby boards. Searching doesn’t record a route."
                    else "Allow Nearby devices so Coastal can find and read your board.", color = quiet)
                search.note?.let { Text(it, live) }
                if (search.locationOff) SettingsButton(true)
                state.message?.let { Text(it, live, color = caution) }
                if (state.phase == Phase.Pairing) {
                    Pairing(state, pair)
                    state.address?.let { Action("Reconnect") { connect(it) } }
                }
                if (search.results.isNotEmpty()) Label("Not sure? Move away from other boards and scan again.")
                search.results.forEachIndexed { index, result ->
                    val known = saved.find { it.id == result.address }
                    val twins = search.results.count { it.hint.name == result.hint.name } > 1
                    val title = result.hint.name + if (twins) " · ${index + 1}" else ""
                    Panel {
                        Text(title, style = heading)
                        if (known != null) Label("Saved · ${known.name}", charge)
                        if (result.hint.pairing == true) Label("Pairing signal", charge)
                        if (result.unsupported != null) Label(requireNotNull(result.unsupported), caution)
                        else Action("Connect", enabled = !busy, spoken = "Connect to $title") { connect(result.address) }
                    }
                }
            }
        }
        Footer {
            Action(if (search.scanning) "Searching…" else if (busy) "Connecting…" else if (search.results.isNotEmpty()) "Scan again" else "Search",
                primary = true, enabled = !search.scanning && !busy, click = scan)
        }
    }
}

/// TalkBack says this text again whenever it changes.
private val live = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
private val together = Modifier.semantics(mergeDescendants = true) {}

@Composable
private fun ChargeCard(battery: Int, reserve: Int, charging: Boolean, estimate: Estimate?, metric: Boolean?, riding: Boolean, last: LastReading?) {
    Panel {
        val percent = "$battery%"
        val distance = estimate?.let { formatDistance(it.miles, metric) } ?: "Waiting for mode"
        val chargeLabel = if (last != null) "Last charge" else if (charging) "Charging" else "Charge"
        val rangeLabel = if (last != null) "Last range" else "Estimated range"
        val valueColor = if (last != null) quiet else ink
        if (last != null) Label("Last seen " + DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(last.at)))
        if (largeText) {
            Column(together, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Label(chargeLabel)
                Text(percent, color = valueColor, style = title)
            }
            Column(together, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Label(rangeLabel)
                Text(distance, color = valueColor, style = if (estimate == null) heading else title)
            }
        } else {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(together.weight(1f)) {
                    Label(chargeLabel)
                    Text(percent, color = valueColor, style = if (!riding && windowWidth >= 370.dp && LocalDensity.current.fontScale <= 1.05f) lead else title)
                }
                Column(together.weight(1f)) {
                    Label(rangeLabel)
                    Text(distance, color = valueColor, style = if (estimate == null) heading else title)
                }
            }
        }
        val fill by animateFloatAsState(battery / 100f, tween(300), label = "Charge")
        Canvas(Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(raised)) {
            drawRect(if (last != null) quiet else charge, size = size.copy(width = size.width * fill))
            val x = size.width * reserve / 100f
            drawLine(ink, Offset(x, 0f), Offset(x, size.height), 2.dp.toPx())
        }
        if (charging) Label("Charge the remote too.")
        val margin = if (reserve == 0) "No reserve." else "Keeps $reserve% in reserve."
        Label(when {
            estimate == null || last != null -> margin
            estimate.rides > 0 -> "$margin Based on recorded rides."
            else -> "$margin The estimate improves as you ride."
        })
    }
}

@Composable
private fun MileageRow(profile: Profile, board: Snapshot, setup: Setup, metric: Boolean?, locked: Boolean, restart: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val mileage = board.ticks?.let { profile.mileage?.advance(it) ?: Mileage(setup.controller, it) }
    val trip = mileage?.trip(setup)?.let { formatDistance(it, metric) }
    val total = mileage?.let { formatDistance(it.total, metric) } ?: "—"
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (largeText) Column(Modifier.weight(1f)) {
            if (trip != null) Detail("Trip", trip)
            Detail("Odometer", total)
        } else {
            if (trip != null) Column(together.weight(1f)) { Label("Trip"); Figure(trip) }
            Column(together.weight(1f)) { Label("Odometer"); Figure(total) }
        }
        Box {
            IconButton(onClick = { menu = true }, enabled = mileage != null && !locked) {
                Icon(painterResource(R.drawable.more), "Trip options")
            }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Restart trip") }, onClick = { menu = false; restart() })
            }
        }
    }
}

data class Notice(val id: String, val title: String, val detail: String)
val fullBatteryNotice = Notice("full-battery", "Battery nearly full",
    "Don't ride down a hill yet. If you aren't sure, walk down. Your brakes may weaken or stop, or the board may shut off. " +
        "Braking puts energy back into a battery that has no room for it.")

@Composable
private fun RecallLink(label: String) {
    val context = LocalContext.current
    var missing by remember { mutableStateOf(false) }
    val url = "https://www.cpsc.gov/Recalls/2017/Boosted-Recalls-Electric-Skateboards"
    TextButton(shape = RectangleShape, contentPadding = PaddingValues(0.dp), onClick = {
        try { context.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url))) }
        catch (_: android.content.ActivityNotFoundException) { missing = true }
    }) { Text(label, style = body, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline) }
    if (missing) Label("No browser found. Visit $url")
}

@Composable
private fun BatteryRecall(acknowledge: () -> Unit) {
    Panel {
        Heading("Battery recall", color = caution)
        Text("Some of these batteries were recalled in 2017 because they can catch fire. Check yours before you ride or charge it.")
        RecallLink("Open CPSC recall")
        Action("I checked my battery", click = acknowledge)
    }
}

@Composable
fun RiskNotice(notice: Notice, dismiss: () -> Unit) {
    Panel {
        Heading(notice.title, color = caution)
        Text(notice.detail)
        Action("Dismiss", click = dismiss)
    }
}

/// The value on screen, except that a short gap keeps the last good one. One missed reading mid-ride would otherwise
/// have TalkBack say that the ride paused and came back.
@Composable
fun <T> steady(value: T, gap: Boolean): T {
    var shown by remember { mutableStateOf(value) }
    LaunchedEffect(value, gap) {
        if (gap) delay(3000)
        shown = value
    }
    return if (gap) shown else value
}

/// What TalkBack hears when a ride starts or ends.
fun rideChange(before: Boolean, now: Boolean) = if (before == now) null else if (now) "Ride started." else "Ride finished."

@Composable
fun Dashboard(
    garage: Garage, state: BoardState, rides: List<Ride>, active: Ride?, paused: Boolean,
    edit: () -> Unit, find: () -> Unit, reconnect: () -> Unit, pair: () -> Unit,
    ride: () -> Unit, restart: () -> Unit, useDetails: () -> Unit = {}, forget: () -> Unit = {},
    dismissBattery: () -> Unit = {}, deferChange: () -> Unit = {}, acknowledgeRecall: (Profile) -> Unit = {},
    step: RideStep? = null, keepCheckpoint: () -> Unit = {}
) {
    val profile = garage.board ?: return
    val connected = state.phase in setOf(Phase.Live, Phase.Demo) && state.address == profile.id
    val board = if (connected) state.snapshot else Snapshot()
    val last = profile.last.takeIf { !connected && state.phase != Phase.Changed && active == null }
    val setup = garage.setup
    val metric = garage.metric
    // Read from a file, unlike the board's own mode, so it may be anything.
    val mode = board.mode ?: last?.mode?.takeIf { it in modes.indices }
    val battery = board.battery ?: last?.charge
    val packId = board.packId ?: last?.packId
    val count = board.byte(Field.Count) ?: profile.identity?.count
    val range = remember(setup, rides, profile.id, packId, board.capacity, board.pack, last, count) {
        setup?.let {
            val own = rides.filter { r -> r.board == profile.id && r.packId == packId }
            RangeModel(it, own, board.capacity ?: last?.capacity, board.pack ?: last?.pack, System.currentTimeMillis(),
                RangeModel.slots(count, own, profile.shownModel))
        }
    }
    val estimate = if (mode != null && battery != null) range?.estimate(mode, battery, profile.reserve) else null
    val speed = setup?.let { board.speedFor(it.model)?.times(it.factor)?.let(::abs) }
    val waiting = steady(paused, paused)
    val status = when {
        state.phase == Phase.Changed -> "Connection paused"
        waiting -> "Ride paused · " + (state.message ?: "Waiting for readings")
        state.phase == Phase.Demo -> "Demo · Simulated readings"
        state.phase == Phase.Live && state.ready -> "Connected"
        state.phase == Phase.Live -> "Connected · Limited readings"
        state.phase in setOf(Phase.Connecting, Phase.Fields, Phase.Services) -> "Connecting…"
        else -> state.message ?: "Disconnected"
    }
    // The button's own words change too, but TalkBack doesn't repeat them.
    val view = LocalView.current
    var riding by rememberSaveable { mutableStateOf(active != null) }
    LaunchedEffect(active != null) {
        rideChange(riding, active != null)?.let { @Suppress("DEPRECATION") view.announceForAccessibility(it) }
        riding = active != null
    }
    var confirm by remember { mutableStateOf(false) }
    val recall = (profile.model == BoardModel.DualPlus || profile.shownModel == BoardModel.DualPlus) &&
        !(if (connected) board.identifiedXR else state.phase != Phase.Changed && profile.last?.xr == true)
    val warn = connected && board.fullBatteryRisk && fullBatteryNotice.id !in profile.seenNotices && active == null
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            Page {
                Column {
                    Heading(profile.name, title)
                    Text(status, live, style = label, color = if (connected && !waiting) charge else caution)
                }
                if (warn) RiskNotice(fullBatteryNotice, dismissBattery)
                if (recall && !profile.recallAcknowledged) BatteryRecall { acknowledgeRecall(profile) }
                if (active != null || (speed ?: 0.0) > 0.1) {
                    Column {
                        Row(Modifier.semantics(mergeDescendants = true) { contentDescription = "Speed" },
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Text(speed?.let { number(it, metric) } ?: "—",
                                if (speed == null) Modifier.semantics { contentDescription = "Unavailable" } else Modifier, style = lead)
                            Text(if (metric(metric)) "km/h" else "mph", style = heading)
                        }
                        if (active != null) Text("${formatDistance(active.miles, metric)}  ·  ${elapsed(active.seconds)}", style = heading)
                    }
                }
                if (active != null) Detail("Ride mode", steady(mode, mode == null)?.let { modes[it] } ?: "—", live = true)
                if (active == null && setup == null) {
                    BoardArt(profile, 108)
                    Action("Choose your model", click = edit)
                } else if (active == null && setup != null && state.phase != Phase.Changed) Column(
                    Modifier.fillMaxWidth().clickable(role = Role.Button,
                    onClickLabel = "Customize board", onClick = edit), horizontalAlignment = Alignment.CenterHorizontally) {
                    BoardArt(profile, when {
                        largeText || windowHeight <= 680.dp -> 140
                        else -> 208
                    }, kit = garage.kit)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        garage.kit?.let { Box(Modifier.size(12.dp).background(it.wheel.paint, CircleShape)) }
                        Text("${garage.kit?.name ?: "Stock"} · ${setup.fitted.detail}",
                            Modifier.weight(1f, fill = false), style = label, color = quiet, textAlign = TextAlign.Center)
                        Icon(painterResource(R.drawable.edit), null, Modifier.size(16.dp), tint = quiet)
                    }
                }
                if (state.phase == Phase.Changed) {
                    Panel {
                        val replacement = state.snapshot.identity()
                        val saved = profile.identity
                        Heading("This board looks different")
                        if (replacement != null && saved != null) {
                            val motorChanged = replacement.motorId != saved.motorId
                            val softwareChanged = replacement.firmware != saved.firmware || replacement.motor != saved.motor ||
                                replacement.count != saved.count
                            val part = when {
                                motorChanged && softwareChanged -> "motor or software"
                                motorChanged -> "motor"
                                softwareChanged -> "software"
                                else -> "model"
                            }
                            Text("Its $part has changed since last time. Did you repair or update it?")
                            if (replacement.model != saved.model) Detail("Model", "${saved.model.label} → ${replacement.model.label}")
                            if (replacement.count != saved.count) Detail("Modes", "${saved.count} → ${replacement.count}")
                        } else Text("Reconnect to check what changed.")
                        if (active == null) {
                            if (replacement != null && state.snapshot.battery != null)
                                Action("Yes, keep using it", true, click = useDetails)
                            else Action("Reconnect", click = reconnect)
                            Action("Not now", click = deferChange)
                            TextButton({ confirm = true }, shape = RectangleShape, contentPadding = PaddingValues(0.dp)) {
                                Text("Forget board", style = body, color = quiet)
                            }
                        }
                    }
                } else {
                    if (battery != null) ChargeCard(battery, profile.reserve, board.charging == true, estimate, metric, active != null, last)
                    else if (active == null) Panel { Text(if (connected) "Waiting for charge" else "Connect to see charge and range") }
                    if (recall && profile.recallAcknowledged) RecallLink("Battery recall")
                    if (!connected && active == null) {
                        if (state.phase == Phase.Pairing) Pairing(state, pair)
                        Action("Reconnect", primary = true, click = reconnect)
                        Action(if (profile.id == DEMO) "Connect a board" else "Connect a different board", click = find)
                    }
                    if (connected) Panel {
                        if (active == null) Detail("Ride mode", mode?.let { modes[it] } ?: "—")
                        Detail("Beams", board.lights ?: "—")
                        Label("Change modes on the remote")
                        if (setup != null) {
                            HorizontalDivider(color = line)
                            MileageRow(profile, board, setup, metric, active != null || step != null, restart)
                        }
                    }
                    if (profile.id == DEMO && connected && active == null) Action("Connect a board", click = find)
                }
            }
        }
        if (connected || active != null) Footer {
            val enabled = state.canRecord
            if (step == RideStep.Unsaved) Label("Ride not saved. Free up space on this phone, then try again.", caution)
            else if (active == null && step == null && !enabled) Label(if (board.charging == true) "Unplug to start a ride" else "Waiting for complete board readings.")
            Action(when (step) {
                RideStep.Starting -> "Starting…"
                RideStep.Finishing -> "Finishing…"
                RideStep.Unsaved -> "Save ride"
                null -> if (active != null) "Finish ride" else "Start ride"
            }, primary = true, enabled = step == RideStep.Unsaved || step == null && (active != null || enabled), click = ride)
            if (step == RideStep.Unsaved) Action("Keep only what’s saved", click = keepCheckpoint)
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("Forget this board?") },
        text = { Text("Remove the saved board and its settings. Your rides and wheel setups will stay.") },
        confirmButton = { TextButton(onClick = { confirm = false; forget() }) { Text("Forget board", color = stopText) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Keep board") } })
}
