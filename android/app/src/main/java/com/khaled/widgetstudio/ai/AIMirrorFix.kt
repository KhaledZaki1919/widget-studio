package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SpecLayout
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.WidgetSpec

/**
 * Arabic draws layers with `mirror: true` on the other side (ADR-010). When a reply mirrors some layers and forgets one, that one stays
 * behind: a ring lands on the number it stood beside, and a tap area leaves its button. Any layer whose neighbors change in Arabic is
 * mirrored with them (ADR-059, AIMirrorFix.swift).
 */
internal object AIMirrorFix {
    /** How a reply's layout becomes one that reads from the right in Arabic. */
    enum class Source {
        /** Made for both languages at once: only what was left behind follows its neighbors. */
        AS_WRITTEN,

        /** Without an image nothing asks for one side: everything turns (ADR-066). */
        DESCRIBED,

        /** Copied from an image that already reads from the right: everything turns, and what was copied is the Arabic side. */
        ARABIC_IMAGE,
    }

    fun fix(spec: WidgetSpec, source: Source): WidgetSpec {
        if (source == Source.AS_WRITTEN || spec.family.isLockScreen) return fix(spec)
        // Some replies name the side and have turned the rows already; the rows themselves decide (eval 2026-12-31).
        val turns = source == Source.ARABIC_IMAGE && !startsAtTheLeft(spec)
        return spec.copy(layers = spec.layers.map { layer ->
            // A picture made of dots keeps its shape and its place.
            if ((layer.content as? LayerContent.DotGrid)?.values?.contains("{{") == false) return@map layer
            if (!turns) layer.copy(mirror = true) else flipped(layer.copy(mirror = true, frame = layer.frame.mirrored(spec.canvasWidth)))
        })
    }

    /** In most rows with words on one side and readings on the other, the words stand at the left. */
    private fun startsAtTheLeft(spec: WidgetSpec): Boolean {
        fun hasWords(layer: Layer) = layer.flattened.any { inner ->
            val value = (inner.content as? LayerContent.Text)?.value?.resolved("ar") ?: return@any false
            "{{field." in value || value.replace(Regex("\\{\\{[^}]*\\}\\}"), "").any { it.isLetter() }
        }
        var left = 0
        var right = 0
        for (layer in spec.layers) {
            val row = (layer.content as? LayerContent.Stack)?.takeIf { it.axis == "horizontal" } ?: continue
            val gap = row.children.indexOfFirst { it.content is LayerContent.Spacer }
            if (gap < 0) continue
            val sides = row.children.take(gap).any(::hasWords) to row.children.drop(gap + 1).any(::hasWords)
            if (sides == (true to false)) left++ else if (sides == (false to true)) right++
        }
        return left > right
    }

    /** The same layer read from the other side: rows run the other way, start and end change places. */
    private fun flipped(layer: Layer): Layer = when (val content = layer.content) {
        is LayerContent.Stack -> {
            fun other(side: String?) = when (side ?: "start") { "start" -> "end"; "end" -> "start"; else -> side }
            val children = content.children.map(::flipped)
            layer.copy(content = when (content.axis) {
                // With a spacer the row fills its frame anyway.
                "horizontal" -> content.copy(children = children.reversed(), justify = if (children.any { it.content is LayerContent.Spacer }) null else other(content.justify))
                "vertical" -> content.copy(children = children, alignItems = other(content.alignItems))
                "grid" -> content.copy(children = children.chunked((content.columns ?: 2).coerceIn(1, 8)).flatMap { it.reversed() }, alignItems = other(content.alignItems))
                else -> content.copy(children = children)
            })
        }
        is LayerContent.Text -> layer.copy(content = content.copy(align = when (content.align) { "leading" -> "trailing"; "trailing" -> "leading"; else -> content.align }))
        else -> layer
    }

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
