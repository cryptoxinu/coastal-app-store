package app.coastal.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.*
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.semantics.heading as markHeading
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import app.coastal.board.*
import app.coastal.core.*
import android.graphics.BitmapFactory
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale

val road = Color(0xff0c0d0f)
val surface = Color(0xff1b1c1e)
val raised = Color(0xff26282b)
val ink = Color.White
val line = ink.copy(alpha = 0.08f)
val quiet = Color(0xffb3b3b3)
val ember = Color(0xffff671d)
val charge = Color(0xff00c7be)
val caution = Color(0xffffd60a)
val stop = Color(0xffff453a)
// `stop` is too dark for text on a raised button or a dialog. This reads at 4.5:1 or better on every surface.
val stopText = Color(0xffff5a50)
val onEmber = Color.Black
val Wheel.paint get() = listOf(Color(0xff46494e), ember, ink, charge, Color(0xff5499ff),
    Color(0xffff759d), Color(0xffa7db58), Color(0xffba89ee))[ordinal]

val lead = TextStyle(fontSize = 62.sp, fontWeight = FontWeight.Bold, fontFeatureSettings = "tnum")
val title = lead.copy(fontSize = 28.sp)
val heading = lead.copy(fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
val body = heading.copy(fontWeight = FontWeight.Normal, letterSpacing = 0.sp)
val label = heading.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium)
val windowWidth: Dp @Composable get() = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.width.toDp() }
val windowHeight: Dp @Composable get() = with(LocalDensity.current) { LocalWindowInfo.current.containerSize.height.toDp() }
val largeText: Boolean @Composable get() = LocalDensity.current.fontScale > 1.35f

fun metric(choice: Boolean?) = choice ?: (Locale.getDefault().country !in setOf("US", "GB", "LR", "MM"))
fun unit(choice: Boolean?) = if (metric(choice)) "km" else "mi"
fun number(miles: Double, choice: Boolean?) = "%.1f".format(if (metric(choice)) miles * 1.609344 else miles)
fun formatDistance(miles: Double, choice: Boolean?) = "${number(miles, choice)} ${unit(choice)}"
fun elapsed(seconds: Double): String {
    val minutes = seconds.toInt() / 60
    return when {
        minutes == 0 -> "${seconds.toInt()} sec"
        minutes < 60 -> "$minutes min"
        minutes % 60 == 0 -> "${minutes / 60} hr"
        else -> "${minutes / 60} hr ${minutes % 60} min"
    }
}

internal val palette = darkColorScheme(primary = ember, onPrimary = onEmber, surface = surface,
    background = road, onBackground = ink, onSurface = ink, surfaceVariant = raised,
    onSurfaceVariant = quiet, outline = quiet, error = stop, surfaceContainerLow = surface,
    surfaceContainer = raised, surfaceContainerHigh = raised, surfaceContainerHighest = raised)

@Composable
fun CoastalTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = palette) {
        CompositionLocalProvider(LocalContentColor provides ink) { ProvideTextStyle(body, content) }
    }
}

@Composable
fun Page(align: Alignment.Horizontal = Alignment.Start, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 16.dp),
        horizontalAlignment = align, verticalArrangement = Arrangement.spacedBy(16.dp), content = content)
}

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(22.dp)
    Column(modifier.fillMaxWidth().background(surface, shape).border(1.dp, line, shape).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
}

@Composable
fun Label(text: String, color: Color = quiet) = Text(text, style = label, color = color)

/// A title TalkBack can jump to.
@Composable
fun Heading(text: String, style: TextStyle = heading, color: Color = Color.Unspecified) =
    Text(text, Modifier.semantics { markHeading() }, style = style, color = color)

/// The same figure as TalkBack should say it. It reads "→" as a symbol and skips a lone dash.
fun spokenFigure(text: String) = if (text == "—") "Unavailable" else text.replace(" → ", " to ")

@Composable
fun Figure(text: String, modifier: Modifier = Modifier, align: TextAlign = TextAlign.Start) = Text(text,
    if (spokenFigure(text) == text) modifier else modifier.semantics { contentDescription = spokenFigure(text) },
    style = heading, textAlign = align)

/// `spoken` names the button when its words alone don't say which thing it acts on.
@Composable
fun Action(text: String, primary: Boolean = false, enabled: Boolean = true, danger: Boolean = false, spoken: String? = null,
           click: () -> Unit) {
    Button(click, Modifier.fillMaxWidth().heightIn(min = 56.dp), enabled = enabled,
        shape = RoundedCornerShape(18.dp), colors = ButtonDefaults.buttonColors(
            containerColor = if (primary) ember else raised,
            disabledContainerColor = surface, disabledContentColor = quiet,
            contentColor = when { primary -> onEmber; danger -> stopText; else -> ink }
        ), contentPadding = PaddingValues(12.dp)) {
        Text(text, if (spoken == null) Modifier else Modifier.semantics { contentDescription = spoken }, style = heading)
    }
}

/// The way out beside a main action. Words only, so it never competes with one.
@Composable
fun Quiet(text: String, danger: Boolean = false, enabled: Boolean = true, click: () -> Unit) {
    TextButton(click, Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = enabled, shape = RoundedCornerShape(18.dp)) {
        Text(text, style = heading, color = when { !enabled -> quiet; danger -> stopText; else -> ink })
    }
}

/// Rows that belong together, under a small name.
@Composable
fun Section(name: String, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        Heading(name, label, quiet)
        content()
    }
}

/// A row in a list, to tap when `click` is given. Its value sits at the end, or under its name when text is large.
@Composable
fun Item(name: String, value: String? = null, enabled: Boolean = true, danger: Boolean = false, click: (() -> Unit)? = null) {
    val color = when { !enabled -> quiet; danger -> stopText; else -> ink }
    val row = Modifier.fillMaxWidth().heightIn(min = 56.dp)
        .then(if (click == null) Modifier.semantics(mergeDescendants = true) {}
            else Modifier.clickable(enabled = enabled, role = Role.Button, onClick = click)).padding(vertical = 8.dp)
    if (largeText) Column(row, verticalArrangement = Arrangement.Center) {
        Text(name, color = color)
        if (value != null) Text(value, color = quiet)
    } else Row(row, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        // The name wraps before the value does, so a short value never breaks mid-word.
        Text(name, Modifier.weight(1f), color = color)
        if (value != null) Text(value, Modifier.widthIn(max = 160.dp), color = quiet, textAlign = TextAlign.End)
    }
}

/// Asks before something is removed.
@Composable
fun Confirm(question: String, detail: String, yes: String, no: String, close: () -> Unit, act: () -> Unit) {
    AlertDialog(onDismissRequest = close, title = { Text(question, style = heading) },
        text = { Text(detail, Modifier.verticalScroll(rememberScrollState()), style = body) },
        confirmButton = { TextButton({ close(); act() }) { Text(yes, style = heading, color = stopText) } },
        dismissButton = { TextButton(close) { Text(no, style = heading, color = ink) } })
}

/// `live` has TalkBack say the value again whenever it changes.
@Composable
fun Detail(name: String, value: String, live: Boolean = false) {
    val spoken = Modifier.semantics(mergeDescendants = true) { if (live) liveRegion = LiveRegionMode.Polite }
    if (largeText) Column(spoken.padding(vertical = 8.dp)) { Label(name); Figure(value) }
    else Row(spoken.fillMaxWidth().heightIn(min = 48.dp).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Label(name)
        Figure(value, Modifier.weight(1f), TextAlign.End)
    }
}

@Composable
fun Choices(items: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    Column {
        items.forEachIndexed { i, item ->
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .semantics { this.selected = selected == i }.clickable(role = Role.RadioButton) { onSelect(i) }
                .padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(item, Modifier.weight(1f), style = body)
                if (i == selected) CheckMark()
            }
        }
    }
}

/// The three dots at the end of a row. The dots themselves line up with the edge of the page.
@Composable
fun MoreButton(name: String, enabled: Boolean = true, click: () -> Unit) =
    IconButton(click, Modifier.offset(x = 12.dp), enabled = enabled) { Icon(painterResource(R.drawable.more), name) }

/// The row it sits in says that it's selected.
@Composable
fun CheckMark() = Icon(painterResource(R.drawable.check), null, tint = ember)

@Composable
fun Footer(modifier: Modifier = Modifier, arrange: Arrangement.Vertical = Arrangement.spacedBy(8.dp),
           content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().background(road).padding(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = arrange, content = content)
}

@Composable
fun BoardArt(profile: Profile, height: Int, modifier: Modifier = Modifier, kit: Kit? = null) {
    val context = LocalContext.current

    val photo by produceState<androidx.compose.ui.graphics.ImageBitmap?>(null, profile.photo, profile.finish) {
        value = profile.photo?.takeIf { profile.finish == Finish.Photo && File(it).name == it }?.let {
            withContext(Dispatchers.IO) { BitmapFactory.decodeFile(File(context.noBackupFilesDir, it).path)?.asImageBitmap() }
        }
    }
    val model = profile.shownModel
    if (model == null) {
        Box(modifier.fillMaxWidth().height(height.dp), contentAlignment = Alignment.Center) {
            Canvas(Modifier.fillMaxWidth(.78f).height(76.dp).semantics { contentDescription = "Unknown model" }) {
                val w = minOf(size.width, size.height * 3.8f)
                val h = w / 3.8f
                val x = center.x - w / 2
                val y = center.y
                for (axle in listOf(.14f, .86f)) {
                    for (side in listOf(-.5f, .30f)) {
                        drawRoundRect(quiet, Offset(x + w * axle - h * .14f, y + h * side),
                            Size(h * .28f, h * .2f), CornerRadius(h * .05f))
                    }
                }
                val deck = Path().apply {
                    moveTo(x, y)
                    for (side in listOf(-1, 1)) {
                        val edge = y + side * h * .32f
                        val start = if (side < 0) x else x + w
                        val length = -side * w
                        cubicTo(start, edge, start + length * .1f, y + side * h * .2f, start + length * .25f, edge)
                        cubicTo(start + length * .4f, edge, start + length * .6f, edge, start + length * .75f, edge)
                        cubicTo(start + length * .9f, y + side * h * .2f, start + length, edge, start + length, y)
                    }
                    close()
                }
                drawPath(deck, quiet, style = Stroke(minOf(2.dp.toPx(), h * .06f)))
            }
        }
        return
    }
    val camo = model.mini && profile.finish == Finish.Camo
    val art = when {
        model == BoardModel.MiniX -> R.drawable.board_mini_x_top to R.drawable.board_mini_x_under
        model == BoardModel.MiniS -> R.drawable.board_mini_s_top to R.drawable.board_mini_s_under
        model == BoardModel.Plus -> R.drawable.board_plus_top to R.drawable.board_plus_under
        model == BoardModel.Stealth -> R.drawable.board_stealth_top to R.drawable.board_stealth_under
        else -> R.drawable.board_dual_plus_top to R.drawable.board_dual_plus_under
    }
    Crossfade(profile.underside, modifier.fillMaxWidth().height(height.dp),
        animationSpec = tween(280), label = "Board") { underside ->
        val image = photo
        val description = "${model.title}, " + if (underside) "underside" else "top"
        when {
            camo -> Camo(underside, kit?.parts ?: Setup(model).fitted, kit?.wheel ?: Wheel.Graphite, Modifier.fillMaxSize())
            !underside && profile.finish == Finish.Photo && image != null ->
                Image(image, "My board photo", Modifier.fillMaxSize(), filterQuality = FilterQuality.Medium)
            else -> Image(ImageBitmap.imageResource(if (underside) art.second else art.first), description,
                Modifier.fillMaxSize(), filterQuality = FilterQuality.Medium)
        }
    }
}
