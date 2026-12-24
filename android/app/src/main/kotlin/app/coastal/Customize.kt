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
import androidx.compose.ui.text.style.TextAlign
import kotlin.math.abs
import kotlin.math.roundToInt

private val inputShape = RoundedCornerShape(18.dp)

@Composable
private fun Preview(board: Profile, kit: Kit?, flip: () -> Unit) {
    val compact = largeText || windowHeight < 700.dp
    Box(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) {
        BoardArt(board, if (compact) 104 else 168, Modifier.padding(end = 32.dp), kit)
        IconButton(flip, Modifier.align(Alignment.CenterEnd).background(raised, CircleShape)) {
            Icon(painterResource(R.drawable.flip), if (board.underside) "Show top" else "Show underside")
        }
    }
}

@Composable
private fun LookPicker(board: Profile, kit: Kit?, update: (Profile) -> Unit, photo: () -> Unit) {
    val looks = buildList {
        add(Finish.Stock to "Stock")
        if (board.shownModel?.mini == true) add(Finish.Camo to "Orange camo")
        add(Finish.Photo to "Your photo")
    }
    Panel {
        Heading("Look")
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp), maxItemsInEachRow = if (largeText) 1 else looks.size) {
            for ((look, name) in looks) {
                val chosen = board.finish == look
                val shape = RoundedCornerShape(16.dp)
                Column(Modifier.weight(1f).clip(shape).background(raised).border(1.dp, if (chosen) ember else line, shape)
                    .semantics { selected = chosen }.clickable(role = Role.RadioButton) {
                        if (look == Finish.Photo && board.photo == null) photo()
                        else update(board.copy(finish = look, underside = look == Finish.Camo))
                    }.padding(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (look == Finish.Photo && board.photo == null) {
                        Icon(painterResource(R.drawable.photo), null, Modifier.height(60.dp).width(28.dp), tint = quiet)
                    } else BoardArt(board.copy(finish = look, underside = look == Finish.Camo), 60, Modifier.clearAndSetSemantics {}, kit)
                    Text(name, Modifier.fillMaxWidth(), style = label, textAlign = TextAlign.Center,
                        minLines = if (!largeText && (windowWidth < 390.dp || LocalDensity.current.fontScale > 1f)) 2 else 1,
                        color = if (chosen) ember else ink)
                }
            }
        }
        if (board.photo != null) Action("Replace photo", click = photo)
    }
}

@Composable
private fun KitRow(name: String, parts: Parts, wheel: Wheel, chosen: Boolean, select: () -> Unit,
                   actions: Map<String, () -> Unit> = emptyMap()) {
    var expanded by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(if (chosen) raised else surface),
        verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).heightIn(min = 56.dp).semantics { selected = chosen }
            .clickable(role = Role.RadioButton, onClick = select).padding(12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(24.dp).background(wheel.paint, CircleShape).border(1.dp, quiet, CircleShape)
                .semantics { contentDescription = wheel.name })
            Column(Modifier.weight(1f)) {
                Text(name, style = heading)
                Label(parts.detail)
            }
            if (chosen) CheckMark()
        }
        if (actions.isNotEmpty()) Box {
            IconButton({ expanded = true }) { Icon(painterResource(R.drawable.more), "Options for $name") }
            DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
                for ((label, action) in actions) DropdownMenuItem(text = { Text(label) }, onClick = {
                    expanded = false
                    action()
                })
            }
        }
    }
}

@Composable
private fun Adjustment(name: String, value: Float, spoken: String, range: ClosedFloatingPointRange<Float>, update: (Float) -> Unit) {
    val slider = remember(range) { SliderState(value, 0, range) }
    Slider(slider, {
        slider.value = it
        update(it)
    }, modifier = Modifier.semantics {
        contentDescription = name
        // Without this TalkBack says how far along the track the thumb is.
        stateDescription = spoken
    }, colors = SliderDefaults.colors(activeTrackColor = ember, inactiveTrackColor = raised, thumbColor = ember))
}

@Composable
fun YourBoard(garage: Garage, board: Profile, update: (Profile) -> Unit, photo: () -> Unit,
              edit: (Kit?) -> Unit, save: () -> Unit, library: (Garage) -> Unit = {}) {
    val kit = garage.kits.find { it.id == board.kit }
    val setup = board.setup(kit?.parts)
    var remove by remember { mutableStateOf<Kit?>(null) }
    var pickModel by rememberSaveable { mutableStateOf(false) }
    var advanced by rememberSaveable { mutableStateOf(false) }
    val keyboard = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    Column(Modifier.fillMaxSize()) {
        if (!keyboard) {
            Preview(board, kit) { update(board.copy(underside = !board.underside)) }
            if (setup != null) Box(Modifier.padding(horizontal = 20.dp)) {
                Label("${kit?.name ?: "Stock"} · ${setup.fitted.detail}")
            }
        }
        Box(Modifier.weight(1f)) {
            Page {
                if (garage.board?.model == null) Panel {
                    Heading("Choose your model")
                    Choices(BoardModel.entries.map { it.title }, BoardModel.entries.indexOf(board.model)) {
                        update(board.copy(model = BoardModel.entries[it], finish = Finish.Stock))
                    }
                }
                if (setup != null) {
                    LookPicker(board, kit, update, photo)
                    Panel {
                        Heading("Wheels & pulley")
                        KitRow("Stock", Setup(setup.model).fitted, Wheel.Graphite, kit == null, { update(board.copy(kit = null)) })
                        for (item in garage.kits) key(item.id) {
                            KitRow(item.name, item.parts, item.wheel, item.id == kit?.id, { update(board.copy(kit = item.id)) },
                                linkedMapOf("Edit" to { edit(item) }, "Duplicate" to {
                                    val copy = garage.duplicate(item)
                                    library(garage.save(copy))
                                    update(board.copy(kit = copy.id))
                                }, "Delete" to { remove = item }))
                        }
                        Action("New setup") { edit(null) }
                    }
                }
                Panel {
                    OutlinedTextField(board.name, { update(board.copy(name = it.take(32))) },
                        modifier = Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true, shape = inputShape)
                    Label("Only on this phone")
                    Detail("Model", board.shownModel?.label ?: "Unknown")
                    if (garage.board?.model != null) {
                        Action(if (pickModel) "Close model choices" else "Choose model") { pickModel = !pickModel }
                        if (pickModel) {
                            Label("Your board reports ${board.model?.label}. Your choice changes the picture, speed, distance and range on this phone.")
                            val options = listOf<BoardModel?>(null) + BoardModel.entries
                            Choices(options.map { it?.title ?: "Automatic" }, options.indexOf(board.modelOverride)) { index ->
                                val chosen = options[index]
                                val mini = (chosen ?: board.model)?.mini == true
                                update(board.copy(modelOverride = chosen,
                                    finish = if (!mini && board.finish == Finish.Camo) Finish.Stock else board.finish))
                            }
                        }
                    }
                    Label("Reserve · ${board.reserve}%")
                    Adjustment("Battery reserve", board.reserve.toFloat(), "${board.reserve} percent", 0f..50f) { update(board.copy(reserve = it.roundToInt())) }
                }
                if (setup != null) Panel {
                    Action(if (advanced) "Hide advanced" else "Advanced") { advanced = !advanced }
                    if (advanced) key(setup.key) {
                        Text("Distance calibration · ${(setup.calibration * 100).roundToInt()}%", style = heading)
                        Label("Adjust if distances read long or short.")
                        Adjustment("Distance calibration", setup.calibration.toFloat(), "${(setup.calibration * 100).roundToInt()} percent", 0.6f..1.5f) {
                            update(board.copy(calibration = board.calibration + (setup.key to (it * 100).roundToInt() / 100.0)))
                        }
                    }
                }
            }
        }
        Footer { Action("Save board", primary = true, enabled = board.name.isNotBlank() && setup != null, click = save) }
    }
    remove?.let { item ->
        AlertDialog(onDismissRequest = { remove = null }, title = { Text("Delete ${item.name}?") },
            text = { Text("Boards using this setup return to stock. Saved rides keep their measurements.") },
            confirmButton = { TextButton(onClick = {
                library(garage.remove(item))
                if (item.id == board.kit) update(board.copy(kit = null))
                remove = null
            }) { Text("Delete", color = stopText) } },
            dismissButton = { TextButton(onClick = { remove = null }) { Text("Cancel") } })
    }
}

@Composable
private fun NumberInput(name: String, value: String, bounds: IntRange, update: (String) -> Unit) {
    val current = value.toIntOrNull() ?: 0
    Label("$name · ${bounds.first}–${bounds.last}")
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        IconButton({ update((current - 1).coerceIn(bounds).toString()) },
            Modifier.background(raised, CircleShape), enabled = current > bounds.first) {
            Icon(painterResource(R.drawable.minus), "Decrease $name")
        }
        OutlinedTextField(value, { if (it.length <= 3 && it.all(Char::isDigit)) update(it) },
            modifier = Modifier.weight(1f).semantics { contentDescription = name },
            textStyle = heading.copy(textAlign = androidx.compose.ui.text.style.TextAlign.Center),
            isError = current !in bounds, shape = inputShape, singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
        IconButton({ update((current + 1).coerceIn(bounds).toString()) },
            Modifier.background(raised, CircleShape), enabled = current < bounds.last) {
            Icon(painterResource(R.drawable.add), "Increase $name")
        }
    }
}

@Composable
fun SetupEditor(board: Profile, original: Kit?, save: (Kit) -> Unit) {
    val model = board.shownModel ?: return
    var name by rememberSaveable { mutableStateOf(original?.name.orEmpty()) }
    var mm by rememberSaveable { mutableStateOf((original?.parts?.mm ?: model.wheel).toString()) }
    var teeth by rememberSaveable { mutableStateOf((original?.parts?.teeth ?: 56).toString()) }
    var wheel by rememberSaveable { mutableStateOf(original?.wheel ?: Wheel.Graphite) }
    var under by rememberSaveable { mutableStateOf(board.underside || model.mini) }
    val diameter = mm.toIntOrNull() ?: 0
    val count = teeth.toIntOrNull() ?: 0
    val parts = if (diameter in 60..130 && count in 40..100) Parts(diameter, count) else null
    val current = parts ?: original?.parts ?: Setup(model).fitted
    val preview = Kit(name.trim(), current, wheel, original?.id ?: "preview")
    val keyboard = WindowInsets.ime.getBottom(LocalDensity.current) > 0
    Column(Modifier.fillMaxSize()) {
        if (!keyboard) {
            if (model.mini) Preview(board.copy(finish = Finish.Camo, underside = under), preview) { under = !under }
            else WheelPreview(current, wheel)
        }
        Box(Modifier.weight(1f)) {
            Page {
                if (original != null) Label("Changes apply to every board using this setup.")
                Panel {
                    OutlinedTextField(name, { name = it.take(32) }, modifier = Modifier.fillMaxWidth(),
                        label = { Text("Setup name") }, singleLine = true, shape = inputShape)
                    NumberInput("Wheel size (mm)", mm, 60..130) { mm = it }
                    NumberInput("Pulley teeth", teeth, 40..100) { teeth = it }
                    if (parts != null) {
                        val difference = ((Setup(model, parts).factor - 1) * 100).roundToInt()
                        Text(when {
                            difference > 0 -> "Reads $difference% farther than stock"
                            difference < 0 -> "Reads ${abs(difference)}% shorter than stock"
                            else -> "Same speed and distance as stock"
                        }, style = heading)
                    }
                }
                Panel {
                    Heading("Wheel color · ${wheel.name}")
                    for (row in Wheel.entries.chunked(4)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            row.forEach { color ->
                                Box(Modifier.size(52.dp).clip(CircleShape)
                                    .semantics { contentDescription = color.name; selected = wheel == color }
                                    .clickable(role = Role.RadioButton) { wheel = color }, contentAlignment = Alignment.Center) {
                                    Box(Modifier.size(40.dp).background(color.paint, CircleShape), contentAlignment = Alignment.Center) {
                                        if (color == wheel) Icon(painterResource(R.drawable.check), null,
                                            tint = if (color == Wheel.Graphite) ink else onEmber)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        Footer {
            if (name.isBlank()) Label("Name this setup to save it")
            else if (parts == null) Label("Check the wheel size and pulley teeth.", caution)
            Action("Save setup", primary = true, enabled = name.isNotBlank() && parts != null) {
                save(original?.copy(name = name.trim(), parts = current, wheel = wheel) ?: Kit(name.trim(), current, wheel))
            }
        }
    }
}

@Composable
private fun WheelPreview(parts: Parts, wheel: Wheel) {
    Canvas(Modifier.fillMaxWidth().height(if (largeText) 92.dp else 140.dp)
        .semantics { contentDescription = "${wheel.name} wheel, ${parts.detail}" }) {
        val radius = size.height * .48f * parts.mm / 130
        val hub = radius * .55f * parts.teeth / 68
        drawCircle(wheel.paint, radius)
        drawCircle(quiet, hub)
        for (i in 0 until parts.teeth) {
            val angle = 2 * Math.PI * i / parts.teeth
            val direction = androidx.compose.ui.geometry.Offset(kotlin.math.cos(angle).toFloat(), kotlin.math.sin(angle).toFloat())
            drawLine(quiet, center + direction * hub, center + direction * (hub + 2.dp.toPx()), 1.dp.toPx())
        }
        drawCircle(raised, hub * .75f)
        drawCircle(quiet, 6.dp.toPx())
        drawCircle(road, 4.dp.toPx())
    }
}
