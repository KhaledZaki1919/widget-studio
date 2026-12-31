package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.spec.StateMath
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * Bigger slips with one meaning (ADR-066, eval 2026-12-31): a calculation written where its result belongs, and a text that was left in
 * English. Twin of AIReplyRepair.swift; both run `stack-repair.json`.
 */
internal object AIReplyRepair {
    private fun text(value: JsonElement?): String? = (value as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull

    // MARK: Calculations

    /**
     * `"progress": "div (sub 4 pending) 4"` or `{{gte cups 8}}` → a variable of its own and `{{state.calc1}}`. The whole reply at once, so
     * every size reads the same variables.
     */
    fun calculations(root: JsonObject): JsonObject {
        val entries = (root["state"] as? JsonArray)?.takeIf { it.isNotEmpty() } ?: return root
        val made = Calculations(entries)
        val result = root.toMutableMap()
        root["layers"]?.let { result["layers"] = made.read(it) }
        (root["sizes"] as? JsonObject)?.let { sizes ->
            val changed = sizes.toMutableMap()
            for (key in sizes.keys.sorted()) {
                val layout = (sizes[key] as? JsonObject)?.toMutableMap() ?: continue
                layout["layers"]?.let { layout["layers"] = made.read(it) }
                changed[key] = JsonObject(layout)
            }
            result["sizes"] = JsonObject(changed)
        }
        if (made.added.isNotEmpty()) result["state"] = JsonArray(entries + made.added)
        return JsonObject(result)
    }

    private class Calculations(entries: JsonArray) {
        private val keys = entries.mapNotNull { text((it as? JsonObject)?.get("key")) }.toSet()
        private val known = mutableMapOf<String, String>()
        val added = mutableListOf<JsonElement>()

        init {
            for (entry in entries.mapNotNull { it as? JsonObject }) {
                val key = text(entry["key"]) ?: continue
                text(entry["formula"])?.let { known[AIStackRepair.names(it)] = key }
            }
        }

        fun read(value: JsonElement): JsonElement = when (value) {
            is JsonArray -> JsonArray(value.map(::read))
            is JsonObject -> {
                val fields = value.toMutableMap()
                for (key in value.keys.sorted()) {
                    if (key == "arg") continue
                    val old = value.getValue(key)
                    val written = text(old)
                    if (written == null) {
                        fields[key] = read(old)
                        continue
                    }
                    // These two hold one value, with or without the braces.
                    val variable = if (key == "progress" || key == "values") variable(written) else null
                    if (variable != null) fields[key] = JsonPrimitive("{{state.$variable}}")
                    else if ("{{" in written) fields[key] = JsonPrimitive(inline(written))
                }
                JsonObject(fields)
            }
            else -> value
        }

        /** Each `{{…}}` of a text, counting the braces inside it. */
        private fun inline(text: String): String {
            val result = StringBuilder()
            var rest = 0
            while (true) {
                val start = text.indexOf("{{", rest)
                if (start < 0) return result.append(text, rest, text.length).toString()
                result.append(text, rest, start)
                var depth = 1
                var index = start + 2
                while (index < text.length && depth > 0) {
                    if (text.startsWith("{{", index)) { depth++; index += 2 }
                    else if (text.startsWith("}}", index)) { depth--; index += 2 }
                    else index++
                }
                val whole = text.substring(start, index)
                result.append(variable(whole)?.let { "{{state.$it}}" } ?: whole)
                rest = index
            }
        }

        /** The key of the calculation in [text], made when it is new; null when it isn't one or names something the widget doesn't have. */
        private fun variable(text: String): String? {
            val formula = AIStackRepair.names(text).trim()
            if (' ' !in formula || StateMath.parse(formula) == null) return null
            val words = formula.split(' ', '(', ')').filter { it.isNotEmpty() }
            if (!words.all { it in StateMath.operations || StateMath.number(it) != null || it.substringBefore('.') in keys }) return null
            known[formula]?.let { return it }
            val key = (1..99).map { "calc$it" }.firstOrNull { it !in keys && it !in known.values } ?: "calc"
            known[formula] = key
            added += JsonObject(mapOf("key" to JsonPrimitive(key), "formula" to JsonPrimitive(formula)))
            return key
        }
    }

    // MARK: Words

    /**
     * Words a tracker uses beside a number. A text of only these, written once for both languages, gets its Arabic here; a name or any
     * other word stays as written.
     */
    private val arabic = mapOf(
        "cup" to "كوب", "cups" to "كوب", "glass" to "كوب", "glasses" to "كوب", "day" to "يوم", "days" to "يوم", "today" to "اليوم", "week" to "الأسبوع", "month" to "الشهر",
        "done" to "تم", "completed" to "تم", "of" to "من", "goal" to "الهدف", "total" to "المجموع", "best" to "الأفضل", "streak" to "على التوالي", "minute" to "دقيقة",
        "minutes" to "دقيقة", "min" to "دقيقة", "hour" to "ساعة", "hours" to "ساعة", "step" to "خطوة", "steps" to "خطوة", "page" to "صفحة", "pages" to "صفحة",
        "habit" to "عادة", "habits" to "عادة", "time" to "مرة", "times" to "مرة", "left" to "", "remaining" to "",
    )

    /** "{{state.cups.remaining}} cups left" → "باقي {{state.cups.remaining}} كوب"; null when a word isn't known or there is none. */
    fun arabic(text: String): String? {
        val result = StringBuilder()
        val word = StringBuilder()
        var words = 0
        var isLeft = false
        var depth = 0
        fun flush(): Boolean {
            if (word.isEmpty()) return true
            val known = arabic[word.toString().lowercase()] ?: return false
            if (known.isEmpty()) isLeft = true
            result.append(known)
            words++
            word.clear()
            return true
        }
        for (character in text) {
            if (depth == 0 && character.code < 128 && character.isLetter()) {
                word.append(character)
                continue
            }
            if (!flush()) return null
            if (character == '{') depth++ else if (character == '}') depth = maxOf(depth - 1, 0)
            if (depth == 0 && character.isLetter()) return null
            result.append(character)
        }
        if (!flush()) return null
        if (words == 0) return fraction(text)
        val line = result.split(' ').filter { it.isNotEmpty() }.joinToString(" ")
        return if (isLeft) "باقي $line".trim() else line
    }

    /**
     * Half of "3 / 8" in a text of its own: beside its number on the other side, the stroke has to change ends. Digits alone are drawn
     * from the left in both languages (ADR-010).
     */
    private fun fraction(text: String): String? {
        val line = text.trim()
        if (line.length < 2 || line.count { it == '/' } != 1) return null
        if (line.startsWith("/")) return line.drop(1).trim() + " /"
        return if (line.endsWith("/")) "/ " + line.dropLast(1).trim() else null
    }

    /** The texts of a layer and its children, in both languages. */
    fun words(layers: JsonElement): JsonElement = when (layers) {
        is JsonArray -> JsonArray(layers.map(::words))
        is JsonObject -> {
            val fields = layers.toMutableMap()
            for (key in listOf("value", "text")) {
                val value = fields[key] ?: continue
                val english = text(value) ?: text((value as? JsonObject)?.get("en")) ?: continue
                val written = text((value as? JsonObject)?.get("ar"))
                if (written != null && written != english) continue
                arabic(english)?.let { fields[key] = JsonObject(mapOf("en" to JsonPrimitive(english), "ar" to JsonPrimitive(it))) }
            }
            for (key in listOf("children", "spans")) fields[key]?.let { fields[key] = words(it) }
            JsonObject(fields)
        }
        else -> layers
    }
}
