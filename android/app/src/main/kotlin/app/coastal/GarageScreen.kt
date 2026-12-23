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

@Composable
fun GarageScreen(garage: Garage, recording: Boolean, choose: (Profile) -> Unit, edit: () -> Unit,
                 find: () -> Unit, routes: () -> Unit, save: (Garage) -> Unit, forget: (String) -> Unit = {},
                 privacy: () -> Unit = {}) {
    var removing by remember { mutableStateOf<Profile?>(null) }
    removing?.takeUnless { recording }?.let { board ->
        AlertDialog(onDismissRequest = { removing = null }, title = { Text("Forget ${board.name}?") },
            text = { Text("Remove the saved board and its settings. Your rides and wheel setups will stay.") },
            confirmButton = { TextButton(onClick = { removing = null; forget(board.id) }) {
                Text("Forget board", color = stop)
            } }, dismissButton = { TextButton(onClick = { removing = null }) { Text("Keep board") } })
    }
    Page {
        Text("Garage", style = title)
        if (recording) Label("Finish your ride before switching boards or changing route recording.", caution)
        Panel {
            Text("Boards", style = heading)
            garage.boards.sortedByDescending { it.id == garage.selected }.forEach { board ->
                Row(Modifier.fillMaxWidth().heightIn(min = 72.dp).clip(RoundedCornerShape(16.dp))
                    .background(if (board.id == garage.selected) raised else Color.Transparent)
                    .clickable(enabled = !recording) { choose(board) }.padding(8.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    BoardArt(board, 60, Modifier.width(if (largeText || windowWidth < 360.dp) 52.dp else 76.dp), garage.kits.find { it.id == board.kit })
                    Column(Modifier.weight(1f)) {
                        Text(board.name, style = heading)
                        Label(if (board.id == DEMO) "Demo" else board.shownModel?.title ?: "Unknown model")
                    }
                    if (board.id == garage.selected) CheckMark()
                    if (!recording) key(board.id) {
                        var menu by remember { mutableStateOf(false) }
                        Box {
                            IconButton({ menu = true }) {
                                Icon(painterResource(R.drawable.more), "Options for ${board.name}")
                            }
                            DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                                DropdownMenuItem(text = { Text("Customize") }, onClick = {
                                    menu = false
                                    if (board.id != garage.selected) choose(board)
                                    edit()
                                })
                                DropdownMenuItem(text = { Text("Remove board", color = stop) }, onClick = {
                                    menu = false
                                    removing = board
                                })
                            }
                        }
                    }
                }
            }
            Action("Connect a board", enabled = !recording, click = find)
        }
        Action("Settings and privacy", click = privacy)
        Panel {
            Text("Riding", style = heading)
            Text("Save routes on this phone with precise location during a ride.", color = quiet)
            Action(if (garage.routes) "Turn routes off" else "Turn routes on", enabled = !recording, click = routes)
            Label("Demo rides use simulated readings and stop when you leave the app.")
        }
        Panel {
            Text("Units", style = heading)
            val choices = listOf(null, false, true)
            Choices(listOf("Phone region", "Miles", "Kilometers"), choices.indexOf(garage.metric)) {
                save(garage.copy(metric = choices[it]))
            }
        }
        Panel {
            Text("Help", style = heading)
            Text("To pair, turn on the board and press its power button 5 times quickly. Look for a flashing blue light.")
            Text("Coastal reads your board. Use the remote to change ride mode.", color = quiet)
            var guide by remember { mutableStateOf(false) }
            Action(if (guide) "Close remote guide" else "Remote guide") { guide = !guide }
            if (guide) {
                Text("Check the connection", style = heading)
                Text("The remote’s connection light is solid blue when it’s paired and connected.")
                Label("Coastal can’t check this for you.")
                Text("Pair a new remote", style = heading)
                Text("1. Park the board and turn both on.")
                Text("2. Press the remote’s button 5 times quickly.")
                Text("3. Press the board’s power button 5 times quickly.")
                Text("4. Wait for solid blue.")
                Text("Change mode", style = heading)
                Text("Stop completely. Tap the remote’s button 3 times. The beeps count the mode.")
            }
        }
    }
}
