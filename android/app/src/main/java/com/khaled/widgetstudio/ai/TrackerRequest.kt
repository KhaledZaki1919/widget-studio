package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SpecLayout
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.spec.BindingNames
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.Theme
import com.khaled.widgetstudio.spec.WidgetSpec

/**
 * What only the first answer is asked to redo (ADR-066): a function the user asked for that isn't there, and a small button with nothing
 * drawn on it. The next answer is taken as it is, so nobody is left without a widget. Twin of TrackerRequest.swift; both run
 * `tracker-requests.json`.
 */
internal object TrackerRequest {
    fun problems(spec: WidgetSpec, instructions: String): List<String> = if (spec.state.isEmpty()) emptyList() else missing(spec, instructions) + unmarked(spec)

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
    private fun bare(spec: WidgetSpec): List<Pair<Int, String>> = spec.layers.mapIndexedNotNull { index, layer ->
        val button = layer.content as? LayerContent.Button
        if (button == null || button.action != "state.run" || minOf(layer.frame.w, layer.frame.h) > 70 || maxOf(layer.frame.w, layer.frame.h) > 120) return@mapIndexedNotNull null
        val effect = button.arg?.let(StateProgram::parse)?.commands?.firstOrNull()?.effect as? StateProgram.Effect.Assign
        if (effect == null || effect.symbol == "=") return@mapIndexedNotNull null
        val isMarked = spec.layers.any { other ->
            SpecLayout.collide(other.frame, layer.frame) && other.flattened.any { inner ->
                when (val content = inner.content) {
                    is LayerContent.Icon -> signs.any { it in content.symbol }
                    is LayerContent.Text -> listOf("en", "ar").any { language -> content.value.resolved(language).any { it in "+−-" } }
                    else -> false
                }
            }
        }
        if (isMarked) null else index to (if (effect.symbol == "+=") "plus" else "minus")
    }

    private fun unmarked(spec: WidgetSpec): List<String> = bare(spec).map { (index, icon) ->
        "layers[$index]: nothing drawn says that this is a button: put a small shape and a `$icon` icon inside its frame, in free space beside the texts and dots"
    }

    /** The empty squares of a row under its plus and minus are where the model wanted the signs: they become them. */
    private fun inRows(spec: WidgetSpec): WidgetSpec {
        val missing = bare(spec)
        return spec.copy(layers = spec.layers.map { layer ->
            val stack = (layer.content as? LayerContent.Stack)?.takeIf { it.axis == "horizontal" } ?: return@map layer
            val over = missing.filter { (index, _) -> SpecLayout.collide(spec.layers[index].frame, layer.frame) && (spec.layers[index].mirror == true) == (layer.mirror == true) }
                .sortedBy { (index, _) -> spec.layers[index].frame.x }
            val squares = stack.children.indices.filter { index ->
                val frame = stack.children[index].frame
                stack.children[index].content is LayerContent.Shape && minOf(frame.w, frame.h) >= 16 && maxOf(frame.w, frame.h) <= 70
            }
            if (over.isEmpty() || over.size != squares.size) return@map layer
            val children = stack.children.toMutableList()
            for ((square, button) in squares.zip(over)) {
                val side = minOf(children[square].frame.w, children[square].frame.h)
                children[square] = children[square].copy(content = LayerContent.Icon("${button.second}.circle.fill", Math.round(side * 0.85).toDouble(), "@fg"))
            }
            layer.copy(content = stack.copy(children = children))
        })
    }

    /** Draws the missing signs where the button stands on nothing but a card, so the answer needn't go back. */
    fun signed(written: WidgetSpec): WidgetSpec {
        if (written.state.isEmpty() || written.family.isLockScreen) return written
        val spec = inRows(written)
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
}
