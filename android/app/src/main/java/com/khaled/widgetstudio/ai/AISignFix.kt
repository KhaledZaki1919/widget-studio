package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.WidgetSpec
import kotlin.math.abs
import kotlin.math.floor

/**
 * A plus is pressed where it is drawn (ADR-066, seventh live run). A tap area is invisible and stands on its own, so a model that draws
 * its signs inside a stack can only guess where they end up: a tap on the plus took a cup away. This finds the signs whose place in the
 * stack is certain and brings the buttons to them. Twin of AISignFix.swift; both run `sign-places.json`.
 */
internal object AISignFix {
    /** A drawn plus or minus, where the widget shows it before anything is turned around. */
    data class Sign(val kind: String, val frame: Frame, val isMirrored: Boolean, val condition: String?) {
        val x get() = frame.x + frame.w / 2
        val y get() = frame.y + frame.h / 2
    }

    data class Step(val index: Int, val kind: String)

    // MARK: Buttons

    /** The small buttons that add or take away. */
    fun steps(spec: WidgetSpec): List<Step> = spec.layers.mapIndexedNotNull { index, layer ->
        val button = layer.content as? LayerContent.Button
        if (button == null || button.action != "state.run" || minOf(layer.frame.w, layer.frame.h) > 70 || maxOf(layer.frame.w, layer.frame.h) > 120) return@mapIndexedNotNull null
        val effect = button.arg?.let(StateProgram::parse)?.commands?.firstOrNull()?.effect as? StateProgram.Effect.Assign
        if (effect == null || effect.symbol == "=") null else Step(index, if (effect.symbol == "+=") "plus" else "minus")
    }

    private fun isOver(layer: Layer, sign: Sign): Boolean = (layer.mirror == true) == sign.isMirrored && layer.condition == sign.condition &&
        sign.x >= layer.frame.x && sign.x <= layer.frame.x + layer.frame.w && sign.y >= layer.frame.y && sign.y <= layer.frame.y + layer.frame.h

    /** Buttons that don't stand over a sign of their kind, and signs that no button of their kind covers. */
    private fun apart(spec: WidgetSpec): Pair<List<Step>, List<Sign>> {
        val steps = steps(spec)
        val signs = if (steps.isEmpty()) emptyList() else signs(spec)
        return steps.filter { step -> signs.none { it.kind == step.kind && isOver(spec.layers[step.index], it) } } to
            signs.filter { sign -> steps.none { it.kind == sign.kind && isOver(spec.layers[it.index], sign) } }
    }

    /** Row by row, from the left: the order both the signs and their buttons are written in. */
    private fun <T> List<T>.inRows(x: (T) -> Double, y: (T) -> Double) = sortedWith(compareBy({ floor(y(it) / 24) }, { x(it) }))

    fun aligned(spec: WidgetSpec): WidgetSpec {
        if (spec.state.isEmpty() || spec.family.isLockScreen) return spec
        val (buttons, signs) = apart(spec)
        if (buttons.isEmpty()) return spec
        val layers = spec.layers.toMutableList()
        var moved = false
        for (kind in listOf("minus", "plus")) {
            val lost = buttons.filter { it.kind == kind }.inRows({ spec.layers[it.index].frame.let { f -> f.x + f.w / 2 } }, { spec.layers[it.index].frame.let { f -> f.y + f.h / 2 } })
            val free = signs.filter { it.kind == kind }.inRows({ it.x }, { it.y })
            if (lost.isEmpty() || lost.size != free.size) continue
            for ((button, sign) in lost.zip(free)) {
                val old = spec.layers[button.index]
                val width = old.frame.w.coerceIn(44.0, 64.0)
                val height = old.frame.h.coerceIn(44.0, 64.0)
                layers[button.index] = old.copy(
                    frame = Frame(sign.x - width / 2, sign.y - height / 2, width, height),
                    mirror = if (sign.isMirrored) true else if (old.mirror == true) null else old.mirror,
                    condition = sign.condition,
                )
                moved = true
            }
        }
        if (!moved) return spec
        val steps = steps(spec.copy(layers = layers)).map { it.index }
        separate(steps, layers)
        val validator = SpecValidator(ai = true)
        for (index in steps) layers[index] = layers[index].copy(frame = validator.clamped(layers[index].frame, spec.family))
        return spec.copy(layers = layers)
    }

    /** Neighbors meet halfway, so one tap never has two meanings. */
    private fun separate(indices: List<Int>, layers: MutableList<Layer>) {
        indices.forEachIndexed { position, first ->
            for (second in indices.drop(position + 1)) {
                val a = layers[first].frame
                val b = layers[second].frame
                if (layers[first].condition != layers[second].condition || a.x >= b.x + b.w || b.x >= a.x + a.w || a.y >= b.y + b.h || b.y >= a.y + a.h) continue
                val dx = (b.x + b.w / 2) - (a.x + a.w / 2)
                val dy = (b.y + b.h / 2) - (a.y + a.h / 2)
                if (dx == 0.0 && dy == 0.0) continue
                val isAcross = abs(dx) >= abs(dy)
                val (low, high) = if ((if (isAcross) dx else dy) > 0) first to second else second to first
                val near = layers[low].frame
                val far = layers[high].frame
                if (isAcross) {
                    val edge = (near.x + near.w / 2 + far.x + far.w / 2) / 2
                    layers[low] = layers[low].copy(frame = Frame(near.x, near.y, edge - near.x, near.h))
                    layers[high] = layers[high].copy(frame = Frame(edge, far.y, far.x + far.w - edge, far.h))
                } else {
                    val edge = (near.y + near.h / 2 + far.y + far.h / 2) / 2
                    layers[low] = layers[low].copy(frame = Frame(near.x, near.y, near.w, edge - near.y))
                    layers[high] = layers[high].copy(frame = Frame(far.x, edge, far.w, far.y + far.h - edge))
                }
            }
        }
    }

    /**
     * Buttons that stand apart from every sign of their kind although such signs are drawn. Nothing is said about signs whose place
     * depends on the length of a word.
     */
    fun misplaced(spec: WidgetSpec): List<Step> {
        val known = signs(spec).map { it.kind }.toSet()
        return apart(spec).first.filter { it.kind in known }
    }

    // MARK: Signs

    fun signs(spec: WidgetSpec): List<Sign> = spec.layers.flatMap { layer ->
        (listOf(layer to layer.frame) + places(layer)).mapNotNull { (item, frame) -> kind(item.content)?.let { Sign(it, frame, layer.mirror == true, layer.condition) } }
    }

    fun kind(content: LayerContent): String? = when (content) {
        is LayerContent.Icon -> content.symbol.split('.').let { parts -> parts[0].takeIf { "forwardslash" !in parts && (it == "plus" || it == "minus") } }
        is LayerContent.Text -> when (content.value.resolved("en").trim()) {
            "+" -> "plus"
            "-", "−", "–" -> "minus"
            else -> null
        }
        else -> null
    }

    /** The children of a row or a column whose place is certain, with those of stacks inside it. */
    fun places(layer: Layer): List<Pair<Layer, Frame>> {
        val stack = (layer.content as? LayerContent.Stack)?.takeIf { it.axis == "horizontal" || it.axis == "vertical" } ?: return emptyList()
        val isRow = stack.axis == "horizontal"
        val padding = stack.padding ?: 0.0
        val gap = stack.spacing ?: 4.0
        val area = Frame(layer.frame.x + padding, layer.frame.y + padding, layer.frame.w - 2 * padding, layer.frame.h - 2 * padding)
        val items = items(stack)
        val sizes = items.map { if (isRow) width(it) else height(it) }
        val room = if (isRow) area.w else area.h
        val content = sizes.sumOf { it ?: 0.0 } + gap * maxOf(0, items.size - 1)
        // More than the room: the whole stack is drawn smaller.
        if (content > room + 0.5) return emptyList()
        val starts = arrayOfNulls<Double>(items.size)
        val hasSpacer = items.any { it.content is LayerContent.Spacer }
        val justify = stack.justify ?: "start"
        if (!hasSpacer && justify == "center") {
            if (sizes.any { it == null }) return emptyList()
            var next = (room - content) / 2
            for (index in items.indices) {
                starts[index] = next
                next += (sizes[index] ?: 0.0) + gap
            }
        }
        if (hasSpacer || justify == "start") {
            var next = 0.0
            for (index in items.indices) {
                val size = sizes[index]
                if (items[index].content is LayerContent.Spacer || size == null) break
                starts[index] = next
                next += size + gap
            }
        }
        if (hasSpacer || justify == "end") {
            var next = room
            for (index in items.indices.reversed()) {
                val size = sizes[index]
                if (items[index].content is LayerContent.Spacer || size == null) break
                starts[index] = next - size
                next -= size + gap
            }
        }
        val across = if (isRow) area.h else area.w
        val align = stack.alignItems ?: if (isRow) "center" else "start"
        return items.indices.flatMap { index ->
            val start = starts[index]
            val size = sizes[index]
            if (start == null || size == null || items[index].condition != null) return@flatMap emptyList()
            val other = minOf((if (isRow) height(items[index]) else width(items[index], fills = true)) ?: across, across)
            val offset = if (align == "center") (across - other) / 2 else if (align == "end") across - other else 0.0
            val frame = if (isRow) Frame(area.x + start, area.y + offset, size, other) else Frame(area.x + offset, area.y + start, other, size)
            val child = items[index].copy(frame = frame)
            listOf(child to frame) + places(child)
        }
    }

    /** Two looks of one place ("done" and "not done") count once. */
    private fun items(stack: LayerContent.Stack): List<Layer> = stack.children.fold(emptyList()) { items, child ->
        val last = items.lastOrNull()?.condition
        val condition = child.condition
        if (last != null && condition != null && (condition == "!$last" || last == "!$condition")) items else items + child
    }

    /** null: only drawing it tells. In a column a stack takes the whole width. */
    private fun width(layer: Layer, fills: Boolean = false): Double? = if (layer.frame.w > 0) layer.frame.w else when (val content = layer.content) {
        is LayerContent.Icon -> content.size
        is LayerContent.Spacer -> 0.0
        is LayerContent.Stack -> if (fills) null else natural(content, content.axis == "horizontal", isWidth = true)
        else -> null
    }

    private fun height(layer: Layer): Double? = if (layer.frame.h > 0) layer.frame.h else when (val content = layer.content) {
        is LayerContent.Icon -> content.size
        is LayerContent.Spacer -> 0.0
        is LayerContent.Text -> content.font.size * 1.2 * maxOf(1, content.maxLines ?: 1)
        is LayerContent.Stack -> natural(content, content.axis == "vertical", isWidth = false)
        else -> null
    }

    private fun natural(stack: LayerContent.Stack, isAlong: Boolean, isWidth: Boolean): Double? {
        if (stack.axis != "horizontal" && stack.axis != "vertical") return null
        val sizes = items(stack).map { (if (isWidth) width(it) else height(it)) ?: return null }
        val content = if (isAlong) sizes.sum() + (stack.spacing ?: 4.0) * maxOf(0, sizes.size - 1) else sizes.maxOrNull() ?: 0.0
        return content + 2 * (stack.padding ?: 0.0)
    }
}
