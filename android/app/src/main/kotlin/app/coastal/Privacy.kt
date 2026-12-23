package app.coastal.android

import android.Manifest.permission.*
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import app.coastal.board.*
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.font.FontWeight

private const val contact = ""

private const val riskSummary = "Riding an electric skateboard can seriously injure or kill you. " +
    "Coastal's battery, range, speed and routes can be wrong, and the app can stop or disconnect at any time. " +
    "Trust what you see and feel over the app. You use it at your own risk."

@Composable
private fun DocumentBody(markdown: String) {
    for (line in markdown.lineSequence().filter { it.isNotBlank() }) {
        val headingLine = line.startsWith("#")
        val content = line.trimStart('#', ' ').replace(Regex("^[-*] "), "• ")
        Text(buildAnnotatedString {
            content.split("**").forEachIndexed { index, part ->
                if (index % 2 == 1) withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append(part) }
                else append(part)
            }
        }, style = if (headingLine) heading else body)
    }
}

@Composable
fun DocumentLinks(policies: Policies, ids: List<String>) {
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    for (doc in policies.documents.filter { it.id in ids }) {
        TextButton({ open = doc.id }, modifier = Modifier.heightIn(min = 48.dp)) {
            Text(doc.title, color = ember, style = body, textDecoration = TextDecoration.Underline)
        }
        if (open == doc.id) {
            AlertDialog(onDismissRequest = { open = null }, title = { Text(doc.title) },
                text = {
                    Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Label("${doc.version} · ${doc.effectiveDate}")
                        DocumentBody(policies.text.getValue(doc.id))
                    }
                },
                confirmButton = { TextButton({ open = null }) { Text("Close") } })
        }
    }
}

@Composable
private fun Confirmation(text: String, checked: Boolean, update: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).toggleable(checked, role = Role.Checkbox,
        onValueChange = update).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Checkbox(checked, onCheckedChange = null)
        Text(text)
    }
}

private const val termsBox = "I am 18 or older, and I agree to the Terms of Use."
private const val riskBox = "I have read the Risk Agreement. I accept the risks of riding and give up the right to sue for injuries caused by the publisher's ordinary negligence, as that agreement explains."

@Composable
fun AgreementScreen(policies: Policies, decide: (Boolean, Boolean) -> Unit) {
    var terms by rememberSaveable { mutableStateOf(false) }
    var risks by rememberSaveable { mutableStateOf(false) }
    val ready = terms && risks
    Page {
        Panel {
            Text(riskSummary)
            DocumentLinks(policies, listOf("terms", "privacy", "safety"))
        }
        Panel {
            Confirmation(termsBox, terms) { terms = it }
            Confirmation(riskBox, risks) { risks = it }
        }
        if (!ready) Label("Tick both boxes to enable I agree.")
        Text("By tapping I agree, you accept the Terms of Use and the Risk Agreement.")
        Action("I agree", primary = true, enabled = ready) { decide(terms, risks) }
        TextButton({ decide(false, false) }, Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
            Text("Not now", style = heading, color = ink)
        }
        Label("The demo, help, export and deletion stay available.")
    }
}

@Composable
fun LocationScreen(scan: Boolean, allow: () -> Unit, back: () -> Unit) {
    Page {
        Panel {
            Text(if (scan) "Find nearby boards" else "Save your route", style = heading)
            Text(if (scan) "This version of Android needs precise location for a Bluetooth search. Searching doesn’t record a route."
                else "Coastal uses precise location to draw a route during your ride, even with the screen off. You can record without a route.")
            Text("Nothing leaves your phone unless you choose to share or export it.", color = quiet)
        }
        Action("Continue", true, click = allow)
        Action("Not now", click = back)
    }
}

@Composable
fun DeleteDialog(all: Boolean, close: () -> Unit, erase: (Boolean) -> Unit) {
    AlertDialog(onDismissRequest = close,
        title = { Text(if (all) "Delete all Coastal data?" else "Delete all rides?") },
        text = { Text(if (all) "This removes boards, setups, photos, rides, routes, settings, saved agreement and local backups. Copies you exported will stay."
            else "This removes every saved ride and route from this phone. Boards and setups will stay.") },
        confirmButton = { TextButton({ close(); erase(all) }) { Text("Delete", color = stop) } },
        dismissButton = { TextButton(close) { Text("Cancel") } })
}

@Composable
fun PrivacyScreen(policies: Policies, garage: Garage, recording: Boolean, review: () -> Unit,
                  export: () -> Unit, erase: (Boolean) -> Unit) {
    val context = LocalContext.current
    val permissions = buildList {
        if (Build.VERSION.SDK_INT >= 31) {
            add("Find nearby boards" to BLUETOOTH_SCAN)
            add("Connect to boards" to BLUETOOTH_CONNECT)
        }
        add((if (Build.VERSION.SDK_INT < 31) "Precise location for search and routes" else "Precise location for routes") to ACCESS_FINE_LOCATION)
        if (Build.VERSION.SDK_INT >= 33) add("Ride notifications" to POST_NOTIFICATIONS)
    }
    fun states() = permissions.map { context.allowed(it.second) }
    var granted by remember { mutableStateOf(states()) }
    LifecycleResumeEffect(Unit) { granted = states(); onPauseOrDispose {} }
    var confirm by rememberSaveable { mutableStateOf<Boolean?>(null) }
    Page {
        Panel {
            Text("On this phone", style = heading)
            Text("Coastal has no internet permission. It reads your board over Bluetooth. Only you can share a route or export your data. The recall link opens in your browser.")
            Label("Shared route files are removed on next launch. Damaged copies are kept for up to 30 days.")
            if (recording) Label("Finish the ride before exporting or deleting data.", caution)
            Action("Export data", primary = true, enabled = !recording, click = export)
            Label("One JSON file with boards, setups, rides, routes and your agreement. No Bluetooth addresses or serial numbers.")
        }
        Panel {
            Text("Permissions", style = heading)
            permissions.forEachIndexed { i, item ->
                Text(item.first)
                Label(if (granted[i]) "Allowed" else "Not allowed")
            }
            Action("Android settings") {
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
            }
        }
        Panel {
            Text("Documents", style = heading)
            val record = garage.agreement
            if (record == null) Label(if (garage.declined) "Declined" else "No agreement saved")
            else {
                Label("Agreed ${record.dateWithZone}")
                Label("Checked · $termsBox")
                Label("Checked · $riskBox")
                Label("Coastal ${record.version} · Build ${record.build}")
                var details by rememberSaveable { mutableStateOf(false) }
                Action(if (details) "Hide agreement record" else "Show agreement record") { details = !details }
                if (details) for (doc in record.documents) {
                    Text("${doc.title} · ${doc.id} · ${doc.version}")
                    Label("SHA-256 · ${doc.sha256}")
                }
            }
            if (!recording) Action("Review terms", click = review)
            DocumentLinks(policies, policies.documents.map { it.id })
            Text("Contact", style = heading)
            Text(contact.ifEmpty { "Contact details are pending for this preview." })
        }
        Panel {
            Text("Remove data", style = heading)
            Action("Delete all rides", danger = true, enabled = !recording) { confirm = false }
            Action("Delete all Coastal data", danger = true, enabled = !recording) { confirm = true }
        }
    }
    confirm?.takeUnless { recording }?.let { DeleteDialog(it, { confirm = null }, erase) }
}
