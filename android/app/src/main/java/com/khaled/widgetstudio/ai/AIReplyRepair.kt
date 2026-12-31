package com.khaled.widgetstudio.ai

import android.graphics.Color
import com.khaled.widgetstudio.render.Drawing
import com.khaled.widgetstudio.spec.Bindings
import com.khaled.widgetstudio.spec.StateMath
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/**
 * Bigger slips with one meaning (ADR-066, eval 2026-12-31): a calculation written where its result belongs, and a text that was left in
 * English. Twin of AIReplyRepair.swift; both run `stack-repair.json`.
 */
internal object AIReplyRepair {
    private fun text(value: JsonElement?): String? = (value as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull

    private val inventory = Regex("\"inventory\"\\s*:\\s*\\[[\\s\\S]*?\\]\\s*,\\s*(?=\"[A-Za-z]+\"\\s*:)")

    /** One closing bracket too many, in the middle or after the end (AIReplyRepair.swift). What is missing is never added, and two objects in a row stay two. */
    fun withoutStrayBrackets(text: String): String? {
        val start = text.indexOf('{')
        if (start < 0) return null
        val open = ArrayDeque<Char>()
        val result = StringBuilder()
        var dropped = 0
        var inString = false
        var escaped = false
        for (index in start until text.length) {
            val c = text[index]
            if (inString) {
                if (escaped) escaped = false else if (c == '\\') escaped = true else if (c == '"') inString = false
            } else if (c == '"') {
                inString = true
            } else if (c == '{' || c == '[') {
                open.addLast(if (c == '{') '}' else ']')
            } else if (c == '}' || c == ']') {
                if (open.lastOrNull() != c) {
                    if (++dropped > 2) return null
                    continue
                }
                open.removeLast()
                if (open.isEmpty()) return if ('{' in text.substring(index + 1)) null else result.append(c).toString()
            }
            result.append(c)
        }
        return null
    }

    /**
     * The inventory only describes the image, and it is where small models break the JSON: `["Ring", \"المياه\" card, …]`, twice in
     * three first answers. An answer that can't be read is read again without it.
     */
    fun withoutInventory(text: String): String = text.replace(inventory, "\"inventory\": [], ")

    // MARK: Calculations

    /**
     * `"progress": "div (sub 4 pending) 4"` or `{{gte cups 8}}` → a variable of its own and `{{state.calc1}}`. The whole reply at once, so
     * every size reads the same variables.
     */
    fun calculations(root: JsonObject): JsonObject {
        val entries = (root["state"] as? JsonArray)?.takeIf { it.isNotEmpty() } ?: return root
        val made = Calculations(entries, text((root["palette"] as? JsonObject)?.get("bg"))?.let(Drawing::parseHex))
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

    private class Calculations(entries: JsonArray, private val background: Int?) {
        private val keys = entries.mapNotNull { text((it as? JsonObject)?.get("key")) }.toSet()
        private val known = mutableMapOf<String, String>()
        val added = mutableListOf<JsonElement>()
        private val formulas = mutableMapOf<String, String>()
        private val goals = mutableSetOf<String>()
        private val flags = mutableSetOf<String>()
        private val daily = mutableSetOf<String>()

        /** What a day can finish, in the widget's order. */
        private val things = AIStackRepair.daily(entries)

        init {
            for (entry in entries.mapNotNull { it as? JsonObject }) {
                val key = text(entry["key"]) ?: continue
                if (text(entry["reset"]) == "daily") daily += key
                val formula = text(entry["formula"])?.let(AIStackRepair::names)
                if (formula != null) {
                    formulas[key] = formula
                    known[formula] = key
                } else if (text(entry["type"]) == "flag") flags += key
                else if (entry["goal"] != null && entry["goal"] !is JsonNull) goals += key
            }
        }

        fun read(value: JsonElement): JsonElement = when (value) {
            is JsonArray -> JsonArray(value.filterNot(::isBareFlag).ifEmpty { return value }.map(::read))
            is JsonObject -> {
                val fields = value.toMutableMap()
                (value["children"] as? JsonArray)?.let { fields["children"] = withHistory(it) }
                for (key in value.keys.sorted()) {
                    if (key == "arg") continue
                    val old = fields.getValue(key)
                    val written = text(old)
                    if (written == null) {
                        fields[key] = read(old)
                        continue
                    }
                    // These two hold one value, with or without the braces.
                    val variable = if (key == "progress" || key == "values") variable(written) else null
                    val share = if (variable == null && key == "progress") share(written) else null
                    if (variable != null) fields[key] = JsonPrimitive("{{state.$variable}}")
                    else if (share != null) fields[key] = JsonPrimitive(share)
                    else if ("{{" in written) fields[key] = JsonPrimitive(inline(written))
                }
                if (text(fields["type"]) == "dotGrid" && text(fields["offColor"])?.let(::isLost) == true && "{{state." in text(fields["values"]).orEmpty()) fields["offColor"] = JsonPrimitive("@dim")
                JsonObject(fields)
            }
            else -> value
        }

        /** A row of 5 to 7 dots without values, beside what one daily variable shows, is that variable's days (twice in the live runs). */
        private fun withHistory(children: JsonArray): JsonArray {
            val written = children.toString()
            val key = daily.filter { "{{state.$it}}" in written || "{{state.$it." in written || "{{field.${it}Name}}" in written }.singleOrNull() ?: return children
            return JsonArray(children.map { item ->
                val fields = item as? JsonObject ?: return@map item
                fun isNone(name: String) = fields[name] == null || fields[name] is JsonNull
                val columns = (fields["cols"] as? JsonPrimitive)?.content?.toIntOrNull() ?: 0
                if (text(fields["type"]) != "dotGrid" || !isNone("values") || !isNone("mask") || (fields["rows"] as? JsonPrimitive)?.content != "1" || columns !in 5..7) return@map item
                JsonObject(fields + ("values" to JsonPrimitive(if (columns == 7) "{{state.$key.weekHistory}}" else "{{state.$key.history}}")))
            })
        }

        /** The days that weren't done, almost in the color of the widget: a row of days nobody can count (twice in the live runs). */
        private fun isLost(color: String): Boolean {
            val off = Drawing.parseHex(color) ?: return false
            return background != null && Color.alpha(off) == 255 && AIWidgetParser.contrast(background, off) < 1.35
        }

        /** The 0 or 1 of a habit written beside its own check mark says nothing. */
        private fun isBareFlag(layer: JsonElement): Boolean {
            val fields = layer as? JsonObject ?: return false
            if (text(fields["type"]) != "text") return false
            val written = text(fields["value"]) ?: text((fields["value"] as? JsonObject)?.get("en")) ?: return false
            return flags.any { written.trim() == "{{state.$it}}" }
        }

        /** `"{{state.done}} / 4"`: the count and what it is out of, written as people read it. */
        private fun ratio(text: String): String? {
            val sides = text.split('/').map { it.trim() }
            if (sides.size != 2) return null
            val key = Bindings.soleBinding(sides[0])?.takeIf { it.startsWith("state.") }?.drop(6)?.takeIf { '.' !in it } ?: return null
            if (key in goals && Bindings.soleBinding(sides[1]) == "state.$key.goal") return "{{state.$key.progress}}"
            if ((StateMath.number(sides[1]) ?: return null) <= 0) return null
            return variable("div ${formulas[key]?.let { "($it)" } ?: key} ${sides[1]}")?.let { "{{state.$it}}" }
        }

        /**
         * A ring takes a share, so a count bound to it is full from the first one: 3 cups of 8 are `cups.progress`, and "2 of 4 left" is
         * two of four done.
         */
        private fun share(text: String): String? {
            ratio(text)?.let { return it }
            val raw = Bindings.soleBinding(text)?.takeIf { it.startsWith("state.") } ?: return null
            val key = raw.drop(6)
            if (key in goals) return "{{state.$key.progress}}"
            // "4 less the ones done" of four things: the ones done, out of four.
            val formula = formulas[key].orEmpty()
            if (things.size > 1 && formula.startsWith("sub ${things.size} (") && formula.endsWith(")")) {
                val done = formula.removePrefix("sub ${things.size} ")
                if (StateMath.parse("not $done") != null) return variable("div $done ${things.size}")?.let { "{{state.$it}}" }
            }
            val words = formulas[key]?.split(' ')?.filter { it.isNotEmpty() } ?: return null
            if (words.size <= 2 || words[0] !in listOf("left", "count") || words.drop(1).any { '(' in it }) return null
            return variable("div (count ${words.drop(1).joinToString(" ")}) ${words.size - 1}")?.let { "{{state.$it}}" }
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
