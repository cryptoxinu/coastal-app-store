package app.coastal.android

import android.Manifest.permission.*
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import app.coastal.board.*
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.font.FontWeight

private const val riskSummary = "Riding can seriously injure or kill you. Coastal’s battery, range, speed and routes can be wrong. " +
    "Trust what you see and feel, not the app."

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
private fun DocumentDialog(policies: Policies, id: String, close: () -> Unit) {
    val doc = policies.documents.first { it.id == id }
    AlertDialog(onDismissRequest = close, title = { Heading(doc.title, title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Label("Version ${doc.version} · Effective ${doc.effectiveDate}")
                DocumentBody(policies.text.getValue(id))
            }
        },
        confirmButton = { TextButton(close) { Text("Close", style = heading, color = ink) } })
}

/// A checkbox whose sentence names the document it's about. The name opens that document and is its own stop for
/// TalkBack. The rest of the row ticks the box.
@Composable
private fun Consent(before: String, name: String, after: String, checked: Boolean, read: () -> Unit, update: (Boolean) -> Unit) {
    // Kept on one line, so the part to tap is one shape.
    val shown = name.replace(' ', '\u00a0')
    val start = before.length
    var link by remember { mutableStateOf<Rect?>(null) }
    val density = LocalDensity.current
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).toggleable(checked, role = Role.Checkbox, onValueChange = update)
        .padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Checkbox(checked, onCheckedChange = null)
        Box(Modifier.weight(1f)) {
            Text(buildAnnotatedString {
                append(before)
                withStyle(SpanStyle(textDecoration = TextDecoration.Underline)) { append(shown) }
                append(after)
            }, onTextLayout = { link = it.getPathForRange(start, start + shown.length).getBounds() })
            link?.let {
                with(density) {
                    Box(Modifier.offset(it.left.toDp(), it.top.toDp()).size(it.width.toDp(), it.height.toDp())
                        .semantics { contentDescription = name }
                        .clickable(role = Role.Button, onClickLabel = "Read", onClick = read))
                }
            }
        }
    }
}

@Composable
fun AgreementScreen(policies: Policies, agreed: Boolean = false, close: () -> Unit = {}, decide: (Boolean, Boolean) -> Unit) {
    var terms by rememberSaveable { mutableStateOf(false) }
    var risks by rememberSaveable { mutableStateOf(false) }
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    val actions = @Composable {
        Action("I agree", primary = true, enabled = terms && risks) { decide(terms, risks) }
        // Only a rider who hasn't agreed can decline. For anyone else this is a second look, and leaving changes nothing.
        if (agreed) Quiet("Close", click = close) else Quiet("Not now") { decide(false, false) }
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
            for ((id, name) in listOf("privacy" to "Privacy", "health-data" to "Health data", "notices" to "Data sources"))
                TextButton({ open = id }, Modifier.heightIn(min = 48.dp), contentPadding = PaddingValues(horizontal = 12.dp)) {
                    Text(name, style = label, color = quiet, textDecoration = TextDecoration.Underline)
                }
        }
    }
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            Page {
                Text(riskSummary)
                Consent("I’m 18 or older and agree to the ", "Terms of Use", ".", terms, { open = "terms" }) { terms = it }
                Consent("I accept the risks in the ", "Risk Agreement",
                    " and, as it explains, give up the right to sue for the publisher’s ordinary negligence.", risks, { open = "safety" }) { risks = it }
                if (largeText) actions()
            }
        }
        if (!largeText) Footer { actions() }
    }
    open?.let { DocumentDialog(policies, it) { open = null } }
}

@Composable
fun LocationScreen(scan: Boolean, allow: () -> Unit, back: () -> Unit) {
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            Page {
                Heading(if (scan) "Find nearby boards" else "Save your route")
                Text(if (scan) "This version of Android needs precise location to search for boards. Searching doesn’t save a route."
                    else "Coastal uses precise location during your ride, even with the screen off. Routes stay on this phone unless you share or export them.")
            }
        }
        Footer {
            Action("Continue", true, click = allow)
            Quiet("Not now", click = back)
        }
    }
}

@Composable
fun DeleteDialog(all: Boolean, close: () -> Unit, erase: (Boolean) -> Unit) =
    Confirm(if (all) "Delete all Coastal data?" else "Delete all rides?",
        if (all) "Removes boards, setups, photos, rides, routes, settings, your agreement and backups on this phone. Copies you exported stay."
        else "Removes every saved ride and route from this phone. Boards and setups stay.",
        "Delete", "Cancel", close) { erase(all) }

/// Who published this build and how to reach them. A build from source names neither. Only an https link is ever opened.
class PublisherInfo(name: String, contact: String) {
    val name = name.trim().ifEmpty { null }
    val contact = contact.takeIf { it.startsWith("https://") && !Uri.parse(it).host.isNullOrEmpty() }

    /// Someone else's build may use another site, and must not send its riders looking on Reddit.
    private val onReddit = this.contact?.let { Uri.parse(it).host }?.let { it == "reddit.com" || it.endsWith(".reddit.com") } == true
    val messageLabel = if (onReddit) "Message us on Reddit" else "Contact the publisher"
    val messageNote = "For bugs and updates to the app, not board repairs. " + (if (onReddit) "Reddit" else "That website") + " receives what you send there. Leave out locations and serial numbers."

    companion object { val bundled = PublisherInfo(BuildConfig.PUBLISHER, BuildConfig.CONTACT) }
}

@Composable
private fun Contact(publisher: PublisherInfo) {
    val context = LocalContext.current
    var missing by remember { mutableStateOf(false) }
    publisher.name?.let { Item("Publisher", it) }
    val link = publisher.contact
    if (link == null) {
        Label("This build doesn’t name a contact.")
        return
    }
    Item(publisher.messageLabel) {
        try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) }
        catch (_: android.content.ActivityNotFoundException) { missing = true }
    }
    Label(publisher.messageNote)
    if (missing) Label("No browser found. Visit $link")
}

/// What was agreed to and when. It says what each box meant, since the words beside them have changed.
@Composable
private fun AgreementRecord(record: Agreement) {
    Column(Modifier.padding(bottom = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (record.adultAndTerms) Label("Checked · 18 or older and Terms of Use")
        if (record.acceptsRisk) Label("Checked · Risk Agreement")
        Label("Coastal ${record.version} · Build ${record.build}")
        for (doc in record.documents) {
            Label("${doc.title} · ${doc.id} · ${doc.version}", ink)
            Label("SHA-256 · ${doc.sha256}")
        }
    }
}

@Composable
fun PrivacyScreen(policies: Policies, garage: Garage, recording: Boolean, review: () -> Unit,
                  export: () -> Unit, erase: (Boolean) -> Unit, publisher: PublisherInfo = PublisherInfo.bundled) {
    val context = LocalContext.current
    val permissions = buildList {
        if (Build.VERSION.SDK_INT >= 31) add("Nearby devices for your board" to listOf(BLUETOOTH_SCAN, BLUETOOTH_CONNECT))
        add((if (Build.VERSION.SDK_INT < 31) "Precise location for search and routes" else "Precise location for routes") to
            listOf(ACCESS_FINE_LOCATION))
        if (Build.VERSION.SDK_INT >= 33) add("Ride notifications" to listOf(POST_NOTIFICATIONS))
    }
    fun states() = permissions.map { (_, needed) -> needed.all { context.allowed(it) } }
    var granted by remember { mutableStateOf(states()) }
    LifecycleResumeEffect(Unit) { granted = states(); onPauseOrDispose {} }
    var confirm by rememberSaveable { mutableStateOf<Boolean?>(null) }
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    var details by rememberSaveable { mutableStateOf(false) }
    Page {
        Section("Your data") {
            Spacer(Modifier.height(8.dp))
            Text("Your data stays on this phone unless you share it.")
            if (recording) Label("Finish your ride to export or delete.", caution)
            Item("Export data", enabled = !recording, click = export)
            Item("Delete all rides", danger = true, enabled = !recording) { confirm = false }
            Item("Delete all Coastal data", danger = true, enabled = !recording) { confirm = true }
        }
        Section("Permissions") {
            permissions.forEachIndexed { i, item -> Item(item.first, if (granted[i]) "Allowed" else "Not allowed") }
            Item("Android settings") {
                context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}")))
            }
        }
        Section("Legal") {
            for (doc in policies.documents) Item(doc.title) { open = doc.id }
            val record = garage.agreement
            if (record == null) Item("Your agreement", if (garage.declined) "Declined" else "None saved")
            else {
                val date = java.text.DateFormat.getDateInstance(java.text.DateFormat.MEDIUM).format(java.util.Date(record.acceptedAt))
                Item("Your agreement", date) { details = !details }
                if (details) AgreementRecord(record)
            }
            if (!recording) Item("Review terms", click = review)
        }
        Section("Contact") {
            Spacer(Modifier.height(8.dp))
            Contact(publisher)
        }
    }
    open?.let { DocumentDialog(policies, it) { open = null } }
    confirm?.takeUnless { recording }?.let { DeleteDialog(it, { confirm = null }, erase) }
}
