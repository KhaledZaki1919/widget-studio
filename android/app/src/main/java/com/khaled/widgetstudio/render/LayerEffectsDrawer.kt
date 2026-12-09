package com.khaled.widgetstudio.render

import android.graphics.Bitmap
import android.graphics.BlendMode
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.os.Build
import com.khaled.widgetstudio.spec.LayerEffects
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max

/**
 * ADR-032: a layer's shadow, blur and blend mode (LayerEffects.swift). The layer is drawn into a
 * bitmap with room around it; the shadow is its blurred alpha in the shadow color, the blur a
 * downscaled copy drawn back smoothly, and the blend mode the paint the copy is drawn with.
 */
object LayerEffectsDrawer {
    internal fun draw(canvas: Canvas, effects: LayerEffects, rect: RectF, scale: Float, renderer: Drawing, content: (Canvas) -> Unit) {
        val shadow = effects.shadow
        val blur = ((effects.blur ?: 0.0).coerceIn(0.0, 30.0) * scale).toFloat()
        val shadowRadius = ((shadow?.radius ?: 0.0).coerceIn(0.0, 40.0) * scale).toFloat()
        val margin = ceil(max(blur * 2, shadowRadius * 2 + max(abs((shadow?.x ?: 0.0) * scale), abs((shadow?.y ?: 0.0) * scale)).toFloat()) + 2).toInt()
        // Rotated layers can reach past their frame: room for the diagonal.
        val diagonal = ceil(Math.hypot(rect.width().toDouble(), rect.height().toDouble())).toInt()
        val width = (diagonal + margin * 2).coerceIn(1, 4096)
        val height = (diagonal + margin * 2).coerceIn(1, 4096)
        val left = rect.centerX() - width / 2f
        val top = rect.centerY() - height / 2f
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val offscreen = Canvas(bitmap)
        offscreen.translate(-left, -top)
        content(offscreen)

        if (shadow != null && shadowRadius >= 0f) {
            val blurPaint = Paint().apply { if (shadowRadius > 0f) maskFilter = BlurMaskFilter(shadowRadius, BlurMaskFilter.Blur.NORMAL) }
            val offset = IntArray(2)
            val alpha = bitmap.extractAlpha(blurPaint, offset)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply { color = renderer.color(shadow.color) }
            canvas.drawBitmap(alpha, left + offset[0] + ((shadow.x ?: 0.0) * scale).toFloat(), top + offset[1] + ((shadow.y ?: 0.0) * scale).toFloat(), paint)
            alpha.recycle()
        }

        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        applyBlend(paint, effects.blend)
        if (blur > 0.5f) {
            val factor = (1f + blur / 2f).coerceAtMost(16f)
            val small = Bitmap.createScaledBitmap(bitmap, max(1, (width / factor).toInt()), max(1, (height / factor).toInt()), true)
            canvas.drawBitmap(small, null, RectF(left, top, left + width, top + height), paint)
            small.recycle()
        } else {
            canvas.drawBitmap(bitmap, left, top, paint)
        }
        bitmap.recycle()
    }

    private fun applyBlend(paint: Paint, blend: String?) {
        val mode = when (blend) {
            "multiply" -> PorterDuff.Mode.MULTIPLY
            "screen" -> PorterDuff.Mode.SCREEN
            "overlay" -> PorterDuff.Mode.OVERLAY
            "darken" -> PorterDuff.Mode.DARKEN
            "lighten" -> PorterDuff.Mode.LIGHTEN
            "plusLighter" -> PorterDuff.Mode.ADD
            "difference" -> {
                if (Build.VERSION.SDK_INT >= 29) paint.blendMode = BlendMode.DIFFERENCE
                null
            }
            else -> null
        }
        if (mode != null) paint.xfermode = PorterDuffXfermode(mode)
    }
}
