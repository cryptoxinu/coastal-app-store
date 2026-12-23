package app.coastal.android

import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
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

private val metal = Color(0xffba9458)
private val hub = Color(0xff303136)
private val axle = Color(0xff999ca1)


// Mounting points in the 700-unit Mini illustrations, measured at the outside face.
private data class Axle(
    val x: Int, val y: Int, val angle: Int, val radius: Int, val depth: Int, val width: Int,
    val drive: Boolean = false, val inner: Boolean = false
) {
    fun cutout(): Path {
        val r = radius + 4f
        val d = depth + 4f
        return Path().apply {
            addRoundRect(-r, -d - width, r, d, r, d, Path.Direction.CW)
            transform(android.graphics.Matrix().apply { setRotate(angle.toFloat()); postTranslate(x.toFloat(), y.toFloat()) })
        }
    }

    fun draw(c: Canvas, parts: Parts, tint: Color) {
        c.save()
        c.translate(x.toFloat(), y.toFloat())
        c.rotate(angle.toFloat())
        val scale = (parts.mm / 105f).coerceIn(0.63f, 1.08f)
        val r = radius * scale
        val d = depth * scale
        val w = width * (0.6f + scale * 0.4f)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        fun solid(color: Color) = paint.apply {
            style = Paint.Style.FILL
            shader = null
            pathEffect = null
            this.color = color.toArgb()
        }
        fun gradient(x: Float, y: Float, vararg colors: Int) = solid(ink).apply {
            shader = LinearGradient(-x, -y, x, y, colors, null, Shader.TileMode.CLAMP)
        }
        fun stroke(tone: Color, width: Float, dash: FloatArray? = null) = solid(tone).apply {
            style = Paint.Style.STROKE
            strokeWidth = width
            pathEffect = dash?.let { DashPathEffect(it, 0f) }
        }
        fun face(f: Float, brush: Paint, at: Float = 0f) = c.drawOval(-r*f, at-d*f, r*f, at+d*f, brush)
        fun pulley(at: Float) {
            val f = 0.62f * parts.teeth / (68 * scale)
            face(f, solid(if (parts.teeth == 56) axle else metal), at)
            face(f * 0.97f, stroke(onEmber, 3f, floatArrayOf(1f, 2f)), at)
            face(f * 0.80f, solid(hub), at + 1f)
        }
        if (drive && !inner) pulley(-w - 10)
        val tread = RectF(-r, -w-d, r, d)
        c.drawRoundRect(tread, r, d, solid(tint))
        c.drawRoundRect(tread, r, d, gradient(r, 0f, onEmber.copy(.65f).toArgb(), 0, ink.copy(.24f).toArgb(), 0, onEmber.copy(.58f).toArgb()))
        face(1f, solid(tint))
        face(1f, gradient(0f, d, onEmber.copy(.6f).toArgb(), 0, onEmber.copy(.35f).toArgb()))
        face(.97f, stroke(ink.copy(.33f), 1.4f))
        face(.61f, solid(hub))
        face(.58f, stroke(ink.copy(.3f), 2f))
        face(.76f, stroke(ink.copy(.7f), 2f, floatArrayOf(13f, 6f, 4f, 5f)))
        face(.34f, solid(quiet))
        face(.24f, solid(raised))
        if (inner) {
            if (drive) pulley(5f)
            c.drawRoundRect(-8f, -2f, 8f, if (drive) 34f else 76f, 7f, 7f, gradient(8f, 0f, onEmber.toArgb(), axle.toArgb(), onEmber.toArgb()))
        }
        c.restore()
    }
}

private val top = listOf(Axle(218,399,-43,72,47,50, drive = true), Axle(644,211,-51,53,29,44))
private val bottom = listOf(
    Axle(519,63,-59,44,24,39, inner = true), Axle(662,141,-59,49,24,44),
    Axle(108,274,-52,53,33,46, drive = true, inner = true), Axle(275,399,-50,61,32,53, drive = true)
)

@Composable
fun Camo(underside: Boolean, parts: Parts, wheel: Wheel, modifier: Modifier) {
    val bitmap = ImageBitmap.imageResource(if (underside) R.drawable.look_orange_camo_under else R.drawable.look_orange_camo_top)
    val mounts = if (underside) bottom else top
    Canvas(modifier.semantics { contentDescription = "Orange camo, ${wheel.name} wheels, ${parts.detail}" }) {
        val c = drawContext.canvas.nativeCanvas
        val deck = RectF(0f, 0f, 700f, 700f * 2 / 3)
        val fit = minOf(size.width / deck.width(), size.height / deck.height())
        c.save()
        c.translate((size.width - deck.width() * fit) / 2, (size.height - deck.height() * fit) / 2)
        c.scale(fit, fit)
        c.save()
        for (mount in mounts) c.clipOutPath(mount.cutout())
        c.drawBitmap(bitmap.asAndroidBitmap(), null, deck, Paint(Paint.FILTER_BITMAP_FLAG))
        c.restore()
        for (mount in mounts) mount.draw(c, parts, wheel.paint)
        c.restore()
    }
}
