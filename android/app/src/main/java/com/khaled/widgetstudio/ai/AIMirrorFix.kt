package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SpecLayout
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.WidgetSpec

/**
 * Arabic draws layers with `mirror: true` on the other side (ADR-010). When a reply mirrors some layers and forgets one, that one stays
 * behind: a ring lands on the number it stood beside, and a tap area leaves its button. Any layer whose neighbors change in Arabic is
 * mirrored with them (ADR-059, AIMirrorFix.swift).
 */
internal object AIMirrorFix {
    fun fix(spec: WidgetSpec): WidgetSpec {
        if (spec.layers.none { it.mirror == true }) return spec
        val layers = spec.layers.toMutableList()
        fun drawn(layer: Layer) = if (layer.mirror == true) layer.frame.mirrored(spec.canvasWidth) else layer.frame
        // Mirroring one can leave the next one behind, so go on until nothing changes.
        repeat(layers.size) {
            val behind = layers.indexOfFirst { layer ->
                layer.mirror != true && layers.any { it.mirror == true && SpecLayout.collide(layer.frame, it.frame) != SpecLayout.collide(layer.frame, drawn(it)) }
            }
            if (behind < 0) return spec.copy(layers = layers)
            layers[behind] = layers[behind].copy(mirror = true)
        }
        return spec.copy(layers = layers)
    }
}
