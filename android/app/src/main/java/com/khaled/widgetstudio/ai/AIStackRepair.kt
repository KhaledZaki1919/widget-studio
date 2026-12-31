package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.render.Drawing
import com.khaled.widgetstudio.spec.StateMath
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull

/**
 * Small slips that real models make in trackers and that have only one meaning (ADR-065, eval 2026-12-31): a size written as text,
 * a ring or a row of dots in a stack without the size it needs there, and `state.` before a name in a formula or a command.
 * Twin of AIStackRepair.swift; both run `reply-fixes.json`.
 */
internal object AIStackRepair {
    private val numbers = listOf(
        "width", "height", "size", "spacing", "padding", "cornerRadius", "lineWidth", "dotSize", "gap", "rows", "cols", "columns", "maxLines",
        "minScale", "tracking", "opacity", "radius", "startAngle", "sweep", "minLength",
    )
    /** Other names of `start`, `center` and `end`. */
    private val sides = mapOf(
        "leading" to "start", "left" to "start", "top" to "start", "flex-start" to "start", "trailing" to "end", "right" to "end", "bottom" to "end", "flex-end" to "end",
        "middle" to "center", "baseline" to "center", "firstTextBaseline" to "center", "stretch" to "center",
    )
    private val prefix = Regex("(?<![A-Za-z0-9._-])state\\.")

    /** Across the parent's axis, when the reply gives it. */
    private class Parent(val axis: String, val across: Double?)

    fun layers(layers: JsonElement): JsonElement = repaired(layers, null)

    /** `sub 4 state.water`, `{{state.water}} += 1` → the names alone. */
    fun names(text: String): String = text.replace("{", "").replace("}", "").replace(prefix, "")

    /**
     * `add a b c` is a sum. And "4 less the ones done" that names three of the widget's four daily things means all four: with one left
     * out, something is always left (eval 2026-12-31, three answers in a row). A goal typed as a number (`sub 8 cups`) is the goal itself,
     * or the widget would go on counting to 8 after the user made it 10.
     */
    fun formula(text: String, daily: List<String>, goals: Map<String, Double> = emptyMap()): String {
        var formula = names(text).trim()
        if (StateMath.parse(formula) == null) {
            val summed = formula.replace(Regex("(?<![A-Za-z0-9._-])add(?= )"), "sum")
            if (StateMath.parse(summed) != null) formula = summed
        }
        for (pattern in listOf(Regex("sub (\\d+) \\(count ([^()]+)\\)"), Regex("div \\(count ([^()]+)\\) (\\d+)"))) {
            if (!pattern.matches(formula)) continue
            val words = formula.split(' ', '(', ')').filter { it.isNotEmpty() }
            val isLeft = words[0] == "sub"
            val whole = (if (isLeft) words[1] else words.last()).toIntOrNull()
            val named = if (isLeft) words.drop(3) else words.drop(2).dropLast(1)
            if (whole != daily.size || named.size != daily.size - 1 || named.toSet().size != named.size || !daily.containsAll(named)) continue
            val all = "(count ${daily.joinToString(" ")})"
            formula = if (isLeft) "sub ${daily.size} $all" else "div $all ${daily.size}"
        }
        for ((key, goal) in goals) {
            val typed = if (goal == Math.rint(goal)) goal.toLong().toString() else goal.toString()
            for ((from, to) in listOf("sub $typed $key" to "sub $key.goal $key", "div $key $typed" to "div $key $key.goal", "gte $key $typed" to "gte $key $key.goal"))
                formula = formula.replace(Regex("(?<![A-Za-z0-9._-])" + Regex.escape(from) + "(?![A-Za-z0-9._-])"), to)
        }
        return formula
    }

    /** What a day can finish: the check marks, and the counts with a goal. */
    fun daily(entries: JsonArray): List<String> = entries.mapNotNull { it as? JsonObject }.filter { entry ->
        (entry["formula"] == null || entry["formula"] is JsonNull) && text(entry["reset"]) == "daily" && (text(entry["type"]) == "flag" || (number(entry["goal"]) ?: 0.0) > 0)
    }.mapNotNull { text(it["key"]) }

    fun variables(state: JsonElement): JsonElement = (state as? JsonArray)?.let { entries ->
        val daily = daily(entries)
        val goals = entries.mapNotNull { it as? JsonObject }.filter { (it["formula"] == null || it["formula"] is JsonNull) && text(it["type"]) != "flag" }
            .mapNotNull { entry -> text(entry["key"])?.let { key -> number(entry["goal"])?.takeIf { it > 0 }?.let { key to it } } }.toMap()
        JsonArray(entries.map { entry ->
            val fields = entry as? JsonObject ?: return@map entry
            val changed = fields.toMutableMap()
            text(fields["formula"])?.let { changed["formula"] = JsonPrimitive(formula(it, daily, goals)) }
            // Names belong to a choice; an empty list on anything else says that there are none.
            if ((fields["options"] as? JsonArray)?.isEmpty() == true && text(fields["type"]) != "choice") changed.remove("options")
            JsonObject(changed)
        })
    } ?: state

    private fun text(value: JsonElement?): String? = (value as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
    private fun number(value: JsonElement?): Double? = (value as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
    /** The same color, or two that differ by less than 1.8 : 1. */
    private fun isOneColor(first: String, second: String): Boolean {
        if (first.equals(second, ignoreCase = true)) return true
        val (a, b) = listOf(first, second).map { if (it.length == 7) Drawing.parseHex(it) ?: return false else return false }
        return AIWidgetParser.contrast(a, b) < 1.8
    }

    private fun written(value: Double) = if (value == Math.rint(value) && Math.abs(value) < 1e9) JsonPrimitive(value.toLong()) else JsonPrimitive(value)

    private fun repaired(layers: JsonElement, parent: Parent?): JsonElement {
        val entries = layers as? JsonArray ?: return layers
        return JsonArray(entries.map { entry ->
            val fields = (entry as? JsonObject)?.toMutableMap() ?: return@map entry
            for (key in numbers) {
                val written = text(fields[key]) ?: continue
                val value = written.trim().toDoubleOrNull()?.takeIf { it.isFinite() }
                if (value != null) fields[key] = written(value)
                else if (key == "width" || key == "height") fields.remove(key)   // "auto", "fill", "100%": the natural size
            }
            if (text(fields["type"]) == "stack") for (key in listOf("alignItems", "justify")) {
                val side = text(fields[key])
                if (side != null) fields[key] = JsonPrimitive(sides[side] ?: side) else fields.remove(key)
            }
            // An empty optional list means that there is none (eval 2026-12-31: four answers in a row kept `"spans": []`).
            for (key in listOf("spans", "levelColors", "colors", "points")) if ((fields[key] as? JsonArray)?.isEmpty() == true) fields.remove(key)
            // What is on and what is off in (almost) one color shows nothing.
            for ((on, off) in listOf("color" to "trackColor", "onColor" to "offColor")) {
                val first = text(fields[on]) ?: continue
                val second = text(fields[off]) ?: continue
                if (first != "@accent" && isOneColor(first, second)) fields[on] = JsonPrimitive("@accent")
            }
            // A text on an arc stands alone; inside a stack an arc without a size bends plain words (eval 2026-12-31).
            if (parent != null && text(fields["type"]) == "text" && (number((fields["path"] as? JsonObject)?.get("arc")) ?: 0.0) == 0.0) fields.remove("path")
            if (parent != null && parent.axis in listOf("horizontal", "vertical", "grid")) size(fields, parent)
            if (text(fields["type"]) == "button" && text(fields["action"]) == "state.run") text(fields["arg"])?.let { fields["arg"] = JsonPrimitive(names(it)) }
            fields["children"]?.let { children ->
                val axis = text(fields["axis"]) ?: "vertical"
                val (side, short) = if (axis == "horizontal") "height" to "h" else "width" to "w"
                val across = (number(fields[side]) ?: number((fields["frame"] as? JsonObject)?.get(short)))?.let { it - 2 * (number(fields["padding"]) ?: 0.0) }
                fields["children"] = repaired(children, Parent(axis, across))
            }
            JsonObject(fields)
        })
    }

    /** What fills the space it is given needs a size along the stack. */
    private fun size(fields: MutableMap<String, JsonElement>, parent: Parent) {
        val along = if (parent.axis == "horizontal") "width" else "height"
        val other = if (parent.axis == "horizontal") "height" else "width"
        if ((number(fields[along]) ?: 0.0) > 0) return
        when (text(fields["type"])) {
            "dotGrid" -> {
                val dot = number(fields["dotSize"]) ?: return
                val count = number(fields[if (along == "width") "cols" else "rows"]) ?: return
                if (dot <= 0 || count !in 1.0..60.0) return
                fields[along] = written(count * dot + (count - 1) * (number(fields["gap"]) ?: 0.0))
            }
            "ring", "analogClock" -> fields[along] = written(maxOf(number(fields[other]) ?: minOf(parent.across ?: 32.0, 64.0), 8.0))
            "progressBar" -> fields[along] = JsonPrimitive(if (along == "width") 60 else 6)
            "shape" -> {
                val isRound = text(fields["kind"]) in listOf("circle", "capsule")
                fields[along] = if (isRound) written(maxOf(number(fields[other]) ?: minOf(parent.across ?: 12.0, 12.0), 1.0)) else JsonPrimitive(1)
            }
        }
    }
}
