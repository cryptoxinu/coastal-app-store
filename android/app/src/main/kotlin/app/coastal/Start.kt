package app.coastal.android

import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import app.coastal.board.*
import app.coastal.core.*

/// A board, a few words and what to do next. The words scroll when they don't fit.
@Composable
private fun Opening(words: @Composable ColumnScope.() -> Unit, actions: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize()) {
        // The words stay by the buttons, and the board has the middle of what's left.
        BoxWithConstraints(Modifier.weight(1f)) {
            Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(20.dp),
                verticalArrangement = Arrangement.SpaceBetween) {
                Spacer(Modifier)
                BoardArt(demoBoard, when { largeText -> 168; windowHeight < 700.dp -> 200; else -> 320 },
                    Modifier.clearAndSetSemantics {})
                Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp), content = words)
            }
        }
        Footer(actions)
    }
}

@Composable
fun Welcome(start: () -> Unit, demo: () -> Unit) = Opening({
    Heading("Coastal", title)
    Text("Charge, range and rides for your Boosted board.", color = quiet)
}) {
    Action("Get started", primary = true, click = start)
    Quiet("Try the demo", click = demo)
}

/// The Board tab before there is a board.
@Composable
fun NoBoard(agreed: Boolean, connect: () -> Unit, help: () -> Unit) = Opening({
    if (agreed) {
        Heading("Connect your board", title)
        Text("Turn it on and keep it close.", color = quiet)
    } else Heading("Agree to the terms to connect and ride.")
}) {
    Action(if (agreed) "Connect" else "Review terms", primary = true, click = connect)
    if (agreed) Quiet("How to pair", click = help)
}

@Composable
private fun SettingsButton(location: Boolean, primary: Boolean = false) {
    val context = LocalContext.current
    Action(if (location) "Location settings" else "Bluetooth settings", primary) {
        val intent = Intent(if (location) Settings.ACTION_LOCATION_SOURCE_SETTINGS else Settings.ACTION_BLUETOOTH_SETTINGS)
        if (intent.resolveActivity(context.packageManager) != null) context.startActivity(intent)
        else context.startActivity(Intent(Settings.ACTION_SETTINGS))
    }
}

@Composable
fun Pairing(state: BoardState, pair: () -> Unit) {
    if (state.forgetPairing) SettingsButton(false, primary = true) else Action("Pair", primary = true, click = pair)
}

@Composable
private fun Found(title: String, note: String?, noteColor: androidx.compose.ui.graphics.Color, connect: @Composable () -> Unit) {
    @Composable fun words() {
        Text(title, style = heading)
        if (note != null) Label(note, noteColor)
    }
    if (largeText) Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) { words(); connect() }
    else Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(Modifier.weight(1f)) { words() }
        Box(Modifier.width(136.dp)) { connect() }
    }
}

@Composable
fun Finder(search: Search, state: BoardState, scan: () -> Unit, connect: (String) -> Unit, pair: () -> Unit,
           saved: List<Profile> = emptyList(), help: () -> Unit = {}) {
    val busy = state.phase in setOf(Phase.Connecting, Phase.Services, Phase.Fields)
    val results = search.results
    val pairing = state.phase == Phase.Pairing
    val only = results.count { it.unsupported == null } == 1
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            Page {
                if (results.isEmpty()) {
                    BoardArt(demoBoard, if (largeText || windowHeight < 700.dp) 140 else 208, Modifier.clearAndSetSemantics {})
                    if (search.note != null) Text(search.note, live, style = heading)
                    else Heading(if (pairing) "Pair your board" else "Turn on your board")
                    if (!search.locationOff && state.message == null) Text("Press the board’s power button 5 times quickly.", color = quiet)
                }
                if (search.locationOff) SettingsButton(true)
                state.message?.let { Text(it, live, color = caution) }
                results.forEachIndexed { index, result ->
                    val known = saved.find { it.id == result.address }
                    val twins = results.count { it.hint.name == result.hint.name } > 1
                    val title = result.hint.name + if (twins) " · ${index + 1}" else ""
                    val note = result.unsupported ?: known?.let { "Saved · ${it.name}" }
                        ?: "Pairing signal".takeIf { result.hint.pairing == true }
                    Found(title, note, if (result.unsupported != null) caution else quiet) {
                        if (result.unsupported == null)
                            Action("Connect", primary = only && !pairing, enabled = !busy, spoken = "Connect to $title") { connect(result.address) }
                    }
                }
                if (results.count { it.unsupported == null } > 1) Label("Not sure? Move away from other boards and search again.")
            }
        }
        Footer {
            if (pairing) {
                Pairing(state, pair)
                state.address?.let { Action("Reconnect") { connect(it) } }
            } else Action(if (search.scanning) "Searching…" else if (busy) "Connecting…" else if (results.isNotEmpty()) "Search again" else "Search",
                primary = results.isEmpty(), enabled = !search.scanning && !busy, click = scan)
            Quiet("How to pair", click = help)
        }
    }
}

@Composable
private fun Steps(name: String, vararg steps: String) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Heading(name)
        steps.forEachIndexed { i, step ->
            Row(Modifier.semantics(mergeDescendants = true) {}, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text((i + 1).toString(), style = heading, color = quiet)
                Text(step)
            }
        }
    }
}

/// The one place that explains the board's and the remote's buttons.
@Composable
fun PairingHelp() = Page {
    Steps("Your board", "Turn on the board. Leave the remote off.",
        "Press its power button 5 times quickly. The light flashes blue.", "Tap Connect.")
    Steps("A new remote", "Park the board and turn both on.", "Press the remote’s button 5 times quickly.",
        "Press the board’s power button 5 times quickly.",
        "Check the remote for solid blue. Coastal can’t see it.")
    Steps("Ride mode", "Stop completely.", "Tap the remote’s button 3 times. The beeps count the mode.")
}
