package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SpecLayout
import com.khaled.widgetstudio.spec.BindingNames
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.StateProgram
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

    /** A plus or a minus nobody can see is no button. */
    private fun unmarked(spec: WidgetSpec): List<String> = spec.layers.mapIndexedNotNull { index, layer ->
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
        if (isMarked) null
        else "layers[$index]: nothing drawn says that this is a button: put a small shape and a `${if (effect.symbol == "+=") "plus" else "minus"}` icon inside its frame, in free space beside the texts and dots"
    }
}
