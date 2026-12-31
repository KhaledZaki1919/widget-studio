package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.IconWhitelist
import com.khaled.widgetstudio.render.Drawing
import com.khaled.widgetstudio.spec.Bindings
import com.khaled.widgetstudio.spec.StateMath
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.StateVariable
import com.khaled.widgetstudio.spec.WidgetStates
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlin.math.abs
import kotlin.math.floor

/**
 * Reads the "version 1" widget format (theme, settings, state, computed, actions, layouts, refresh; `$` references, `op`
 * calculations, `List` and `when`) and writes the same widget as a native reply (ADR-060, ReferenceFormat.swift). A reply is
 * that format when it has `version` and `layouts` and no `specVersion`. The result then passes every check an AI reply passes.
 * Data only: an operation, node, command or property this converter doesn't know is refused with its path, never dropped.
 */
internal object ReferenceFormat {
    fun matches(root: JsonObject) = "version" in root && "layouts" in root && "specVersion" !in root

    fun convert(root: JsonObject): JsonObject = ReferenceReader(root).convert()

    fun refuse(path: String, message: String): Nothing = throw AIValidationError("$path: $message")

    /** `8`, `0.5`, `-2.25`: the same text on both platforms. */
    fun plain(value: Double): String {
        val scaled = Math.round(abs(value) * 1_000_000)
        val fraction = (scaled % 1_000_000).toString().padStart(6, '0').trimEnd('0')
        return (if (value < 0 && scaled > 0) "-" else "") + scaled / 1_000_000 + if (fraction.isEmpty()) "" else ".$fraction"
    }

    /** A number as JSON: whole numbers without a point, others with at most two decimals. */
    fun json(value: Double): JsonElement {
        val cents = Math.round(value * 100)
        return if (cents % 100 == 0L) JsonPrimitive(cents / 100) else JsonPrimitive(cents / 100.0)
    }

    fun number(value: JsonElement?): Double? = (value as? JsonPrimitive)?.takeUnless { it.isString }?.doubleOrNull?.takeIf { it.isFinite() }

    fun string(value: JsonElement?): String? = (value as? JsonPrimitive)?.takeIf { it.isString }?.content

    fun fields(value: JsonElement?, path: String, allowed: Set<String>? = null): JsonObject {
        val fields = value as? JsonObject ?: refuse(path, "must be an object")
        if (allowed != null) fields.keys.sorted().firstOrNull { it !in allowed }?.let { refuse("$path.$it", "unknown property") }
        return fields
    }

    fun text(value: JsonElement?, path: String, limit: Int = 100): String {
        val text = string(value)
        if (text.isNullOrBlank() || text.length > limit || "{{" in text) refuse(path, "must be a plain text of at most $limit characters")
        return text
    }

    /** A state key from any name. */
    fun key(name: String): String {
        val safe = name.filter { it.code < 128 && (it.isLetterOrDigit() || it == '_') }
        return if (StateProgram.isKey(safe) && safe != "now") safe else "v$safe"
    }

    fun isColor(text: String) = Drawing.parseHex(text) != null
}

/** One row of a list setting. [key]: its yes/no variables start with it. [field]: the text field with its name. */
private data class Item(val key: String, val field: String)

private class Counter(val variable: StateVariable, val goalSetting: String?)

/** What an expression gives. Texts and colors may differ by condition: each choice holds when all its [Choice.conditions] do. */
private sealed class Value {
    data class Number(val node: StateMath.Node) : Value()
    data class Text(val choices: List<Choice>) : Value()
}

private data class Choice(val conditions: List<String>, val text: String)

private class Box(val x: Double, val y: Double, val w: Double, val h: Double) {
    fun json() = JsonObject(mapOf("x" to x, "y" to y, "w" to w, "h" to h).mapValues { ReferenceFormat.json(it.value) })
}

/** [tokens]: theme names that became `@bg`, `@fg`, `@accent`. */
private class Palette(val colors: Map<String, String>, val tokens: Map<String, String>)

private class Canvas(val palette: Palette, val isLock: Boolean) {
    val layers = mutableListOf<JsonElement>()
    /** Tap areas come last, over everything else. */
    val buttons = mutableListOf<JsonElement>()

    /** A color with the palette's token, so the editor's colors reach it; the Lock Screen has one tint. */
    fun color(hex: String, theme: Map<String, String>): String =
        if (isLock) "#FFFFFF" else palette.tokens.entries.sortedBy { it.value }.firstOrNull { theme[it.key] == hex }?.value ?: hex
}

/** A node after its properties were read, with the row of the list it is in. */
private class Node(val type: String, val fields: JsonObject, val path: String, val item: Item?) {
    var conditions = emptyList<String>()
    val children = mutableListOf<Node>()
    /** Two neighbors that take turns share one place. */
    var other: Node? = null

    fun number(name: String): Double? = ReferenceFormat.number(fields[name])
    fun fills(name: String) = ReferenceFormat.string(fields[name]) == "fill"
}

private class ReferenceReader(private val root: JsonObject) {
    private val theme = mutableMapOf<String, String>()
    private val settings = mutableMapOf<String, JsonObject>()
    private val lists = mutableMapOf<String, List<Item>>()
    private val fields = mutableListOf<JsonElement>()
    private val counters = sortedMapOf<String, Counter>()
    private val logs = mutableListOf<String>()
    /** In the order they were added. */
    private val states = linkedMapOf<String, StateVariable>()
    private var computed = JsonObject(emptyMap())
    private val known = mutableMapOf<String, Value>()
    private val active = mutableSetOf<String>()
    private val actions = mutableMapOf<String, JsonObject>()
    private val usedActions = mutableSetOf<String>()
    private val notes = mutableListOf<String>()
    /** Formula text to the variable that calculates it. */
    private val formulas = mutableMapOf<String, String>()
    /** Day log and key to its yes/no variable. */
    private val flags = mutableMapOf<String, String>()

    private fun refuse(path: String, message: String): Nothing = ReferenceFormat.refuse(path, message)
    private fun number(value: JsonElement?) = ReferenceFormat.number(value)
    private fun string(value: JsonElement?) = ReferenceFormat.string(value)
    private fun plain(value: Double) = ReferenceFormat.plain(value)

    fun convert(): JsonObject {
        ReferenceFormat.fields(root, "$", setOf("version", "name", "theme", "settings", "state", "computed", "actions", "layouts", "refresh", "notDone"))
        if (number(root["version"]) != 1.0) refuse("$.version", "this app reads version 1; the file is from a newer format")
        val name = ReferenceFormat.text(root["name"], "$.name", 60)
        val palette = readTheme()
        readRefresh()
        computed = ReferenceFormat.fields(root["computed"] ?: JsonObject(emptyMap()), "$.computed")
        readSettings()
        readState()
        readActions()
        for (key in computed.keys.sorted()) reference("\$computed.$key", null, "$.computed.$key")
        val layouts = readLayouts(palette)
        actions.keys.sorted().firstOrNull { it !in usedActions }?.let { refuse("$.actions.$it", "no button uses this action") }
        if (states.size > WidgetStates.MAX_VARIABLES) refuse("$.state", "needs ${states.size} variables; at most ${WidgetStates.MAX_VARIABLES}")
        val main = listOf("small", "medium", "large", "xlarge", "inline", "circular", "rectangular").firstOrNull { it in layouts } ?: "small"
        return JsonObject(mapOf(
            "specVersion" to JsonPrimitive(2), "name" to both(name), "family" to JsonPrimitive(main), "theme" to JsonPrimitive("dark"),
            "palette" to JsonObject(palette.colors.mapValues { JsonPrimitive(it.value) }),
            "background" to JsonObject(mapOf("type" to JsonPrimitive("solid"), "color" to JsonPrimitive("@bg"))),
            "fields" to JsonArray(fields), "state" to JsonArray(states.values.map(::json)), "layers" to JsonArray(layouts.getValue(main)),
            "wiring" to JsonArray(notes.map { note ->
                JsonObject(mapOf("element" to JsonPrimitive(note), "shows" to JsonNull, "tap" to JsonNull, "states" to JsonNull, "decorative" to JsonPrimitive(note)))
            }),
            "sizes" to JsonObject((layouts - main).mapValues { JsonObject(mapOf("layers" to JsonArray(it.value))) }),
        ))
    }

    private fun both(text: String) = JsonObject(mapOf("en" to JsonPrimitive(text), "ar" to JsonPrimitive(text)))

    private fun json(variable: StateVariable) = JsonObject(buildMap {
        put("key", JsonPrimitive(variable.key))
        put("initial", ReferenceFormat.json(variable.initial))
        put("reset", JsonPrimitive(variable.reset))
        variable.min?.let { put("min", ReferenceFormat.json(it)) }
        variable.max?.let { put("max", ReferenceFormat.json(it)) }
        variable.goal?.let { put("goal", ReferenceFormat.json(it)) }
        variable.formula?.let { put("formula", JsonPrimitive(it)) }
        variable.type?.let { put("type", JsonPrimitive(it)) }
    })

    // MARK: Theme, refresh

    private fun readTheme(): Palette {
        var differs = false
        for ((name, value) in ReferenceFormat.fields(root["theme"], "$.theme").toSortedMap()) {
            val pair = ReferenceFormat.fields(value, "$.theme.$name", setOf("light", "dark"))
            for (scheme in listOf("light", "dark")) {
                val hex = string(pair[scheme])
                if (hex == null || hex.length != 7 || !ReferenceFormat.isColor(hex)) refuse("$.theme.$name.$scheme", "must be a #RRGGBB color")
            }
            differs = differs || pair["light"] != pair["dark"]
            theme[name] = string(pair["dark"]).orEmpty().uppercase()
        }
        fun pick(wanted: List<String>, taken: List<String>): String = wanted.firstOrNull { it in theme && it !in taken }
            ?: theme.keys.sorted().firstOrNull { it !in taken } ?: refuse("$.theme", "needs at least a ground, an ink and an accent color")
        val ground = pick(listOf("ground", "background", "bg", "surface"), emptyList())
        val ink = pick(listOf("ink", "text", "fg", "foreground"), listOf(ground))
        val accent = pick(listOf("accent", "primary", "tint"), listOf(ground, ink))
        if (differs) notes += "The file has light and dark colors; the widget uses the dark ones, and the editor changes them"
        return Palette(mapOf("bg" to theme.getValue(ground), "fg" to theme.getValue(ink), "accent" to theme.getValue(accent)), mapOf(ground to "@bg", ink to "@fg", accent to "@accent"))
    }

    private fun readRefresh() {
        val items = (root["refresh"] ?: return) as? JsonArray ?: refuse("$.refresh", "must be a list")
        // Days start again by themselves here (a midnight redraw is always scheduled).
        items.forEachIndexed { index, item -> if (string(item) != "midnight") refuse("$.refresh[$index]", "only \"midnight\" is known") }
    }

    // MARK: Settings, state, actions

    private fun readSettings() {
        for ((name, value) in ReferenceFormat.fields(root["settings"] ?: JsonObject(emptyMap()), "$.settings").toSortedMap()) {
            val path = "$.settings.$name"
            val setting = ReferenceFormat.fields(value, path, setOf("title", "type", "default"))
            val title = setting["title"]?.let { ReferenceFormat.text(it, "$path.title", 60) } ?: name
            settings[name] = setting
            when (string(setting["type"])) {
                "number" -> if ((number(setting["default"]) ?: Double.MAX_VALUE).let(::abs) > StateProgram.LIMIT) refuse("$path.default", "must be a number")
                "text" -> addField(ReferenceFormat.key(name), title, ReferenceFormat.text(setting["default"], "$path.default"))
                "list" -> {
                    val items = (setting["default"] as? JsonArray)?.takeIf { it.size in 1..12 } ?: refuse("$path.default", "must be a list of 1 to 12 names")
                    lists[name] = items.mapIndexed { index, item ->
                        val text = ReferenceFormat.text(item, "$path.default[$index]")
                        val key = ReferenceFormat.key(name) + (index + 1)
                        addField(key + "Name", "$title ${index + 1}", text)
                        Item(key, key + "Name")
                    }
                }
                else -> refuse("$path.type", "use number, text or list")
            }
        }
    }

    private fun addField(key: String, title: String, value: String) {
        fields += JsonObject(mapOf("key" to JsonPrimitive(key), "type" to JsonPrimitive("text"), "label" to both(title), "default" to JsonPrimitive(value)))
    }

    private fun add(variable: StateVariable) {
        states[variable.key] = variable
    }

    private fun freeKey(wanted: String): String {
        var key = wanted
        var count = 2
        while (key in states) key = wanted + count++
        return key
    }

    private fun readState() {
        for ((name, value) in ReferenceFormat.fields(root["state"], "$.state").toSortedMap()) {
            val path = "$.state.$name"
            val item = ReferenceFormat.fields(value, path, setOf("type", "default", "min", "max", "reset"))
            when (string(item["type"])) {
                "dayLog" -> {
                    item.keys.sorted().firstOrNull { it != "type" }?.let { refuse("$path.$it", "a dayLog has only a type") }
                    logs += name
                }
                "counter" -> {
                    for (limit in listOf("default", "min", "max")) if (item[limit] != null && number(item[limit]) == null) refuse("$path.$limit", "must be a number")
                    val reset = (string(item["reset"]) ?: "never").takeIf { it in StateVariable.resets && it != "custom" } ?: refuse("$path.reset", "use daily, weekly, monthly or never")
                    var variable = StateVariable(ReferenceFormat.key(name), number(item["default"]) ?: 0.0, number(item["min"]), number(item["max"]), reset)
                    val setting = goalSetting(name)
                    val goal = setting?.let { number(settings.getValue(it)["default"]) }
                    if (goal != null) {
                        if (goal <= maxOf(0.0, variable.min ?: 0.0) || goal > (variable.max ?: StateProgram.LIMIT))
                            refuse("$.settings.$setting.default", "the goal of \"$name\" must be above zero and its min, and within its max")
                        variable = variable.copy(goal = goal)
                    }
                    if (variable.key in states) refuse(path, "two names become the same key")
                    counters[name] = Counter(variable, setting.takeIf { goal != null })
                    add(variable)
                }
                else -> refuse("$path.type", "use counter or dayLog")
            }
        }
    }

    /** The one number setting this counter is measured against anywhere in the file (and no other counter is). */
    private fun goalSetting(counter: String): String? {
        val pairs = mutableMapOf<String, MutableSet<String>>()
        fun scan(value: JsonElement) {
            when (value) {
                is JsonArray -> value.forEach(::scan)
                is JsonObject -> {
                    if (string(value["op"]) in setOf("sub", "div", "gte", "gt", "lt", "eq")) {
                        val texts = (value["args"] as? JsonArray).orEmpty().mapNotNull(::string)
                        val state = texts.firstOrNull { it.startsWith("\$state.") }
                        val setting = texts.firstOrNull { it.startsWith("\$settings.") }
                        if (state != null && setting != null) pairs.getOrPut(setting.drop(10)) { mutableSetOf() } += state.drop(7)
                    }
                    value.values.forEach(::scan)
                }
                else -> Unit
            }
        }
        scan(root)
        return pairs.filter { it.value == setOf(counter) && string(settings[it.key]?.get("type")) == "number" }.keys.singleOrNull()
    }

    private fun readActions() {
        for ((name, value) in ReferenceFormat.fields(root["actions"] ?: JsonObject(emptyMap()), "$.actions").toSortedMap()) {
            val path = "$.actions.$name"
            val action = ReferenceFormat.fields(value, path, setOf("do", "target", "by"))
            val command = string(action["do"]).takeIf { it in setOf("increment", "set", "reset", "toggleDay") } ?: refuse("$path.do", "use increment, set, reset or toggleDay")
            val target = string(action["target"]).orEmpty()
            val isLog = command == "toggleDay"
            if (if (isLog) target !in logs else target !in counters) refuse("$path.target", "\"$target\" is not a ${if (isLog) "dayLog" else "counter"} in \"state\"")
            if (command != "increment" && action["by"] != null) refuse("$path.by", "only increment has it")
            actions[name] = action
        }
    }

    /** The yes/no variable of one key in a day log. */
    private fun flag(log: String, name: String): String = flags.getOrPut("$log.$name") {
        freeKey(if (logs.size > 1) ReferenceFormat.key(log) + "_" + name else name).also { add(StateVariable(it, reset = "daily", type = "flag")) }
    }

    // MARK: Expressions

    private fun evaluate(value: JsonElement, item: Item?, path: String, depth: Int = 0): Value {
        if (depth > MAX_DEPTH) refuse(path, "nested too deeply")
        number(value)?.let {
            if (abs(it) > StateProgram.LIMIT) refuse(path, "out of range")
            return Value.Number(StateMath.Node.Number(it))
        }
        (value as? JsonPrimitive)?.takeUnless { it.isString }?.booleanOrNull?.let { return Value.Number(StateMath.Node.Number(if (it) 1.0 else 0.0)) }
        string(value)?.let { text ->
            return when {
                text.startsWith("$$") -> Value.Text(listOf(Choice(emptyList(), literal(text.drop(1), path))))
                text.startsWith("$") -> reference(text, item, path, depth)
                else -> Value.Text(listOf(Choice(emptyList(), literal(text, path))))
            }
        }
        val call = ReferenceFormat.fields(value, path, setOf("op", "args"))
        val name = string(call["op"])
        val args = call["args"] as? JsonArray
        if (name == null || args == null) refuse(path, "needs \"op\" and \"args\"")
        return operation(name, args, item, path, depth)
    }

    private fun literal(text: String, path: String): String {
        if ("{{" in text || text.length > 200) refuse(path, "plain text only, at most 200 characters")
        return text
    }

    private fun reference(text: String, item: Item?, path: String, depth: Int = 0): Value {
        val parts = text.drop(1).split(".")
        if (parts.size != 2) refuse(path, "unknown reference $text")
        val name = parts[1]
        when (parts[0]) {
            "state" -> {
                counters[name]?.let { return Value.Number(StateMath.Node.Reference(it.variable.key, "")) }
                if (name in logs) refuse(path, "$text is a day log: read it with doneToday, streak or leftToday")
            }
            "settings" -> {
                setting(name)?.let { return it }
                if (name in lists) refuse(path, "$text is a list: show it with a List or count it with leftToday")
            }
            "theme" -> theme[name]?.let { return Value.Text(listOf(Choice(emptyList(), it))) }
            "item" -> {
                if (item != null && name == "name") return Value.Text(listOf(Choice(emptyList(), "{{field.${item.field}}}")))
                if (item == null) refuse(path, "$text only works inside a List")
            }
            "computed" -> {
                known[name]?.let { return it }
                computed[name]?.let { expression ->
                    if (!active.add(name)) refuse("$.computed.$name", "depends on itself")
                    val value = evaluate(expression, null, "$.computed.$name", depth + 1)
                    active -= name
                    // A calculation with a name of its own keeps it in the editor's list.
                    val node = (value as? Value.Number)?.node
                    val named = if (node is StateMath.Node.Call) Value.Number(StateMath.Node.Reference(variable(node, name), "")) else value
                    known[name] = named
                    return named
                }
            }
        }
        refuse(path, "unknown reference $text")
    }

    private fun setting(name: String): Value? {
        known["settings.$name"]?.let { return it }
        val setting = settings[name] ?: return null
        if (string(setting["type"]) == "text") return Value.Text(listOf(Choice(emptyList(), "{{field.${ReferenceFormat.key(name)}}}")))
        val number = number(setting["default"])?.takeIf { string(setting["type"]) == "number" } ?: return null
        counters.values.firstOrNull { it.goalSetting == name }?.let { return Value.Number(StateMath.Node.Reference(it.variable.key, "goal")) }
        // A number no counter is measured against: a value of its own, which the editor changes.
        val key = freeKey(ReferenceFormat.key(name))
        add(StateVariable(key, initial = number))
        return Value.Number(StateMath.Node.Reference(key, "")).also { known["settings.$name"] = it }
    }

    /** The calculated variable for a node. */
    private fun variable(node: StateMath.Node, name: String? = null): String {
        val formula = formula(node, true)
        return formulas.getOrPut(formula) { freeKey(ReferenceFormat.key(name ?: "calc${formulas.size + 1}")).also { add(StateVariable(it, formula = formula)) } }
    }

    private fun formula(node: StateMath.Node, isRoot: Boolean = false): String = when (node) {
        is StateMath.Node.Number -> plain(node.value)
        is StateMath.Node.Reference -> if (node.reading.isEmpty()) node.key else node.key + "." + node.reading
        is StateMath.Node.Call -> (listOf(node.name) + node.arguments.map { formula(it) }).joinToString(" ").let { if (isRoot) it else "($it)" }
    }

    private fun isLog(value: JsonElement?) = string(value)?.let { it.startsWith("\$state.") && it.drop(7) in logs } == true

    private fun operation(name: String, args: List<JsonElement>, item: Item?, path: String, depth: Int): Value {
        fun argument(index: Int) = "$path.args[$index]"
        when (name) {
            "doneToday", "streak" -> {
                if (args.size != 2 || !isLog(args[0])) refuse(path, "$name needs a day log and a key")
                return Value.Number(StateMath.Node.Reference(flag(string(args[0])!!.drop(7), logKey(args[1], item, argument(1))), if (name == "streak") "streak" else ""))
            }
            "leftToday" -> {
                val items = args.getOrNull(1)?.let(::string)?.takeIf { it.startsWith("\$settings.") }?.let { lists[it.drop(10)] }
                if (args.size != 2 || !isLog(args[0]) || items == null) refuse(path, "leftToday needs a day log and a list setting")
                return Value.Number(StateMath.Node.Call("left", items.map { StateMath.Node.Reference(flag(string(args[0])!!.drop(7), it.key), "") }))
            }
            "concat" -> {
                var choices = listOf(Choice(emptyList(), ""))
                args.forEachIndexed { index, arg -> choices = joined(choices, choices(arg, item, argument(index), depth + 1), argument(index)) { a, b -> a + b } }
                return Value.Text(choices)
            }
            "if" -> {
                if (args.size != 3) refuse(path, "if needs a condition and two values")
                val test = numeric(args[0], item, argument(0), depth + 1)
                val yes = evaluate(args[1], item, argument(1), depth + 1)
                val no = evaluate(args[2], item, argument(2), depth + 1)
                if (yes is Value.Number && no is Value.Number) return Value.Number(StateMath.Node.Call("if", listOf(test, yes.node, no.node)))
                val condition = condition(test)
                val choices = asChoices(yes).map { Choice(listOf(condition) + it.conditions, it.text) } + asChoices(no).map { Choice(listOf(opposite(condition)) + it.conditions, it.text) }
                if (choices.size > MAX_CHOICES) refuse(path, "too many cases")
                return Value.Text(choices)
            }
            in arithmetic -> {
                val values = args.mapIndexed { index, arg -> numeric(arg, item, argument(index), depth + 1) }
                if (values.size !in StateMath.operations.getValue(name)) refuse("$path.args", "$name can't take ${values.size} values")
                return Value.Number(simplified(name, values))
            }
            else -> refuse("$path.op", "unknown operation \"$name\"")
        }
    }

    /** `$item.key`, or a plain key of its own. */
    private fun logKey(value: JsonElement?, item: Item?, path: String): String {
        val text = string(value) ?: refuse(path, "needs a key")
        if (text == "\$item.key" && item != null) return item.key
        if (text.startsWith("$") || text.isEmpty()) refuse(path, "use \"\$item.key\" inside a List, or a plain key")
        return ReferenceFormat.key(text)
    }

    /** The two calculations every tracker has, as the readings the editor and the ring know. */
    private fun simplified(name: String, values: List<StateMath.Node>): StateMath.Node {
        val limit = (values.getOrNull(0) as? StateMath.Node.Number)?.value
        val inner = values.getOrNull(1) as? StateMath.Node.Call
        if (values.size == 2 && limit != null && inner != null && inner.arguments.size == 2) {
            val (a, b) = inner.arguments.map { it as? StateMath.Node.Reference }
            if (a != null && b != null && a.key == b.key) {
                if (name == "max" && limit == 0.0 && inner.name == "sub" && a.reading == "goal" && b.reading == "") return StateMath.Node.Reference(a.key, "remaining")
                if (name == "min" && limit == 1.0 && inner.name == "div" && a.reading == "" && b.reading == "goal" &&
                    counters.values.any { it.variable.key == a.key && (it.variable.min ?: 0.0) == 0.0 }) return StateMath.Node.Reference(a.key, "progress")
            }
        }
        return StateMath.Node.Call(name, values)
    }

    private fun numeric(value: JsonElement, item: Item?, path: String, depth: Int = 0): StateMath.Node =
        (evaluate(value, item, path, depth) as? Value.Number)?.node ?: refuse(path, "needs a number, not a text")

    /** A value as text, by condition. */
    private fun choices(value: JsonElement, item: Item?, path: String, depth: Int = 0): List<Choice> = asChoices(evaluate(value, item, path, depth))

    private fun asChoices(value: Value): List<Choice> = when (value) {
        is Value.Text -> value.choices
        is Value.Number -> listOf(Choice(emptyList(), (value.node as? StateMath.Node.Number)?.let { plain(it.value) } ?: binding(value.node)))
    }

    private fun binding(node: StateMath.Node): String =
        if (node is StateMath.Node.Reference) "{{state." + node.key + (if (node.reading.isEmpty()) "" else ".${node.reading}") + "}}" else "{{state." + variable(node) + "}}"

    /** A `when` that holds while the node isn't zero. */
    private fun condition(node: StateMath.Node): String =
        if (node is StateMath.Node.Call && node.name == "not") opposite(condition(node.arguments[0])) else binding(node)

    private fun opposite(condition: String) = if (condition.startsWith("!")) condition.drop(1) else "!$condition"

    /** Every pair of cases that can hold together. */
    private fun joined(first: List<Choice>, second: List<Choice>, path: String, join: (String, String) -> String): List<Choice> {
        val result = first.flatMap { left ->
            second.filter { right -> left.conditions.none { opposite(it) in right.conditions } }
                .map { right -> Choice(left.conditions + right.conditions.filter { it !in left.conditions }, join(left.text, right.text)) }
        }
        if (result.size > MAX_CHOICES) refuse(path, "too many cases")
        return result
    }

    // MARK: Layouts

    private fun readLayouts(palette: Palette): Map<String, List<JsonElement>> {
        val source = ReferenceFormat.fields(root["layouts"], "$.layouts")
        if (source.isEmpty()) refuse("$.layouts", "needs at least one size")
        val layouts = sortedMapOf<String, List<JsonElement>>()
        for ((name, node) in source.toSortedMap()) {
            val path = "$.layouts.$name"
            val family = families[name] ?: refuse(path, "unknown size; use ${families.keys.sorted().joinToString(", ")}")
            val size = com.khaled.widgetstudio.spec.Family.valueOf(family.uppercase())
            val canvas = Canvas(palette, size.isLockScreen)
            place(parse(node, null, path, 0), Box(0.0, 0.0, size.width, size.height), emptyList(), canvas, "center")
            if (canvas.layers.size > MAX_LAYERS) refuse(path, "needs ${canvas.layers.size} layers; at most $MAX_LAYERS")
            layouts[family] = canvas.layers + canvas.buttons
        }
        return layouts
    }

    private fun parse(value: JsonElement, item: Item?, path: String, depth: Int): Node {
        if (depth > MAX_NODE_DEPTH) refuse(path, "nested too deeply")
        val type = string((value as? JsonObject)?.get("type")).orEmpty()
        val own = properties[type] ?: refuse("$path.type", "use ${properties.keys.sorted().joinToString(", ")}")
        val fields = ReferenceFormat.fields(value, path, own + common)
        for (size in listOf("width", "height")) if (fields[size] != null && string(fields[size]) != "fill") check(fields[size], "$path.$size", 0.0..600.0)
        for (size in listOf("padding", "spacing", "size", "line")) if (fields[size] != null) check(fields[size], "$path.$size", 0.0..200.0)
        val node = Node(type, fields, path, item)
        fields["when"]?.let { condition ->
            val test = numeric(condition, item, "$path.when")
            // A condition that is always true shows the node; one that never is would hide it for good.
            if (test is StateMath.Node.Number) { if (test.value == 0.0) refuse("$path.when", "is never true") } else node.conditions = listOf(condition(test))
        }
        when (type) {
            "List" -> node.children += rows(node, depth)
            "VStack", "HStack", "ZStack", "Button" -> {
                val children = (fields["children"] as? JsonArray)?.takeIf { it.size in 1..12 } ?: refuse("$path.children", "needs 1 to 12 nodes")
                children.forEachIndexed { index, child ->
                    val parsed = parse(child, item, "$path.children[$index]", depth + 1)
                    val last = node.children.lastOrNull()
                    if (last != null && last.other == null && last.conditions.size == 1 && parsed.conditions.size == 1 && parsed.conditions[0] == opposite(last.conditions[0])) last.other = parsed
                    else node.children += parsed
                }
            }
        }
        return node
    }

    private fun check(value: JsonElement?, path: String, range: ClosedFloatingPointRange<Double>) {
        if (number(value)?.let { it in range } != true) refuse(path, "must be a number from ${plain(range.start)} to ${plain(range.endInclusive)}")
    }

    private fun rows(node: Node, depth: Int): List<Node> {
        val items = string(node.fields["items"])?.takeIf { it.startsWith("\$settings.") }?.let { lists[it.drop(10)] }
            ?: refuse("${node.path}.items", "must be a list setting like \"\$settings.habits\"")
        val child = node.fields["child"] ?: refuse("${node.path}.child", "is missing")
        var limit = items.size
        node.fields["limit"]?.let { value ->
            val number = number(value)?.takeIf { it >= 1 && it == floor(it) } ?: refuse("${node.path}.limit", "must be a whole number from 1")
            limit = minOf(limit, number.toInt())
        }
        if (limit < items.size) notes += "${node.path}: shows $limit of ${items.size} rows, as its limit says"
        return items.take(limit).map { parse(child, it, "${node.path}.child", depth + 1) }
    }

    // MARK: Measuring

    /** The room a node takes when nobody stretches it. */
    private fun natural(node: Node): Pair<Double, Double> {
        val own = naturalContent(node)
        val other = node.other?.let(::natural) ?: (0.0 to 0.0)
        return maxOf(node.number("width") ?: own.first, other.first) to maxOf(node.number("height") ?: own.second, other.second)
    }

    private fun naturalContent(node: Node): Pair<Double, Double> {
        val spacing = node.number("spacing") ?: 4.0
        val padding = 2 * (node.number("padding") ?: 0.0)
        val sizes by lazy { node.children.map(::natural) }
        val gaps = spacing * maxOf(node.children.size - 1, 0)
        fun widest() = sizes.maxOfOrNull { it.first } ?: 0.0
        fun highest() = sizes.maxOfOrNull { it.second } ?: 0.0
        return when (node.type) {
            "Text" -> (node.number("size") ?: 14.0).let { textWidth(node, it) to kotlin.math.ceil(it * 1.3) }
            "Icon" -> ((node.number("size") ?: 18.0) + 4).let { it to it }
            "Progress" -> 40.0 to 8.0
            "Gauge", "Circle" -> 24.0 to 24.0
            "Spacer" -> 0.0 to 0.0
            "ZStack", "Button" -> (if (node.type == "Button") 44.0 else 0.0).let { least -> maxOf(widest() + padding, least) to maxOf(highest() + padding, least) }
            "HStack" -> sizes.sumOf { it.first } + gaps + padding to highest() + padding
            else -> widest() + padding to sizes.sumOf { it.second } + gaps + padding
        }
    }

    /** About the width of the longest thing this text says. */
    private fun textWidth(node: Node, size: Double): Double {
        val texts = choices(node.fields["value"] ?: JsonPrimitive(""), node.item, node.path + ".value")
        val longest = texts.maxOfOrNull { choice ->
            Bindings.tokenize(choice.text).sumOf { token ->
                when (token) {
                    is Bindings.Token.Literal -> token.text.length
                    is Bindings.Token.Binding -> if (token.name.startsWith("field.")) fieldLength(token.name.drop(6)) else 3
                }
            }
        } ?: 0
        return kotlin.math.ceil(longest * size * 0.56 + 4)
    }

    private fun fieldLength(key: String): Int = fields.map { it as JsonObject }.firstOrNull { string(it["key"]) == key }?.let { string(it["default"])?.length } ?: 8

    private fun stretches(node: Node, horizontal: Boolean) =
        node.type == "Spacer" || node.fills(if (horizontal) "width" else "height") || (horizontal && node.type == "Progress" && node.number("width") == null)

    // MARK: Placing

    private fun place(node: Node, box: Box, outer: List<String>, canvas: Canvas, align: String) {
        node.other?.let { place(it, box, outer, canvas, align) }
        val conditions = outer + node.conditions.filter { it !in outer }
        // Something with a size of its own sits in the middle of a larger place.
        val w = node.number("width") ?: box.w
        val h = node.number("height") ?: box.h
        if (w > box.w + 0.5 || h > box.h + 0.5) refuse(node.path, "is ${plain(w)} × ${plain(h)} but only ${plain(floor(box.w))} × ${plain(floor(box.h))} are free")
        val own = Box(box.x + (box.w - w) / 2, box.y + (box.h - h) / 2, w, h)
        background(node, own, conditions, canvas)
        when (node.type) {
            "VStack", "HStack", "List" -> placeStack(node, own, conditions, canvas)
            "ZStack" -> {
                val padding = node.number("padding") ?: 0.0
                for (child in node.children) place(child, Box(own.x + padding, own.y + padding, own.w - 2 * padding, own.h - 2 * padding), conditions, canvas, "center")
            }
            "Button" -> placeButton(node, own, conditions, canvas, align)
            "Spacer" -> Unit
            else -> draw(node, own, conditions, canvas, align)
        }
    }

    private fun background(node: Node, box: Box, conditions: List<String>, canvas: Canvas) {
        val value = node.fields["background"] ?: return
        for (choice in choices(value, node.item, "${node.path}.background")) {
            if (!ReferenceFormat.isColor(choice.text)) refuse("${node.path}.background", "must be a color")
            // The root's ground is the widget's own background.
            if (canvas.isLock || (choice.conditions.isEmpty() && conditions.isEmpty() && canvas.layers.isEmpty() && choice.text == canvas.palette.colors["bg"])) continue
            canvas.layers += layer("shape", box, conditions + choice.conditions, mapOf(
                "kind" to JsonPrimitive("roundedRect"), "cornerRadius" to JsonPrimitive(12), "fill" to JsonPrimitive(canvas.color(choice.text, theme))))
        }
    }

    private fun placeStack(node: Node, box: Box, conditions: List<String>, canvas: Canvas) {
        val isRow = node.type == "HStack"
        val padding = node.number("padding") ?: 0.0
        val spacing = node.number("spacing") ?: 4.0
        val inner = Box(box.x + padding, box.y + padding, box.w - 2 * padding, box.h - 2 * padding)
        val room = (if (isRow) inner.w else inner.h) - spacing * (node.children.size - 1)
        val lengths = node.children.map { child -> if (stretches(child, isRow)) 0.0 else natural(child).let { if (isRow) it.first else it.second } }.toDoubleArray()
        val stretching = node.children.indices.filter { stretches(node.children[it], isRow) }
        val soft = node.children.indices.filter { isSoft(node.children[it], isRow) }
        val share = soft.sumOf { lengths[it] }
        var free = room - lengths.sum()
        if (free < 0) {
            // Texts give way first; the renderer then draws them smaller, down to half their size.
            if (share <= 0 || share + free < share * 0.6) refuse(node.path, "its parts need ${plain(kotlin.math.ceil(room - free))} points and only ${plain(floor(room))} are free")
            for (index in soft) lengths[index] += free * lengths[index] / share
            free = 0.0
        } else if (stretching.isNotEmpty()) {
            for (index in stretching) lengths[index] = free / stretching.size
            free = 0.0
        } else if (isRow && soft.isNotEmpty()) {
            for (index in soft) lengths[index] += if (share > 0) free * lengths[index] / share else free / soft.size
            free = 0.0
        }
        // Nothing takes the rest: the group sits in the middle.
        var position = (if (isRow) inner.x else inner.y) + free / 2
        var isAfterSpacer = false
        node.children.forEachIndexed { index, child ->
            val place = if (isRow) Box(position, inner.y, lengths[index], inner.h) else Box(inner.x, position, inner.w, lengths[index])
            val align = string(node.fields["align"]) ?: if (isRow) (if (isAfterSpacer) "trailing" else if (node.children.size > 1) "leading" else "center") else "center"
            place(child, place, conditions, canvas, align)
            isAfterSpacer = isAfterSpacer || child.type == "Spacer"
            position += lengths[index] + spacing
        }
    }

    /** What may be smaller or larger than its natural length. */
    private fun isSoft(node: Node, isRow: Boolean): Boolean {
        if (node.number(if (isRow) "width" else "height") != null) return false
        return node.type == "Text" || (node.type in setOf("VStack", "HStack", "ZStack", "List") && node.children.any { isSoft(it, isRow) })
    }

    private fun placeButton(node: Node, box: Box, conditions: List<String>, canvas: Canvas, align: String) {
        if (box.w < 44 || box.h < 44) refuse(node.path, "a button needs 44 × 44 points and has ${plain(floor(box.w))} × ${plain(floor(box.h))}")
        for (child in node.children) place(child, box, conditions, canvas, align)
        val tap = ReferenceFormat.fields(node.fields["tap"], "${node.path}.tap", setOf("action", "args"))
        val fields = mutableMapOf<String, JsonElement>("action" to JsonPrimitive("state.run"), "arg" to JsonPrimitive(command(tap, node)))
        node.fields["label"]?.let { label ->
            val texts = choices(label, node.item, "${node.path}.label")
            if (texts.size != 1) refuse("${node.path}.label", "must be one text")
            fields["label"] = JsonPrimitive(texts[0].text)
        }
        canvas.buttons += layer("button", box, conditions, fields)
    }

    private fun command(tap: JsonObject, node: Node): String {
        val path = "${node.path}.tap"
        val name = string(tap["action"]).orEmpty()
        val action = actions[name] ?: refuse("$path.action", "\"$name\" is not in \"actions\"")
        usedActions += name
        val args = ReferenceFormat.fields(tap["args"] ?: JsonObject(emptyMap()), "$path.args", setOf("key", "value"))
        val target = string(action["target"]).orEmpty()
        val key = counters[target]?.variable?.key ?: return "toggle " + flag(target, logKey(args["key"], node.item, "$path.args.key"))
        return when (string(action["do"])) {
            "reset" -> "reset $key"
            "set" -> "$key = " + operand(numeric(args["value"] ?: refuse("$path.args.value", "set needs a value"), node.item, "$path.args.value"))
            else -> {
                val amount = numeric(action["by"] ?: JsonPrimitive(1), null, "$.actions.$name.by")
                if (amount is StateMath.Node.Number) key + (if (amount.value < 0) " -= " else " += ") + plain(abs(amount.value)) else "$key += " + operand(amount)
            }
        }
    }

    private fun operand(node: StateMath.Node): String = if (node is StateMath.Node.Call) variable(node) else formula(node)

    // MARK: Drawing

    private fun layer(type: String, box: Box, conditions: List<String>, fields: Map<String, JsonElement>) = JsonObject(
        fields + mapOf("type" to JsonPrimitive(type), "frame" to box.json(), "mirror" to JsonPrimitive(true)) +
            if (conditions.isEmpty()) emptyMap() else mapOf("when" to JsonPrimitive(conditions.joinToString(" && "))),
    )

    private fun draw(node: Node, box: Box, conditions: List<String>, canvas: Canvas, align: String) {
        val colors = choices(node.fields["color"] ?: JsonPrimitive(canvas.palette.colors["fg"] ?: "#FFFFFF"), node.item, "${node.path}.color")
        if (colors.any { !ReferenceFormat.isColor(it.text) }) refuse("${node.path}.color", "must be a color")
        val track = JsonPrimitive(choices(node.fields["track"] ?: JsonPrimitive("#FFFFFF33"), node.item, "${node.path}.track")[0].text)
        val content = if (node.type == "Icon") "name" else "value"
        val values = if (node.type == "Circle") listOf(Choice(emptyList(), ""))
            else choices(node.fields[content] ?: refuse("${node.path}.$content", "is missing"), node.item, "${node.path}.$content")
        for (choice in joined(values, colors, node.path) { a, b -> a + "\u0000" + b }) {
            val (text, color) = choice.text.split("\u0000")
            val hex = JsonPrimitive(canvas.color(color, theme))
            val conditionsNow = conditions + choice.conditions.filter { it !in conditions }
            if (conditionsNow.any { opposite(it) in conditionsNow }) continue
            val fields: Map<String, JsonElement> = when (node.type) {
                "Text" -> mapOf(
                    "value" to JsonPrimitive(text), "color" to hex, "align" to JsonPrimitive(align), "maxLines" to (node.fields["lines"] ?: JsonPrimitive(1)),
                    "font" to JsonObject(mapOf("family" to JsonPrimitive("system"), "size" to ReferenceFormat.json(maxOf(node.number("size") ?: 14.0, 11.0)),
                        "weight" to (node.fields["weight"] ?: JsonPrimitive("regular")))))
                "Icon" -> {
                    val symbol = icons[text] ?: text
                    if (text !in icons && !IconWhitelist.isAllowed(symbol) && !("." in symbol && IconWhitelist.isSymbolName(symbol))) refuse("${node.path}.name", "unknown icon \"$text\"")
                    mapOf("symbol" to JsonPrimitive(symbol), "size" to ReferenceFormat.json(node.number("size") ?: 18.0), "color" to hex)
                }
                "Progress" -> mapOf("progress" to level(text, node), "color" to hex, "trackColor" to track)
                "Gauge" -> mapOf("progress" to level(text, node), "color" to hex, "trackColor" to track, "lineWidth" to (node.fields["line"] ?: JsonPrimitive(6)))
                else -> mapOf("kind" to JsonPrimitive("circle"), "fill" to hex)
            }
            // A bar is as thick as it says, in the middle of its place; a ring and a circle are square.
            val place = when {
                node.type == "Progress" && node.number("height") == null -> minOf(box.h, 8.0).let { Box(box.x, box.y + (box.h - it) / 2, box.w, it) }
                node.type == "Gauge" || node.type == "Circle" -> minOf(box.w, box.h).let { Box(box.x + (box.w - it) / 2, box.y + (box.h - it) / 2, it, it) }
                else -> box
            }
            val type = when (node.type) { "Text" -> "text"; "Icon" -> "icon"; "Progress" -> "progressBar"; "Gauge" -> "ring"; else -> "shape" }
            canvas.layers += layer(type, place, conditionsNow, fields)
        }
    }

    private fun level(text: String, node: Node): JsonElement {
        if (Bindings.soleBinding(text) == null) refuse("${node.path}.value", "must be a calculated share from 0 to 1, not a fixed one")
        return JsonPrimitive(text)
    }

    private companion object {
        const val MAX_DEPTH = 12
        const val MAX_CHOICES = 8
        const val MAX_NODE_DEPTH = 10
        const val MAX_LAYERS = 30
        val arithmetic = setOf("add", "sub", "mul", "div", "min", "max", "round", "eq", "gt", "gte", "lt", "and", "or", "not")
        val families = mapOf(
            "small" to "small", "medium" to "medium", "large" to "large", "xlarge" to "xlarge",
            "lockInline" to "inline", "lockCircular" to "circular", "lockRectangular" to "rectangular",
        )
        val common = setOf("type", "when", "width", "height")
        val properties: Map<String, Set<String>> = mapOf(
            "VStack" to setOf("padding", "spacing", "background", "children", "align"), "HStack" to setOf("padding", "spacing", "background", "children", "align"),
            "ZStack" to setOf("padding", "background", "children"), "Text" to setOf("value", "size", "weight", "color", "align", "lines"), "Icon" to setOf("name", "size", "color"),
            "Button" to setOf("label", "tap", "children"), "Progress" to setOf("value", "color", "track"), "Gauge" to setOf("value", "color", "track", "line"),
            "Circle" to setOf("color"), "List" to setOf("items", "limit", "child", "spacing"), "Spacer" to emptySet(),
        )
        /** Icon names of the format that aren't SF Symbols. */
        val icons = mapOf(
            "check-circle" to "checkmark.circle.fill", "check" to "checkmark", "x" to "xmark", "water" to "drop.fill", "droplet" to "drop.fill",
            "coffee" to "cup.and.saucer.fill", "fire" to "flame.fill", "flame" to "flame.fill", "book" to "book.fill", "walk" to "figure.walk", "sleep" to "bed.double.fill",
            "reset" to "arrow.counterclockwise", "undo" to "arrow.uturn.backward", "star" to "star.fill", "heart" to "heart.fill",
        )
    }
}
