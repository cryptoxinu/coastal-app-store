package app.coastal.android

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.coerceIn
import androidx.compose.ui.unit.dp

/// One after the other, all within a second. The board rolls in first.
@Composable
private fun Modifier.entrance(place: Int, arrived: Boolean): Modifier {
    val shown by animateFloatAsState(if (arrived) 1f else 0f, tween(if (place == 0) 550 else 350, 120 * place), label = "Entrance")
    return graphicsLayer {
        alpha = shown
        if (place == 0) translationX = (1 - shown) * 120.dp.toPx() else translationY = (1 - shown) * 10.dp.toPx()
    }
}

@Composable
fun Welcome(start: () -> Unit, demo: () -> Unit) {
    val moves = motion
    var arrived by rememberSaveable { mutableStateOf(!moves) }
    LaunchedEffect(Unit) { arrived = true }
    val words = @Composable {
        Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.entrance(1, arrived)) { Heading("Coastal", title) }
            Text("Charge, range and rides for your Boosted board.", Modifier.entrance(2, arrived), color = quiet, textAlign = TextAlign.Center)
        }
    }
    val actions = @Composable {
        Footer(Modifier.entrance(3, arrived)) {
            Action("Get started", primary = true, click = start)
            Quiet("Try the demo", click = demo)
        }
    }
    val stage = @Composable { height: Int -> BoardStage(demoBoard, height, Modifier.entrance(0, arrived).clearAndSetSemantics {}) }
    if (windowWidth > windowHeight) Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
        BoxWithConstraints(Modifier.weight(1f).padding(20.dp), contentAlignment = Alignment.Center) {
            stage(maxHeight.coerceIn(120.dp, 300.dp).value.toInt())
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            words()
            actions()
        }
    } else Column(Modifier.fillMaxSize()) {
        // The words stay by the buttons, and the board has the middle of what's left.
        BoxWithConstraints(Modifier.weight(1f)) {
            val height = (maxHeight * if (largeText) 0.32f else 0.5f).coerceIn(140.dp, 340.dp).value.toInt()
            Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(20.dp),
                verticalArrangement = Arrangement.SpaceBetween) {
                Spacer(Modifier)
                stage(height)
                words()
            }
        }
        actions()
    }
}

class Step(val art: Art, val title: String, val hint: String? = null)

val boardSteps = listOf(
    Step(Art.TurnOn, "Turn on the board", "Leave the remote off."),
    Step(Art.Presses, "Press the power button 5 times", "Quickly, until the light flashes blue."),
    Step(Art.Pair, "Tap Connect, then Pair"))
val remoteSteps = listOf(
    Step(Art.BothOn, "Park the board", "Turn on the board and the remote."),
    Step(Art.RemotePresses, "Press the remote’s button 5 times", "Quickly."),
    Step(Art.Presses, "Press the board’s power button 5 times", "Quickly."),
    Step(Art.RemoteBlue, "The remote turns solid blue"))
val modeSteps = listOf(
    Step(Art.Stopped, "Stop completely"),
    Step(Art.RemoteTaps, "Tap the remote’s button 3 times", "The beeps count the mode."))

/// Every step is drawn, so it can be followed without reading.
@Composable
fun Steps(steps: List<Step>, more: @Composable ColumnScope.() -> Unit = {}) = Page {
    for (step in steps) {
        val words = @Composable {
            Text(step.title, style = heading)
            step.hint?.let { Text(it, color = quiet) }
        }
        val group = Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}
        if (largeText) Column(group, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            StepArt(step.art, Modifier.fillMaxWidth().height(160.dp))
            words()
        } else Row(group, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            StepArt(step.art, Modifier.width(if (windowWidth < 360.dp) 128.dp else 164.dp).height(136.dp))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) { words() }
        }
    }
    more()
}

/// The board first. The remote and its modes are for another day, so each has its own steps.
@Composable
fun PairingHelp(remote: () -> Unit, mode: () -> Unit) = Steps(boardSteps) {
    Column {
        Item("Pair a new remote", click = remote)
        Item("Change ride mode", click = mode)
    }
}
