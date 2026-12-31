package com.khaled.widgetstudio.design

import com.khaled.widgetstudio.spec.BindingNames
import com.khaled.widgetstudio.spec.FontSpec
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.WidgetSpec

/**
 * What the user can put on a layout about its data (RefreshPieces.swift, ADR-068): a refresh button, the time of the last update,
 * and a sign that shows while a value is old. Ordinary layers; no design gets one by itself. Both platforms run
 * `Fixtures/Refresh/pieces.json`.
 */
enum class RefreshPiece(private val width: Double, private val height: Double) {
    BUTTON(44.0, 44.0), UPDATED(110.0, 14.0), STALE(14.0, 14.0);

    private fun matches(layer: Layer): Boolean = when (this) {
        BUTTON -> (layer.content as? LayerContent.Button)?.action == "widget.refresh"
        UPDATED -> BindingNames.own(layer).any { it.trim() == "data.lastUpdated" }
        STALE -> layer.condition?.contains("data.isStale") == true
    }

    fun isOn(spec: WidgetSpec): Boolean = spec.layers.any { it.flattened.any(::matches) }

    /** What is drawn of it: the button's icon stands in the middle of its tap area. */
    private fun ink(place: Frame) = if (this == BUTTON) Frame(place.x + 13, place.y + 13, 18.0, 18.0) else place

    /**
     * The layout with the piece where it covers the least, in English and in Arabic, and closest to its usual place: the top
     * corner, or the middle of the bottom edge for the time. Null when a button has no free place.
     */
    fun added(spec: WidgetSpec): WidgetSpec? {
        if (isOn(spec)) return spec
        if (spec.family.isLockScreen) return null
        val canvasWidth = spec.family.width
        val canvasHeight = spec.family.height
        val inset = if (this == BUTTON) 2.0 else 12.0
        val right = canvasWidth - width - inset
        val bottom = canvasHeight - height - inset
        val usualX = if (this == UPDATED) (canvasWidth - width) / 2 else right
        val usualY = if (this == UPDATED) bottom else inset
        // The piece changes sides in Arabic; a layer that doesn't can then be under it.
        fun covers(frame: Frame, layer: Layer) = maxOf(overlap(frame, layer.frame), if (layer.mirror == true) 0.0 else overlap(frame.mirrored(canvasWidth), layer.frame))
        // A card or a photo behind everything is no obstacle, and a tap on the whole widget stays under the small one.
        val inFront = spec.layers.filter { it.frame.w * it.frame.h <= canvasWidth * canvasHeight * 0.6 }
        val buttons = inFront.filter { layer -> layer.flattened.any { it.content is LayerContent.Button } || layer.content is LayerContent.ListL }
        val drawn = inFront.filter { it.content !is LayerContent.Button }
        // Standing on a panel is less bad than standing on a text.
        fun covered(frame: Frame) = drawn.fold(0.0) { sum, layer -> sum + if (layer.content is LayerContent.Shape) covers(ink(frame), layer) / 4 else covers(ink(frame), layer) }
        val isRound = spec.card?.shape == "circle" || (spec.background.outerColor != null && spec.background.cardShape != "capsule")
        fun isInside(frame: Frame): Boolean {
            if (!isRound) return true
            val mark = ink(frame)
            val radius = minOf(canvasWidth, canvasHeight) / 2 - 6
            return listOf(mark.x to mark.y, mark.x + mark.w to mark.y, mark.x to mark.y + mark.h, mark.x + mark.w to mark.y + mark.h).all { (x, y) ->
                (x - canvasWidth / 2) * (x - canvasWidth / 2) + (y - canvasHeight / 2) * (y - canvasHeight / 2) <= radius * radius
            }
        }
        fun steps(end: Double) = generateSequence(inset) { it + 4 }.takeWhile { it < end }.toList() + end
        var best: Triple<Frame, Double, Double>? = null
        for (y in steps(bottom)) for (x in steps(right) + usualX) {
            val frame = Frame(x, y, width, height)
            if (!isInside(frame) || (this == BUTTON && buttons.any { covers(frame, it) != 0.0 })) continue
            val on = covered(frame)
            val away = (x - usualX) * (x - usualX) + (y - usualY) * (y - usualY)
            val now = best
            if (now != null && (now.second < on || (now.second == on && now.third <= away))) continue
            best = Triple(frame, on, away)
        }
        val place = best?.first ?: return null
        // The color of the design's own texts can be read on it.
        val color = spec.layers.flatMap { it.flattened }.firstNotNullOfOrNull { (it.content as? LayerContent.Text)?.color } ?: "@fg"
        val layers = when (this) {
            BUTTON -> listOf(
                Layer(ink(place), 0.8, true, null, null, LayerContent.Icon("arrow.clockwise", 15.0, color)),
                Layer(place, null, true, null, null, LayerContent.Button("widget.refresh", null, LText.Localized("Refresh", "تحديث"))),
            )
            UPDATED -> listOf(Layer(place, 0.8, true, null, null, LayerContent.Text(
                LText.Localized("Updated {{data.lastUpdated}}", "آخر تحديث {{data.lastUpdated}}"), FontSpec("system", 10.0, null), color, "center", 1, null, null, null)))
            STALE -> listOf(Layer(place, null, true, "{{data.isStale}} == 1", null, LayerContent.Icon("exclamationmark.triangle.fill", 11.0, color)))
        }
        return spec.copy(layers = spec.layers + layers)
    }

    /** The layout without the piece; a refresh button takes the icon drawn for it along. */
    fun removed(spec: WidgetSpec): WidgetSpec {
        val own = spec.layers.filter { it.flattened.any(::matches) }
        return spec.copy(layers = spec.layers.filterNot { layer ->
            layer in own || (this == BUTTON && (layer.content as? LayerContent.Icon)?.symbol == "arrow.clockwise" &&
                own.any { overlap(it.frame, layer.frame) >= layer.frame.w * layer.frame.h * 0.9 })
        })
    }

    companion object {
        fun overlap(a: Frame, b: Frame): Double =
            maxOf(0.0, minOf(a.x + a.w, b.x + b.w) - maxOf(a.x, b.x)) * maxOf(0.0, minOf(a.y + a.h, b.y + b.h) - maxOf(a.y, b.y))
    }
}
