package app.coastal.android

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.RectF
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.res.imageResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import app.coastal.core.Parts

/// The same colors as the iPhone's, in Colors.swift.
private val brass = Color(0xffd69e4f)
private val steel = Color(0xff4a4a4a)
private val redPulley = Color(0xffd10e1c)

private fun pulleyPaint(teeth: Int) = when (teeth) {
    56 -> steel
    68 -> redPulley
    else -> brass
}

/// Where a wheel sits on the orange camo pictures, in their 700-unit coordinate system. `tools/art/render.py` prints
/// these numbers from the camera. BoardArtwork.swift holds the same ones.
private class Axle(val x: Float, val y: Float, val scale: Float, val near: Boolean, val pulley: Pair<Float, Float>? = null)

private val top = listOf(
    Axle(495.3f, 84.1f, 0.967f, near = false),
    Axle(630.2f, 227.5f, 0.965f, near = true),
    Axle(103.7f, 229.7f, 1.0f, near = false),
    Axle(229.6f, 383.4f, 1.0f, near = true)
)
private val bottom = listOf(
    Axle(511.9f, 60.5f, 0.978f, near = false),
    Axle(625.9f, 245.4f, 0.977f, near = true),
    Axle(104.7f, 211.3f, 1.0f, near = false, pulley = 120.9f to 241.2f),
    Axle(209.7f, 404.8f, 1.0f, near = true, pulley = 192.7f to 373.5f)
)

/// Mipmaps keep thin lines whole when the picture is drawn much smaller than it is.
@Composable
private fun layer(id: Int) = ImageBitmap.imageResource(id).also { it.asAndroidBitmap().setHasMipMap(true) }

private fun Canvas.piece(image: ImageBitmap, x: Float, y: Float, side: Float, tint: Color? = null) {
    val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    if (tint != null) paint.colorFilter = PorterDuffColorFilter(tint.toArgb(), PorterDuff.Mode.MULTIPLY)
    drawBitmap(image.asAndroidBitmap(), null, RectF(x - side / 2, y - side / 2, x + side / 2, y + side / 2), paint)
}

/// Drawn from the back to the front, so the deck and the trucks cover the right part of each wheel.
@Composable
fun Camo(underside: Boolean, parts: Parts, wheel: Wheel, modifier: Modifier) {
    val deck = layer(if (underside) R.drawable.look_orange_camo_under else R.drawable.look_orange_camo_top)
    val trucks = layer(
        if (underside) R.drawable.look_orange_camo_under_trucks else R.drawable.look_orange_camo_top_trucks)
    // Each wheel is a white picture times its color, with the core and highlights on top.
    val nearTire = layer(if (underside) R.drawable.look_wheel_under_near else R.drawable.look_wheel_top_near)
    val nearCore = layer(if (underside) R.drawable.look_wheel_under_near_core else R.drawable.look_wheel_top_near_core)
    val farTire = layer(if (underside) R.drawable.look_wheel_under_far else R.drawable.look_wheel_top_far)
    val farCore = layer(if (underside) R.drawable.look_wheel_under_far_core else R.drawable.look_wheel_top_far_core)
    val pulley = layer(R.drawable.look_pulley)
    val axles = if (underside) bottom else top
    Canvas(modifier.semantics { contentDescription = "Orange camo, ${wheel.name} wheels, ${parts.detail}" }) {
        val c = drawContext.canvas.nativeCanvas
        val all = RectF(0f, 0f, 700f, 700f * 2 / 3)
        val fit = minOf(size.width / all.width(), size.height / all.height())
        val size105 = (parts.mm / 105f).coerceIn(0.63f, 1.08f)
        val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
        fun pulley(axle: Axle) = axle.pulley?.let { (x, y) ->
            c.piece(pulley, x, y, 92 * axle.scale * parts.teeth / 68, pulleyPaint(parts.teeth))
        }
        c.save()
        c.translate((size.width - all.width() * fit) / 2, (size.height - all.height() * fit) / 2)
        c.scale(fit, fit)
        if (underside) c.drawBitmap(deck.asAndroidBitmap(), null, all, smooth)
        for (near in listOf(false, true)) {
            if (near) c.drawBitmap(trucks.asAndroidBitmap(), null, all, smooth)
            for (axle in axles.filter { it.near == near }) {
                // The near pulley is behind its wheel. The far one is in front.
                if (near) pulley(axle)
                val side = 176 * axle.scale * size105
                c.piece(if (near) nearTire else farTire, axle.x, axle.y, side, wheel.paint)
                c.piece(if (near) nearCore else farCore, axle.x, axle.y, side)
                if (!near) pulley(axle)
            }
        }
        if (!underside) c.drawBitmap(deck.asAndroidBitmap(), null, all, smooth)
        c.restore()
    }
}
