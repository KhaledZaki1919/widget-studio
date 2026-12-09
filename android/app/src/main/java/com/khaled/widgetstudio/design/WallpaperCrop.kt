package com.khaled.widgetstudio.design

import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.WidgetSpec

/**
 * ADR-033: the "transparent" background's photo layer (WallpaperCrop.swift). Android launchers
 * place widgets on very different grids, so the user moves the cut over the screenshot by hand.
 */
object WallpaperCrop {
    fun isBackground(layer: Layer, spec: WidgetSpec): Boolean =
        layer.frame.x == 0.0 && layer.frame.y == 0.0 && layer.frame.w == spec.canvasWidth && layer.frame.h == spec.canvasHeight

    fun hasBackground(design: SavedDesign): Boolean {
        val first = design.spec.layers.firstOrNull() ?: return false
        val image = first.content as? LayerContent.Image ?: return false
        return image.source == "user_image" && isBackground(first, design.spec)
    }

    /** The design with a full-card photo layer at the bottom, or null when it shows a photo of its own. */
    fun addingBackgroundLayer(design: SavedDesign): SavedDesign? {
        if (design.imageLayer != null) return if (hasBackground(design)) design else null
        val layer = Layer(Frame(0.0, 0.0, design.spec.canvasWidth, design.spec.canvasHeight), null, null, null, null, LayerContent.Image("user_image", "fill", null, null))
        return design.copy(spec = design.spec.copy(layers = listOf(layer) + design.spec.layers))
    }

    fun removingBackground(design: SavedDesign): SavedDesign =
        if (hasBackground(design)) design.copy(spec = design.spec.copy(layers = design.spec.layers.drop(1)), imageFile = null) else design
}
