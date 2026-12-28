package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.spec.CardSpec
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.WidgetSpec
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** An imported design is made to reach the edges (AIEdgeFit in EdgeToEdge.swift, ADR-051). */
internal object AIEdgeFit {
    private const val SLIP = 0.06
    private const val TOUCHING = 2.0

    /** The canvas a reply drew on, when it names a rounded card of nearly the family's shape. */
    fun ownCanvas(card: JsonElement?, family: Family): Pair<Double, Double>? {
        val raw = card as? JsonObject ?: return null
        val shape = (raw["shape"] as? JsonPrimitive)?.takeIf { it.isString }?.content
        if (shape != null && shape != "roundedRect") return null
        val aspect = (raw["aspect"] as? JsonPrimitive)?.content?.toDoubleOrNull()?.takeIf { it.isFinite() && it > 0 } ?: return null
        val frame = CardSpec(shape = "roundedRect", aspect = aspect).frame(family)
        return frame.w to frame.h
    }

    fun fit(spec: WidgetSpec, own: Pair<Double, Double>?): WidgetSpec {
        if (spec.card != null || spec.background.outerColor != null) return spec
        val width = spec.canvasWidth
        val height = spec.canvasHeight
        val layers = spec.layers.toMutableList()
        if (own != null && own != (width to height) &&
            layers.all { it.frame.x + it.frame.w <= own.first + 0.5 && it.frame.y + it.frame.h <= own.second + 0.5 }
        ) {
            val x = width / own.first
            val y = height / own.second
            layers.replaceAll { it.copy(frame = Frame(it.frame.x * x, it.frame.y * y, it.frame.w * x, it.frame.h * y)) }
        }
        for (index in layers.indices) {
            if (!isArtwork(layers[index])) continue
            var f = layers[index].frame
            fun isSlip(gap: Double, side: Double, strip: Frame): Boolean {
                if (gap <= 0) return false
                if (gap <= TOUCHING) return true
                return gap <= side * SLIP && layers.withIndex().none { (i, other) ->
                    val o = other.frame
                    i != index && other.content !is LayerContent.Button &&
                        o.x < strip.x + strip.w && strip.x < o.x + o.w && o.y < strip.y + strip.h && strip.y < o.y + o.h
                }
            }
            // Only artwork that already runs from one side to the other: an inset panel keeps its margin.
            if (f.x <= TOUCHING && f.x + f.w >= width - TOUCHING && f.h >= height * 0.15) {
                val bottom = height - f.y - f.h
                if (isSlip(bottom, height, Frame(0.0, height - bottom, width, bottom))) f = f.copy(h = f.h + bottom)
                if (isSlip(f.y, height, Frame(0.0, 0.0, width, f.y))) f = f.copy(y = 0.0, h = f.h + f.y)
            }
            if (f.y <= TOUCHING && f.y + f.h >= height - TOUCHING && f.w >= width * 0.15) {
                val right = width - f.x - f.w
                if (isSlip(right, width, Frame(width - right, 0.0, right, height))) f = f.copy(w = f.w + right)
                if (isSlip(f.x, width, Frame(0.0, 0.0, f.x, height))) f = f.copy(x = 0.0, w = f.w + f.x)
            }
            layers[index] = layers[index].copy(frame = f)
        }
        return spec.copy(layers = layers)
    }

    private fun isArtwork(layer: Layer): Boolean {
        if (layer.rotation != null) return false
        return when (val content = layer.content) {
            is LayerContent.Image -> true
            is LayerContent.Shape -> content.kind == "rect" || content.kind == "roundedRect" || (content.kind == "polygon" && (content.points?.size ?: 0) >= 3)
            else -> false
        }
    }
}
