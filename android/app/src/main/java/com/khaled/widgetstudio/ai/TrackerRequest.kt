package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SpecLayout
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.spec.BindingNames
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.Theme
import com.khaled.widgetstudio.spec.WidgetSpec

/**
 * What only the first answer is asked to redo (ADR-066): a function the user asked for that isn't there, and a small button with nothing
 * drawn on it. The next answer is taken as it is, so nobody is left without a widget. Twin of TrackerRequest.swift; both run
 * `tracker-requests.json`.
 */
internal object TrackerRequest {
    fun problems(spec: WidgetSpec, instructions: String): List<String> = if (spec.state.isEmpty()) emptyList() else missing(spec, instructions) + unmarked(spec) +
        AISignFix.misplaced(spec).map { (index, kind) ->
            "layers[$index]: this button isn't where its $kind is drawn: draw the shape and the `$kind` icon as layers of the widget with the button's own frame, not inside a stack"
        }

    private val remaining = listOf("فاضل", "فاضلي", "باقي", "الباقي", "باقيلي", "متبقي", "المتبقي", "ناقص", "ناقصني", "remaining")
    private val days = listOf("ايام", "أيام", "يوم", "اسبوع", "أسبوع", "days", "week")
    private val last = listOf("اخر", "آخر", "last", "past")

    /** Arabic joins "and" to the next word: وآخر. */
    private fun matches(word: String, list: List<String>) = word in list || (word.startsWith("و") && word.drop(1) in list)

    /** "how many are left", not "on the left side". */
    private fun saysLeft(words: List<String>) = words.indices.any { index ->
        words[index] == "left" && words.subList(maxOf(0, index - 5), index).any { it in listOf("many", "much", "are", "is", "how", "what") } &&
            words.getOrNull(index + 1) !in listOf("side", "corner", "edge", "half")
    }

    /** What the words ask for and no size shows. */
    fun missing(spec: WidgetSpec, instructions: String): List<String> {
        if (spec.state.isEmpty() || instructions.isEmpty()) return emptyList()
        val words = instructions.lowercase().split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }
        val names = spec.allLayouts.flatMap { BindingNames.names(it) }.filter { it.startsWith("state.") }.map { it.drop(6) }.toSet()
        val formulas = spec.state.mapNotNull { variable -> variable.formula?.let { variable.key to it } }.toMap()
        val problems = mutableListOf<String>()
        if (words.any { matches(it, remaining) } || saysLeft(words)) {
            val shown = names.any { name -> name.endsWith(".remaining") || formulas[name]?.let { it.startsWith("left ") || "(left " in it || "sub " in it } == true }
            if (!shown) problems += "the user asks how many are left, and nothing shows it: add {\"key\": \"pending\", \"formula\": \"left …\"} with the keys of the things, " +
                "and show {{state.pending}} (or {{state.<key>.remaining}} for one counter); never a date binding such as month.daysLeft"
        }
        val asksForDays = words.indices.any { index -> matches(words[index], last) && words.drop(index).take(4).any { it in days } }
        if (asksForDays && names.none { name -> listOf(".history", ".weekHistory", ".chart", ".day1").any(name::endsWith) })
            problems += "the user asks for the last days, and nothing shows them: add a dotGrid with \"values\": \"{{state.<key>.history}}\" (1 row, 6 columns) to each thing"
        return problems
    }

    private val signs = listOf("plus", "minus", "add", "remove", "chevron", "arrow", "circle", "checkmark")

    /** The small plus and minus buttons with nothing drawn on them: a plus or a minus nobody can see is no button. */
    private fun bare(spec: WidgetSpec): List<Pair<Int, String>> = AISignFix.steps(spec).mapNotNull { (index, kind) ->
        val layer = spec.layers[index]
        val isMarked = spec.layers.any { other ->
            SpecLayout.collide(other.frame, layer.frame) && other.flattened.any { inner ->
                when (val content = inner.content) {
                    is LayerContent.Icon -> signs.any { it in content.symbol }
                    is LayerContent.Text -> listOf("en", "ar").any { language -> content.value.resolved(language).any { it in "+−-" } }
                    else -> false
                }
            }
        }
        if (isMarked) null else index to kind
    }

    private fun unmarked(spec: WidgetSpec): List<String> = bare(spec).map { (index, icon) ->
        "layers[$index]: nothing drawn says that this is a button: put a small shape and a `$icon` icon inside its frame, in free space beside the texts and dots"
    }

    /** `[square, minus, square, plus]` in a row draws each sign beside its square: they are one button each. */
    private fun joined(layer: Layer): Layer {
        val stack = layer.content as? LayerContent.Stack ?: return layer
        val children = mutableListOf<Layer>()
        for (child in stack.children.map(::joined)) {
            val kind = AISignFix.kind(child.content)
            val square = children.lastOrNull()
            if (stack.axis == "horizontal" && kind != null && square != null && isSquare(square) && square.condition == child.condition) {
                children[children.size - 1] = square.copy(content = sign(kind, square))
            } else children += child
        }
        return layer.copy(content = stack.copy(children = children))
    }

    private fun isSquare(layer: Layer) = layer.content is LayerContent.Shape && minOf(layer.frame.w, layer.frame.h) >= 16 && maxOf(layer.frame.w, layer.frame.h) <= 70

    private fun sign(kind: String, square: Layer) =
        LayerContent.Icon("$kind.circle.fill", Math.round(minOf(square.frame.w, square.frame.h) * 0.85).toDouble(), if ((square.content as? LayerContent.Shape)?.fill == "@accent") "@accent" else "@fg")

    /**
     * The empty squares of a row under its plus and minus are where the model wanted the signs: they become them. Signs it drew over the
     * row, where it guessed the squares to be, go (eighth live run).
     */
    private fun inRows(spec: WidgetSpec): WidgetSpec {
        val missing = bare(spec).map { it.first }.toSet()
        val steps = AISignFix.steps(spec)
        val drawn = mutableSetOf<Int>()
        val layers = spec.layers.map { layer ->
            val stack = (layer.content as? LayerContent.Stack)?.takeIf { row -> row.axis == "horizontal" && row.children.none { AISignFix.kind(it.content) != null } } ?: return@map layer
            val over = steps.filter { (index, _) -> SpecLayout.collide(spec.layers[index].frame, layer.frame) && (spec.layers[index].mirror == true) == (layer.mirror == true) }
                .sortedBy { (index, _) -> spec.layers[index].frame.x }
            val squares = stack.children.indices.filter { isSquare(stack.children[it]) }
            if (over.isEmpty() || over.size != squares.size) return@map layer
            val loose = spec.layers.indices.filter { isLoose(it, layer, spec) }.sortedBy { spec.layers[it].frame.x }
            if (!over.all { it.index in missing } && loose.map { AISignFix.kind(spec.layers[it].content) } != over.map { it.kind }) return@map layer
            val children = stack.children.toMutableList()
            for ((square, button) in squares.zip(over)) children[square] = children[square].copy(content = sign(button.kind, children[square]))
            drawn += loose
            layer.copy(content = stack.copy(children = children))
        }
        return spec.copy(layers = layers.filterIndexed { index, _ -> index !in drawn })
    }

    /** A sign of the widget itself that stands over a row and on no square of its own. */
    private fun isLoose(index: Int, row: Layer, spec: WidgetSpec): Boolean {
        val layer = spec.layers[index]
        if (AISignFix.kind(layer.content) == null || layer.condition != row.condition) return false
        val x = layer.frame.x + layer.frame.w / 2
        val y = layer.frame.y + layer.frame.h / 2
        fun holds(frame: Frame) = x >= frame.x && x <= frame.x + frame.w && y >= frame.y && y <= frame.y + frame.h
        return holds(row.frame) && spec.layers.none { isSquare(it) && holds(it.frame) }
    }

    /** Draws the missing signs where the button stands on nothing but a card, so the answer needn't go back. */
    fun signed(written: WidgetSpec): WidgetSpec {
        if (written.state.isEmpty() || written.family.isLockScreen) return written
        // First to the signs that are drawn; only a button without one gets its own.
        val spec = cleared(AISignFix.aligned(inRows(written.copy(layers = written.layers.map(::joined)))))
        val layers = spec.layers.toMutableList()
        for ((index, icon) in bare(spec).reversed()) {
            if (layers.count { it.content !is LayerContent.Button } + 2 > SpecValidator.MAX_LAYERS) break
            val button = spec.layers[index]
            val frame = button.frame
            val isFree = spec.layers.none { other ->
                other.content !is LayerContent.Shape && other.content !is LayerContent.Button && other.frame.x < frame.x + frame.w && frame.x < other.frame.x + other.frame.w &&
                    other.frame.y < frame.y + frame.h && frame.y < other.frame.y + other.frame.h
            }
            if (!isFree) continue
            val card = LayerContent.Shape("roundedRect", if (spec.theme == Theme.LIGHT) "#0000000D" else "#FFFFFF14", null, minOf(frame.w, frame.h) * 0.3, null)
            layers.add(index, button.copy(content = card))
            layers.add(index + 1, button.copy(frame = Frame(frame.x + frame.w / 2 - 10, frame.y + frame.h / 2 - 10, 20.0, 20.0), content = LayerContent.Icon(icon, 18.0, "@fg")))
        }
        return spec.copy(layers = layers)
    }

    /** Buttons drawn over the end of a row stand on its number and its days: the row ends before them (ninth live run). */
    private fun cleared(spec: WidgetSpec): WidgetSpec {
        val buttons = AISignFix.steps(spec).map { spec.layers[it.index] }
        return spec.copy(layers = spec.layers.map { row ->
            val stack = (row.content as? LayerContent.Stack)?.takeIf { it.axis == "horizontal" } ?: return@map row
            val spacer = stack.children.indexOfLast { it.content is LayerContent.Spacer }
            if (spacer < 0 || spacer == stack.children.size - 1) return@map row
            // Squares and signs belong under the buttons.
            if (!stack.children.drop(spacer + 1).all { (it.content is LayerContent.Text || it.content is LayerContent.DotGrid) && AISignFix.kind(it.content) == null }) return@map row
            val end = row.frame.x + row.frame.w - (stack.padding ?: 0.0)
            val over = buttons.filter { button ->
                val x = button.frame.x + button.frame.w / 2
                val y = button.frame.y + button.frame.h / 2
                (button.mirror == true) == (row.mirror == true) && button.condition == row.condition && y > row.frame.y && y < row.frame.y + row.frame.h && x > row.frame.x && x < end + 8
            }.map { it.frame }
            val edge = over.minOfOrNull { it.x } ?: return@map row
            if (edge >= end || end - over.maxOf { it.x + it.w } >= 44 || edge <= row.frame.x + row.frame.w * 0.4) return@map row
            if (stack.children.sumOf { it.frame.w } + 40 >= edge - 8 - row.frame.x) return@map row
            row.copy(frame = row.frame.copy(w = edge - 8 + (stack.padding ?: 0.0) - row.frame.x))
        })
    }
}
