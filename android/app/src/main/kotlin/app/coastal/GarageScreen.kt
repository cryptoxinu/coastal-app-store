package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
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
private fun BoardRow(garage: Garage, board: Profile, recording: Boolean, choose: (Profile) -> Unit, edit: () -> Unit, forget: () -> Unit) {
    val current = board.id == garage.selected
    Row(Modifier.fillMaxWidth().heightIn(min = 72.dp).semantics { selected = current }
        .clickable(enabled = !recording, role = Role.RadioButton) { choose(board) }.padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        BoardArt(board, 60, Modifier.width(if (largeText || windowWidth < 360.dp) 52.dp else 76.dp).clearAndSetSemantics {},
            garage.kits.find { it.id == board.kit })
        Column(Modifier.weight(1f)) {
            Text(board.name, style = heading)
            Label(if (board.id == DEMO) "Demo" else board.shownModel?.title ?: "Unknown model")
        }
        if (current) CheckMark()
        if (!recording) {
            var menu by remember { mutableStateOf(false) }
            Box {
                IconButton({ menu = true }) { Icon(painterResource(R.drawable.more), "Options for ${board.name}") }
                DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text("Customize") }, onClick = {
                        menu = false
                        if (!current) choose(board)
                        edit()
                    })
                    DropdownMenuItem(text = { Text("Forget board", color = stopText) }, onClick = {
                        menu = false
                        forget()
                    })
                }
            }
        }
    }
}

@Composable
private fun UnitsRow(choice: Boolean?, pick: (Boolean?) -> Unit) {
    val names = listOf(null to "Phone region", false to "Miles", true to "Kilometers")
    var open by remember { mutableStateOf(false) }
    Box {
        Item("Units", names.first { it.first == choice }.second) { open = true }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            for ((value, name) in names) DropdownMenuItem(text = { Text(name) }, onClick = {
                open = false
                pick(value)
            }, modifier = Modifier.semantics { selected = value == choice },
                trailingIcon = { if (value == choice) CheckMark() })
        }
    }
}

@Composable
fun GarageScreen(garage: Garage, recording: Boolean, choose: (Profile) -> Unit, edit: () -> Unit,
                 find: () -> Unit, routes: () -> Unit, save: (Garage) -> Unit, forget: (String) -> Unit = {},
                 privacy: () -> Unit = {}, help: () -> Unit = {}) {
    var removing by remember { mutableStateOf<Profile?>(null) }
    removing?.takeUnless { recording }?.let { board -> ForgetBoard(board.name, { removing = null }) { forget(board.id) } }
    Page {
        Heading("Garage", title)
        if (recording) Label("Finish your ride to switch boards or save routes.", caution)
        Section("Boards") {
            garage.boards.sortedByDescending { it.id == garage.selected }.forEach { board ->
                key(board.id) { BoardRow(garage, board, recording, choose, edit) { removing = board } }
            }
            Item("Add board", enabled = !recording, click = find)
            if (garage.boards.isEmpty()) Item("Try the demo", enabled = !recording) { choose(demoBoard) }
        }
        Section("Riding") {
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp)
                .toggleable(garage.routes, enabled = !recording, role = Role.Switch) { routes() }.padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Column(Modifier.weight(1f)) {
                    Text("Save routes", color = if (recording) quiet else ink)
                    Label("Uses precise location during rides")
                }
                Switch(garage.routes, onCheckedChange = null, enabled = !recording)
            }
            UnitsRow(garage.metric) { save(garage.copy(metric = it)) }
        }
        Section("More") {
            Item("Settings and privacy", click = privacy)
            Item("How to pair", click = help)
        }
    }
}
