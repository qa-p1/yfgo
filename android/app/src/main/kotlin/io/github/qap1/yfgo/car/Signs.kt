package io.github.qap1.yfgo.car

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import androidx.car.app.model.CarColor
import androidx.car.app.model.CarIcon
import androidx.core.graphics.drawable.IconCompat

/** The same signs as on the phone, drawn from the icon font of the app. */
object Signs {
    private var font: Typeface? = null
    private val kept = HashMap<Int, Bitmap>()

    private fun font(context: Context) = font ?: (try {
        Typeface.createFromAsset(context.assets, "flutter_assets/packages/yf_kit/fonts/Phosphor-Regular.ttf")
    } catch (e: RuntimeException) {
        Typeface.DEFAULT
    }).also { font = it }

    fun of(context: Context, code: Int): CarIcon = icon(kept.getOrPut(code) {
        val size = 128
        Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).also {
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = font(context)
                textSize = size.toFloat()
                color = Color.WHITE
                textAlign = Paint.Align.CENTER
            }
            val m = paint.fontMetrics
            Canvas(it).drawText(String(Character.toChars(code)), size / 2f, (size - m.ascent - m.descent) / 2f, paint)
        }
    })

    private fun icon(b: Bitmap) = CarIcon.Builder(IconCompat.createWithBitmap(b)).setTint(CarColor.DEFAULT).build()

    /** Arrows beside each other, the wrong lanes pale. Null when there are too many to read. */
    fun lanes(lanes: List<Pair<List<String>, Boolean>>): CarIcon? {
        if (lanes.isEmpty() || lanes.size > 8) return null
        val h = 74f
        val w = 60f
        val b = Bitmap.createBitmap((w * lanes.size).toInt(), h.toInt(), Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 6f
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        lanes.forEachIndexed { i, (arrows, good) ->
            p.color = if (good) Color.WHITE else Color.argb(90, 255, 255, 255)
            for (a in arrows.ifEmpty { listOf("through") }) {
                c.save()
                c.translate(w * i + w / 2, h - 10f)
                val turn = when (a) {
                    "sharpLeft" -> -135f
                    "left" -> -90f
                    "slightLeft" -> -45f
                    "slightRight" -> 45f
                    "right" -> 90f
                    "sharpRight" -> 135f
                    "reverse" -> -180f
                    else -> 0f
                }
                val stem = if (turn == 0f) 50f else 28f
                c.drawLine(0f, 0f, 0f, -stem, p)
                c.translate(0f, -stem)
                c.rotate(turn)
                val reach = if (turn == 0f) 0f else 18f
                c.drawPath(Path().apply {
                    moveTo(0f, 0f)
                    lineTo(0f, -reach)
                    moveTo(-9f, -reach + 9f)
                    lineTo(0f, -reach)
                    lineTo(9f, -reach + 9f)
                }, p)
                c.restore()
            }
        }
        return icon(b)
    }
}
