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
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.style.TextAlign
import java.text.DateFormat
import java.util.Date
import kotlin.math.abs
import kotlinx.coroutines.delay

/// TalkBack says this text again whenever it changes.
internal val live = Modifier.semantics { liveRegion = LiveRegionMode.Polite }
private val together = Modifier.semantics(mergeDescendants = true) {}

@Composable
private fun Charge(battery: Int, reserve: Int, charging: Boolean, estimate: Estimate?, metric: Boolean?, riding: Boolean, last: LastReading?) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val valueColor = if (last != null) quiet else ink
        val big = !riding && !largeText && windowWidth >= 370.dp && LocalDensity.current.fontScale <= 1.05f
        val percent = @Composable {
            Label(if (last != null) "Last charge" else if (charging) "Charging" else "Charge")
            Text("$battery%", color = valueColor, style = if (big) lead else title)
        }
        val range = @Composable {
            Label(if (last != null) "Last range" else "Estimated range")
            Text(estimate?.let { formatDistance(it.miles, metric) } ?: "Waiting for mode", color = valueColor,
                style = if (estimate == null) heading else title)
        }
        if (largeText) {
            Column(together) { percent() }
            Column(together) { range() }
        } else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
            Column(together.weight(1f)) { percent() }
            Column(together.weight(1f).padding(bottom = if (big) 12.dp else 0.dp)) { range() }
        }
        val fill by animateFloatAsState(battery / 100f, tween(300), label = "Charge")
        Canvas(Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(raised)) {
            drawRect(if (last != null) quiet else charge, size = size.copy(width = size.width * fill))
            val x = size.width * reserve / 100f
            drawLine(ink, Offset(x, 0f), Offset(x, size.height), 2.dp.toPx())
        }
        if (last != null) Label("Last seen " + DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(last.at)))
        if (charging) Label("Charge the remote too.")
    }
}

@Composable
private fun MileageRow(profile: Profile, board: Snapshot, setup: Setup, metric: Boolean?, locked: Boolean, restart: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val mileage = board.ticks?.let { profile.mileage?.advance(it) ?: Mileage(setup.controller, it) }
    val trip = mileage?.trip(setup)?.let { formatDistance(it, metric) }
    val total = mileage?.let { formatDistance(it.total, metric) } ?: "—"
    Row(Modifier.heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
        if (largeText) Column(Modifier.weight(1f)) {
            if (trip != null) Detail("Trip", trip)
            Detail("Odometer", total)
        } else {
            if (trip != null) Column(together.weight(1f)) { Label("Trip"); Figure(trip) }
            Column(together.weight(1f)) { Label("Odometer"); Figure(total) }
        }
        Box {
            MoreButton("Trip options", mileage != null && !locked) { menu = true }
            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("Restart trip") }, onClick = { menu = false; restart() })
            }
        }
    }
}

data class Notice(val id: String, val title: String, val detail: String)
val fullBatteryNotice = Notice("full-battery", "Battery nearly full",
    "Don’t ride down a hill yet. If you aren’t sure, walk down. A full battery has no room for braking energy, " +
        "so your brakes may weaken or stop, or the board may shut off.")

@Composable
private fun RecallLink(label: String) {
    val context = LocalContext.current
    var missing by remember { mutableStateOf(false) }
    val url = "https://www.cpsc.gov/Recalls/2017/Boosted-Recalls-Electric-Skateboards"
    TextButton(modifier = Modifier.heightIn(min = 48.dp), shape = RectangleShape, contentPadding = PaddingValues(0.dp), onClick = {
        try { context.startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse(url))) }
        catch (_: android.content.ActivityNotFoundException) { missing = true }
    }) { Text(label, style = body, color = ink, textDecoration = androidx.compose.ui.text.style.TextDecoration.Underline) }
    if (missing) Label("No browser found. Visit $url")
}

@Composable
private fun BatteryRecall(acknowledge: () -> Unit) {
    Panel {
        Heading("Battery recall", color = caution)
        Text("Some of these batteries were recalled in 2017. They can catch fire. Check yours before you ride or charge it.")
        RecallLink("Check the 2017 recall")
        Action("I checked my battery", click = acknowledge)
    }
}

@Composable
fun RiskNotice(notice: Notice, dismiss: () -> Unit) {
    Panel {
        Heading(notice.title, color = caution)
        Text(notice.detail)
        Action("Got it", click = dismiss)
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
                if (active == null && setup == null) {
                    BoardArt(profile, 108)
                    Action("Choose model", click = edit)
                } else if (active == null && setup != null && state.phase != Phase.Changed) Column(
                    Modifier.fillMaxWidth().clickable(role = Role.Button,
                    onClickLabel = "Customize board", onClick = edit), horizontalAlignment = Alignment.CenterHorizontally) {
                    BoardArt(profile, when {
                        largeText || windowHeight <= 680.dp -> 140
                        // With no readings under it, the board has the screen to itself.
                        battery == null && !connected -> 288
                        else -> 208
                    }, kit = garage.kit)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        garage.kit?.let { Box(Modifier.size(12.dp).background(it.wheel.paint, CircleShape)) }
                        Text("${garage.kit?.name ?: "Stock"} · ${setup.fitted.detail}",
                            Modifier.weight(1f, fill = false), style = label, color = quiet, textAlign = TextAlign.Center)
                        Icon(painterResource(R.drawable.edit), null, Modifier.size(16.dp), tint = quiet)
                    }
                }
                if (state.phase == Phase.Changed) Changed(profile, state.snapshot.identity())
                else {
                    if (battery != null) Charge(battery, profile.reserve, board.charging == true, estimate, metric, active != null, last)
                    else if (connected) Label("Waiting for charge")
                    if (connected || active != null) Column {
                        if (active != null) Detail("Ride mode", steady(mode, mode == null)?.let { modes[it] } ?: "—", live = true)
                        else Detail("Ride mode", mode?.let { modes[it] } ?: "—")
                        if (connected) Detail("Beams", board.lights ?: "—")
                        if (connected && setup != null && active == null) {
                            HorizontalDivider(color = line)
                            MileageRow(profile, board, setup, metric, step != null, restart)
                        }
                    }
                    if (recall && profile.recallAcknowledged) RecallLink("Battery recall")
                }
            }
        }
        if (connected || active != null) Footer {
            val enabled = state.canRecord
            if (step == RideStep.Unsaved) Label("Ride not saved. Free up space, then try again.", caution)
            else if (active == null && step == null && !enabled) Label(if (board.charging == true) "Unplug to start a ride" else "Waiting for board readings")
            Action(when (step) {
                RideStep.Starting -> "Starting…"
                RideStep.Finishing -> "Finishing…"
                RideStep.Unsaved -> "Save ride"
                null -> if (active != null) "Finish ride" else "Start ride"
            }, primary = true, enabled = step == RideStep.Unsaved || step == null && (active != null || enabled), click = ride)
            if (step == RideStep.Unsaved) Quiet("Keep only what’s saved", click = keepCheckpoint)
            if (profile.id == DEMO && active == null && step == null) Quiet("Connect your board", click = find)
        } else if (state.phase == Phase.Changed) Footer {
            if (state.snapshot.identity() != null && state.snapshot.battery != null) Action("Keep using it", true, click = useDetails)
            else Action("Reconnect", true, click = reconnect)
            Quiet("Not now", click = deferChange)
            Quiet("Forget board", danger = true) { confirm = true }
        } else Footer {
            if (state.phase == Phase.Pairing) Pairing(state, pair)
            Action(if (garage.declined) "Review terms" else "Reconnect", primary = state.phase != Phase.Pairing, click = reconnect)
        }
    }
    if (confirm) ForgetBoard("this board", { confirm = false }, forget)
}

@Composable
private fun Changed(profile: Profile, replacement: Identity?) {
    val saved = profile.identity
    Heading("This board looks different")
    if (replacement == null || saved == null) {
        Text("Reconnect to check what changed.")
        return
    }
    val motorChanged = replacement.motorId != saved.motorId
    val softwareChanged = replacement.firmware != saved.firmware || replacement.motor != saved.motor ||
        replacement.count != saved.count
    val part = when {
        motorChanged && softwareChanged -> "motor or software"
        motorChanged -> "motor"
        softwareChanged -> "software"
        else -> "model"
    }
    Text("Its $part changed. Did you repair or update it?")
    Column {
        if (replacement.model != saved.model) Detail("Model", "${saved.model.label} → ${replacement.model.label}")
        if (replacement.count != saved.count) Detail("Modes", "${saved.count} → ${replacement.count}")
    }
}

@Composable
fun ForgetBoard(name: String, close: () -> Unit, forget: () -> Unit) = Confirm("Forget $name?",
    "Removes the board and its settings. Your rides and wheel setups stay.", "Forget board", "Keep board", close, forget)
