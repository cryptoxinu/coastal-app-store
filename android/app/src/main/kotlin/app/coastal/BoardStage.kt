package app.coastal.android

import android.animation.ValueAnimator
import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import app.coastal.core.*
import kotlin.math.roundToInt

/// Holds everything on one frame, so a picture of the app is always the same.
val LocalStill = staticCompositionLocalOf { false }

/// Off when the rider has chosen "Remove animations".
val motion: Boolean @Composable get() = !LocalStill.current && ValueAnimator.areAnimatorsEnabled()

/// Goes from 0 to 1 and starts over. Without motion it stays at `rest`, where the drawing says the most.
@Composable
fun turning(seconds: Float, rest: Float, run: Boolean): State<Float> {
    if (!run) return remember(rest) { mutableFloatStateOf(rest) }
    return rememberInfiniteTransition(label = "Turn").animateFloat(0f, 1f,
        infiniteRepeatable(tween((seconds * 1000).toInt(), easing = LinearEasing)), label = "Turn")
}

/// Counts up to the board's real reading once, right after it connects.
@Composable
fun counting(value: Int, run: Boolean): Int {
    val part = remember(run) { Animatable(if (run) 0f else 1f) }
    LaunchedEffect(run) { part.animateTo(1f, tween(800, easing = EaseOutQuad)) }
    return (value * part.value).roundToInt()
}

/// None, on their way out while Coastal looks, or closed into one while it connects.
enum class Rings { None, Spreading, Closed }

/// The board in its own light. Welcome, connecting and Board all show it, and what it needs changes around it.
/// `light` is 1 at full brightness. The rings use the whole space, and the board stays inside the closed one.
@Composable
fun BoardStage(profile: Profile, height: Int, modifier: Modifier = Modifier, kit: Kit? = null, light: Float = 1f,
               rings: Rings = Rings.None) {
    val lit by animateFloatAsState(light, tween(350), label = "Light")
    val closed by animateFloatAsState(if (rings == Rings.Closed) 1f else 0f, tween(350), label = "Closed")
    val spread by animateFloatAsState(if (rings == Rings.Spreading) 1f else 0f, tween(350), label = "Spread")
    val moves = motion
    val turn = turning(3.6f, 0.2f, moves && rings == Rings.Spreading)
    Box(modifier.fillMaxWidth().height(height.dp).drawBehind {
        fun ring(scale: Float, strength: Float) {
            val oval = Size(size.width * scale, size.height * scale)
            drawOval(ink.copy(alpha = strength.coerceIn(0f, 1f)), Offset(center.x - oval.width / 2, center.y - oval.height / 2),
                oval, style = Stroke(2.dp.toPx()))
        }
        val far = size.width / 2
        scale(1f, 1.15f * size.height / size.width) {
            drawCircle(Brush.radialGradient(listOf(ink.copy(alpha = 0.18f * lit), ink.copy(alpha = 0.06f * lit), Color.Transparent),
                center, far), far)
        }
        if (spread > 0f) for (i in 0..2) {
            val way = (turn.value + i / 3f) % 1f
            // Each one appears from behind the board and is gone before the edge.
            ring(0.5f + 0.5f * way, 0.5f * minOf(way * 5, 1f) * (1 - way) * spread)
        }
        if (closed > 0f) ring(if (moves) 1.2f - 0.2f * closed else 1f, 0.5f * closed)
    }) {
        // Darker rather than see-through, so the rings pass behind the board and not across it.
        BoardArt(profile, height, Modifier.graphicsLayer {
            scaleX = 0.86f
            scaleY = 0.86f
            compositingStrategy = CompositingStrategy.Offscreen
        }.drawWithContent {
            drawContent()
            drawRect(road, alpha = 0.7f * (1 - lit), blendMode = BlendMode.SrcAtop)
        }, kit)
    }
}
