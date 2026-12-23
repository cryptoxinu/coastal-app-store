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
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.input.KeyboardType
import kotlin.math.abs
import kotlin.math.roundToInt

@Composable
fun YourBoard(garage: Garage, board: Profile, update: (Profile) -> Unit, photo: () -> Unit,
              edit: (Kit?) -> Unit, save: () -> Unit) {
    val kit = garage.kits.find { it.id == board.kit }
    val setup = board.setup(kit?.parts)
    Column(Modifier.fillMaxSize().imePadding()) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) {
            Text("Your board", style = title)
            BoardArt(board, if (largeText || windowHeight < 640.dp) 96 else 164)
            if (setup != null) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                kit?.let { Box(Modifier.size(16.dp).background(it.wheel.paint, CircleShape)) }
                Label("${setup.fitted.detail} · ${kit?.wheel?.name ?: "Stock"}")
            }
        }
        Box(Modifier.weight(1f)) {
            Page {
                Panel {
                    Text("Look", style = heading)
                    val options = buildList {
                        add(Finish.Stock)
                        if (board.model?.mini == true) add(Finish.Camo)
                        if (board.photo != null) add(Finish.Photo)
                    }
                    Choices(options.map { when (it) {
                        Finish.Stock -> "Stock"
                        Finish.Camo -> "Orange camo"
                        Finish.Photo -> "My photo"
                    } }, options.indexOf(board.finish)) { update(board.copy(finish = options[it])) }
                    Action("Choose a photo", click = photo)
                }
                Panel {
                    Text("Wheels & pulley", style = heading)
                    Choices(listOf("Stock") + garage.kits.map { "${it.name} · ${it.parts.detail}" },
                        garage.kits.indexOf(kit) + 1) { update(board.copy(kit = garage.kits.getOrNull(it - 1)?.id)) }
                    if (kit != null) Action("Edit setup") { edit(kit) }
                    Action("New setup") { edit(null) }
                    if (setup != null) {
                        Label("Distance calibration · ${(setup.calibration * 100).roundToInt()}%")
                        val calibration = remember(setup.key) { SliderState(setup.calibration.toFloat(), 0, 0.6f..1.5f) }
                        Slider(calibration, {
                            calibration.value = it
                            update(board.copy(calibration = board.calibration + (setup.key to (it * 100).roundToInt() / 100.0)))
                        }, modifier = Modifier.semantics { contentDescription = "Distance calibration" })
                    }
                }
                Panel {
                    OutlinedTextField(board.name, { update(board.copy(name = it.take(32))) },
                        modifier = Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true)
                    Label("Only on this phone")
                    Detail("Model", board.model?.label ?: "Unknown")
                    Label("The controller reports the model.")
                    Label("Reserve · ${board.reserve}%")
                    val reserve = remember { SliderState(board.reserve.toFloat(), 0, 0f..50f) }
                    Slider(reserve, {
                        reserve.value = it
                        update(board.copy(reserve = it.roundToInt()))
                    }, modifier = Modifier.semantics { contentDescription = "Battery reserve" })
                }
            }
        }
        Box(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            Action("Save board", primary = true, enabled = board.name.isNotBlank(), click = save)
        }
    }
}

@Composable
private fun NumberInput(name: String, value: String, update: (String) -> Unit) {
    OutlinedTextField(value, { if (it.length <= 3 && it.all(Char::isDigit)) update(it) },
        modifier = Modifier.fillMaxWidth(), label = { Text(name) }, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
}

@Composable
fun SetupEditor(model: BoardModel, original: Kit?, save: (Kit) -> Unit) {
    var name by rememberSaveable { mutableStateOf(original?.name.orEmpty()) }
    var mm by rememberSaveable { mutableStateOf((original?.parts?.mm ?: model.wheel).toString()) }
    var teeth by rememberSaveable { mutableStateOf((original?.parts?.teeth ?: 56).toString()) }
    var wheel by rememberSaveable { mutableStateOf(original?.wheel ?: Wheel.Graphite) }
    val diameter = mm.toIntOrNull() ?: 0
    val count = teeth.toIntOrNull() ?: 0
    val parts = if (diameter in 60..130 && count in 40..100) Parts(diameter, count) else null
    Page {
        Text(if (original == null) "New setup" else "Edit setup", style = title)
        if (original != null) Label("Changes apply to every board using this setup.")
        Panel {
            OutlinedTextField(name, { name = it.take(32) }, modifier = Modifier.fillMaxWidth(),
                label = { Text("Setup name") }, singleLine = true)
            NumberInput("Wheel size (mm)", mm) { mm = it }
            Label("60–130 mm")
            NumberInput("Pulley teeth", teeth) { teeth = it }
            Label("40–100 teeth")
            if (parts != null) {
                val difference = ((Setup(model, parts).factor - 1) * 100).roundToInt()
                Text(when {
                    difference > 0 -> "Reads $difference% farther than stock"
                    difference < 0 -> "Reads ${abs(difference)}% shorter than stock"
                    else -> "Reads the same as stock"
                }, style = heading)
            }
        }
        Panel {
            Text("Wheel color", style = heading)
            Label(wheel.name)
            for (row in Wheel.entries.chunked(4)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    row.forEach { color ->
                        Box(Modifier.size(52.dp).clip(CircleShape)
                            .semantics { contentDescription = color.name; selected = wheel == color }
                            .clickable(role = Role.RadioButton) { wheel = color }, contentAlignment = Alignment.Center) {
                            Box(Modifier.size(40.dp).background(color.paint, CircleShape), contentAlignment = Alignment.Center) {
                                if (color == wheel) Box(Modifier.size(20.dp).background(road, CircleShape)
                                    .border(3.dp, ink, CircleShape))
                            }
                        }
                    }
                }
            }
        }
        Action("Save setup", primary = true, enabled = name.isNotBlank() && parts != null) {
            val kit = Kit(name.trim(), requireNotNull(parts), wheel)
            save(if (original == null) kit else kit.copy(id = original.id))
        }
    }
}
