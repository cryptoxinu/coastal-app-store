package app.coastal.android

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.coastal.core.*

/// The blue of the board's and the remote's own light.
private val signal = Wheel.Blue.paint
private val metal = Brush.verticalGradient(listOf(Wheel.Graphite.paint, raised))

/// One moment of quick presses, then of the light that answers them.
data class Press(val count: Int, val down: Boolean = false, val lit: Boolean = false) {
    companion object {
        private const val LIGHT = 5
        const val BEAT = 0.4f
        fun beats(presses: Int) = presses + LIGHT

        /// `turn` runs from 0 to 1. At 1 the presses are done and the light is on.
        fun at(turn: Float, presses: Int): Press {
            val beat = turn * beats(presses)
            val index = beat.toInt().coerceAtMost(beats(presses) - 1)
            if (index >= presses) return Press(presses, lit = (index - presses) % 2 == 0)
            return Press(index + 1, down = beat - index < 0.45f)
        }
    }
}

@Composable
private fun pressing(presses: Int): Press {
    val turn = turning(Press.beats(presses) * Press.BEAT, 1f, motion)
    val now by remember(turn, presses) { derivedStateOf { Press.at(turn.value, presses) } }
    return now
}

/// What is pressed, with a dot under it for each press.
@Composable
private fun Presses(presses: Int, dot: Dp, gap: Dp, button: @Composable (Press, Modifier) -> Unit) {
    val now = pressing(presses)
    val scale by animateFloatAsState(if (now.down) 0.9f else 1f, tween(120), label = "Press")
    Column(Modifier.clearAndSetSemantics {}, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(gap)) {
        button(now, Modifier.graphicsLayer { scaleX = scale; scaleY = scale })
        Row(horizontalArrangement = Arrangement.spacedBy(dot)) {
            repeat(presses) { Box(Modifier.size(dot).background(if (it < now.count) ink else ink.copy(alpha = 0.2f), CircleShape)) }
        }
    }
}

/// The board's power button: five quick presses, then the blue light. Its place differs by board, so it stands alone.
@Composable
fun PowerPress(size: Dp) = Presses(5, size * 0.13f, size * 0.2f) { now, press ->
    PowerButton(size, press, signal.takeIf { now.lit })
}

private fun DrawScope.shine(color: Color, center: Offset, radius: Float) =
    drawCircle(Brush.radialGradient(listOf(color.copy(alpha = 0.6f), Color.Transparent), center, radius), radius, center)

@Composable
private fun PowerButton(size: Dp, modifier: Modifier = Modifier, glow: Color? = null) = Canvas(modifier.size(size)) {
    val width = this.size.width
    val radius = width / 2
    if (glow != null) shine(glow, center, radius * 1.6f)
    drawCircle(metal, radius)
    val edge = width * 0.035f
    drawCircle(glow ?: ink.copy(alpha = 0.25f), radius - edge / 2, style = Stroke(edge))
    val mark = width * 0.16f
    val pen = Stroke(width * 0.05f, cap = StrokeCap.Round)
    drawArc(ink, -52f, 284f, false, center - Offset(mark, mark), Size(mark * 2, mark * 2), style = pen)
    drawLine(ink, center - Offset(0f, mark * 1.25f), center - Offset(0f, mark * 0.2f), pen.width, StrokeCap.Round)
}

/// The hand remote: thumb wheel at the side, its light, and the one button.
@Composable
private fun Remote(height: Dp, light: Color? = null, down: Boolean = false) = Canvas(Modifier.size(height * 0.56f, height)) {
    val w = size.width
    val h = size.height
    val edge = Stroke(1.5.dp.toPx())
    val line = ink.copy(alpha = 0.3f)
    val wheel = Offset(w * 0.72f, h * 0.12f)
    val round = Size(w * 0.28f, h * 0.32f)
    drawRoundRect(Wheel.Graphite.paint, wheel, round, CornerRadius(w * 0.1f))
    for (i in 1..4) (wheel.y + round.height * i / 5).let { drawLine(line, Offset(w * 0.86f, it), Offset(w, it), edge.width) }
    val body = Size(w * 0.84f, h)
    drawRoundRect(metal, size = body, cornerRadius = CornerRadius(w * 0.36f))
    drawRoundRect(line, Offset(edge.width / 2, edge.width / 2), Size(body.width - edge.width, body.height - edge.width),
        CornerRadius(w * 0.36f), style = edge)
    val lamp = Offset(body.width / 2, h * 0.2f)
    if (light != null) shine(light, lamp, w * 0.34f)
    drawCircle(light ?: ink.copy(alpha = 0.25f), w * 0.07f, lamp)
    val button = Offset(body.width / 2, h * 0.5f)
    val radius = w * if (down) 0.19f else 0.22f
    drawCircle(road, radius, button)
    drawCircle(ink.copy(alpha = if (down) 1f else 0.7f), radius, button, style = edge)
}

/// The picture that shows a step.
enum class Art { TurnOn, Presses, Pair, BothOn, RemotePresses, RemoteBlue, Stopped, RemoteTaps }

@Composable
fun StepArt(art: Art, modifier: Modifier) = Box(modifier.clip(RoundedCornerShape(22.dp)).background(surface).clearAndSetSemantics {},
    contentAlignment = Alignment.Center) {
    when (art) {
        Art.TurnOn -> PowerButton(68.dp, glow = ink)
        Art.Presses -> PowerPress(60.dp)
        Art.Pair -> PairPrompt()
        Art.BothOn -> Row(Modifier.widthIn(max = 188.dp).padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            BoardArt(demoBoard, 72, Modifier.weight(1f))
            Remote(68.dp, ink)
        }
        Art.RemotePresses -> Presses(5, 8.dp, 10.dp) { now, _ -> Remote(82.dp, down = now.down) }
        Art.RemoteTaps -> Presses(3, 8.dp, 10.dp) { now, _ -> Remote(82.dp, down = now.down) }
        Art.RemoteBlue -> Remote(92.dp, signal)
        Art.Stopped -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
            BoardArt(demoBoard, 64, Modifier.padding(horizontal = 16.dp))
            Text(if (metric(null)) "0 km/h" else "0 mph", style = drawn(17.dp))
        }
    }
}

/// Words inside a drawing are part of it, so they don't grow with the rider's text.
@Composable
private fun drawn(size: Dp) = heading.copy(fontSize = with(LocalDensity.current) { size.toSp() }, fontWeight = FontWeight.Bold)

/// The top of a phone, rising from the foot of the picture, with Android's question on it.
@Composable
private fun PairPrompt() = Box(Modifier.padding(top = 16.dp).width(104.dp).fillMaxHeight().drawBehind {
    val tall = size.copy(height = size.height + 24.dp.toPx())
    val corner = CornerRadius(18.dp.toPx())
    drawRoundRect(road, size = tall, cornerRadius = corner)
    drawRoundRect(ink.copy(alpha = 0.35f), size = tall, cornerRadius = corner, style = Stroke(2.dp.toPx()))
    drawCircle(ink.copy(alpha = 0.3f), 3.dp.toPx(), Offset(center.x, 10.dp.toPx()))
}.padding(start = 10.dp, end = 10.dp, top = 12.dp), contentAlignment = Alignment.Center) {
    Column(Modifier.fillMaxWidth().background(raised, RoundedCornerShape(12.dp)).padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(44.dp, 4.dp).background(ink.copy(alpha = 0.6f), CircleShape))
        Box(Modifier.size(58.dp, 4.dp).background(ink.copy(alpha = 0.25f), CircleShape))
        Box(Modifier.padding(top = 2.dp).fillMaxWidth().height(24.dp).background(ember, CircleShape), contentAlignment = Alignment.Center) {
            Text("Pair", style = drawn(13.dp), color = onEmber)
        }
    }
}
