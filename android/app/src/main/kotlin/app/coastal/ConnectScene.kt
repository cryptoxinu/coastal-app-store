package app.coastal.android

import android.content.Context
import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.ui.semantics.heading as markHeading
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.coerceIn
import androidx.compose.ui.unit.dp
import app.coastal.board.*
import app.coastal.core.*

/// What a button on the connect screen does.
enum class Next(val words: String) {
    Terms("Review terms"), Connect("Connect"), Again("Try again"), Pair("Pair"), Reconnect("Reconnect"),
    Bluetooth("Bluetooth settings"), Location("Location settings"), Search("Search again"), Cancel("Cancel"), Help("How to pair")
}

/// What the connect screen shows, read from the search and the link. Nothing here changes either of them.
data class ConnectStep(val title: String, val line: String? = null, val action: Next? = null, val quiet: List<Next> = emptyList(),
                       val rings: Rings = Rings.None, val failed: Boolean = false, val presses: Boolean = false,
                       val found: List<Nearby> = emptyList(), val connected: Boolean = false, val charge: Int? = null) {
    val light get() = if (failed) 0.3f else if (rings == Rings.None) 1f else 0.75f
}

const val NOT_FOUND = "Board not found"

/// Coastal's messages say what happened, then what to do about it.
private fun failure(message: String): ConnectStep {
    val parts = message.split(". ", limit = 2)
    return ConnectStep(parts[0].removeSuffix("."), parts.getOrNull(1), Next.Again,
        if (parts[0] == NOT_FOUND) listOf(Next.Help) else emptyList(), failed = true)
}

/// `asked` is true once the rider has tapped Pair on this link, so a pairing may exist to reconnect with.
fun connectStep(agreed: Boolean, search: Search, state: BoardState, asked: Boolean = false, name: String? = null): ConnectStep {
    val boards = search.results.filter { it.unsupported == null }
    val reasons = search.results.mapNotNull { it.unsupported }.distinct().joinToString(" ").ifEmpty { null }
    return when {
        !agreed -> ConnectStep("Agree to the terms to connect and ride.", action = Next.Terms)
        state.phase == Phase.Live -> ConnectStep("Connected", connected = true, charge = state.snapshot.battery)
        state.phase in setOf(Phase.Connecting, Phase.Services, Phase.Fields, Phase.Changed) ->
            ConnectStep("Connecting…", quiet = listOf(Next.Cancel), rings = Rings.Closed)
        // Android still holds a pairing that the board has dropped.
        state.phase == Phase.Pairing && state.forgetPairing -> ConnectStep("Pairing lost",
            "Forget the board in Bluetooth settings.", Next.Bluetooth, listOf(Next.Reconnect), failed = true)
        state.phase == Phase.Pairing && asked -> ConnectStep("Pair your board", "Tap Pair when Android asks, then Reconnect.",
            Next.Reconnect, rings = Rings.Closed)
        state.phase == Phase.Pairing -> ConnectStep("Pair your board", "Tap Pair when Android asks.", Next.Pair, rings = Rings.Closed)
        state.phase == Phase.Unsupported -> ConnectStep("Board not supported", "Try another board.", Next.Again, failed = true)
        BLUETOOTH_OFF in setOf(state.message, search.note) ->
            ConnectStep("Bluetooth is off", "Turn it on to connect.", Next.Bluetooth, listOf(Next.Again), failed = true)
        // A saved board needs no presses. It answers as soon as it is on and near.
        state.phase == Phase.Waiting && state.message in setOf(null, LOOKING) ->
            ConnectStep("Looking for ${name ?: "your board"}", "Turn it on and keep it close.", quiet = listOf(Next.Cancel), rings = Rings.Spreading)
        state.message != null -> failure(requireNotNull(state.message))
        search.locationOff -> ConnectStep("Location is off", "Turn it on to search.", Next.Location, listOf(Next.Again), failed = true)
        boards.isNotEmpty() -> ConnectStep("Choose your board",
            reasons ?: "Not sure? Move away from other boards.".takeIf { boards.size > 1 },
            quiet = listOf(Next.Search, Next.Cancel), found = boards)
        search.scanning -> ConnectStep("Looking for your board", reasons ?: "Quickly press the board’s power button 5 times.",
            quiet = listOf(Next.Cancel), rings = Rings.Spreading, presses = true)
        reasons != null -> ConnectStep("Board not supported", reasons, Next.Again, failed = true)
        search.note != null -> failure(search.note)
        else -> ConnectStep("Connect your board", "Turn it on and keep it close.", Next.Connect, listOf(Next.Help))
    }
}

/// How near a found board is, in words. A signal that hovers around the limit doesn't flip the word back and forth.
class BoardDistance {
    private var close: Boolean? = null

    fun words(rssi: Int?): String? {
        // Android reports 127 when it has no reading.
        close = rssi?.takeIf { it < 0 }?.let { it >= if (close == true) -72 else -65 }
        return close?.let { if (it) "Close" else "Farther away" }
    }
}

private fun Context.openSettings(action: String) {
    val intent = Intent(action)
    startActivity(if (intent.resolveActivity(packageManager) != null) intent else Intent(Settings.ACTION_SETTINGS))
}

/// The main action and the quiet ones, side by side when `wide`. `scanning` keeps Search again in its place until it can be used.
@Composable
fun ConnectActions(step: ConnectStep, scanning: Boolean = false, wide: Boolean = false, act: (Next) -> Unit) {
    val context = LocalContext.current
    fun perform(next: Next) = when (next) {
        Next.Bluetooth -> context.openSettings(Settings.ACTION_BLUETOOTH_SETTINGS)
        Next.Location -> context.openSettings(Settings.ACTION_LOCATION_SOURCE_SETTINGS)
        else -> act(next)
    }
    val button = @Composable { next: Next ->
        val waiting = next == Next.Search && scanning
        if (next == step.action) Action(next.words, primary = true) { perform(next) }
        else Quiet(if (waiting) "Searching…" else next.words, enabled = !waiting) { perform(next) }
    }
    val all = listOfNotNull(step.action) + step.quiet
    if (wide) Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        for (next in all) Box(Modifier.weight(1f)) { button(next) }
    } else for (next in all) button(next)
}

/// A board in range. The whole row connects to it.
@Composable
private fun FoundBoard(name: String, board: Nearby, known: Profile?, connect: () -> Unit) {
    val distance = remember(board.address) { BoardDistance() }
    val saved = known?.let { if (it.name == name) "Saved" else "Saved as ${it.name}" }
    val note = listOfNotNull(saved, distance.words(board.rssi)).joinToString(" · ")
    val shape = RoundedCornerShape(22.dp)
    val row = Modifier.fillMaxWidth().clip(shape).background(surface).border(1.dp, line, shape)
        .clickable(role = Role.Button, onClick = connect)
        .semantics { contentDescription = "Connect to $name"; if (note.isNotEmpty()) stateDescription = note }.padding(16.dp)
    val art = @Composable { BoardArt(known ?: Profile("", name, null), 56, Modifier.width(88.dp).clearAndSetSemantics {}) }
    val words = @Composable {
        Text(name, style = heading)
        if (note.isNotEmpty()) Label(note)
    }
    if (largeText) Column(row, verticalArrangement = Arrangement.spacedBy(8.dp)) { art(); words() }
    else Row(row, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        art()
        Column(Modifier.weight(1f)) { words() }
    }
}

@Composable
private fun ConnectWords(step: ConnectStep, saved: List<Profile>, connect: (String) -> Unit) {
    val advice = @Composable { shown: String ->
        Text(shown, color = if (step.presses) ink else quiet, textAlign = TextAlign.Center)
    }
    // One stop for TalkBack, said again when the state changes. The drawing between the lines is silent.
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite; markHeading() },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(step.title, style = title, textAlign = TextAlign.Center)
        if (step.presses) Box(Modifier.padding(vertical = 12.dp)) {
            PowerPress(if (largeText && windowWidth > windowHeight) 52.dp else 72.dp)
        }
        if (step.found.isEmpty()) step.line?.let { advice(it) }
    }
    if (step.connected) step.charge?.let { charge ->
        Text("${counting(charge, motion)}%", Modifier.clearAndSetSemantics { text = AnnotatedString("$charge%") }, style = lead)
    }
    step.found.forEachIndexed { index, board ->
        val twins = step.found.count { it.hint.name == board.hint.name } > 1
        key(board.address) {
            FoundBoard(board.hint.name + if (twins) " · ${index + 1}" else "", board, saved.find { it.id == board.address }) {
                connect(board.address)
            }
        }
    }
    // The boards come first, and the hint is there for a rider who can't tell.
    if (step.found.isNotEmpty()) step.line?.let { advice(it) }
}

/// One place for the whole connection. The board stays where it is, and what it needs changes under it.
@Composable
fun ConnectScene(step: ConnectStep, board: Profile = demoBoard, kit: Kit? = null, scanning: Boolean = false,
                 saved: List<Profile> = emptyList(), landed: () -> Unit = {}, connect: (String) -> Unit, act: (Next) -> Unit) {
    val haptics = LocalHapticFeedback.current
    LaunchedEffect(step.connected) {
        if (step.connected) {
            haptics.performHapticFeedback(HapticFeedbackType.Confirm)
            landed()
        }
    }
    val stage = @Composable { height: Int ->
        BoardStage(board, height, Modifier.clearAndSetSemantics {}, kit, light = step.light, rings = step.rings)
    }
    if (windowWidth > windowHeight) Row(Modifier.fillMaxSize()) {
        BoxWithConstraints(Modifier.weight(1f).fillMaxHeight().padding(20.dp), contentAlignment = Alignment.Center) {
            stage(maxHeight.coerceIn(120.dp, 260.dp).value.toInt())
        }
        Column(Modifier.weight(1f)) {
            Box(Modifier.weight(1f)) { Page(Alignment.CenterHorizontally) { ConnectWords(step, saved, connect) } }
            Footer { ConnectActions(step, scanning, wide = true, act = act) }
        }
    } else BoxWithConstraints(Modifier.fillMaxSize()) {
        // Sized as if two buttons were always there, so the board and the title stay put when the buttons change.
        val room = maxHeight - if (largeText) 144.dp else 128.dp
        val height = (room * if (largeText) 0.28f else 0.42f).coerceIn(120.dp, 280.dp).value.toInt()
        val above = if (largeText) 8.dp else (room * 0.06f).coerceIn(8.dp, 48.dp)
        Column {
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp).padding(top = above, bottom = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(if (largeText) 12.dp else 20.dp)) {
                // Each board in a list has its own picture, and the list needs the room.
                if (step.found.size < 2 && (step.found.isEmpty() || !largeText)) stage(height)
                ConnectWords(step, saved, connect)
            }
            Footer { ConnectActions(step, scanning, act = act) }
        }
    }
}
