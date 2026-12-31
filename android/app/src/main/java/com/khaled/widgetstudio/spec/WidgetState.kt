package com.khaled.widgetstudio.spec

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/**
 * ADR-058, ADR-059: a widget's own memory (WidgetState.swift). A spec declares variables (`state`), shows them
 * with `{{state.<key>}}` and changes them with the action `state.run`, whose `arg` holds commands such
 * as `water += 1`. Data only: no code runs. Both platforms run `Fixtures/WidgetState/vectors.json`.
 */
data class StateVariable(
    val key: String,
    val initial: Double = 0.0,
    val min: Double? = null,
    val max: Double? = null,
    /** One of [resets]; `daily` also keeps each day's value, `custom` starts again every [every] days. */
    val reset: String = "never",
    val goal: Double? = null,
    val formula: String? = null,
    /** One of [kinds]; null = `number`. */
    val type: String? = null,
    /** A `choice`'s names, 2 to 12; its value is the position from 0. */
    val options: List<LText>? = null,
    val every: Int? = null,
    /** For `weekly` resets and week readings: `monday` (default), `saturday` or `sunday`. */
    val weekStart: String? = null,
) {
    val kind: String get() = type ?: "number"

    /** The limits that apply: the variable's own, inside those of its type. */
    val low: Double get() = if (kind == "number") min ?: -StateProgram.LIMIT else maxOf(min ?: 0.0, 0.0)
    val high: Double
        get() = when (kind) {
            "flag" -> 1.0
            "choice" -> maxOf((options?.size ?: 1) - 1, 0).toDouble()
            "timer" -> minOf(max ?: StateProgram.LIMIT, StateProgram.LIMIT)
            "date" -> DATE_LIMIT
            else -> max ?: StateProgram.LIMIT
        }

    /** What "done" is measured against. */
    val target: Double? get() = goal ?: if (kind == "flag") 1.0 else max

    val firstWeekday: Int get() = when (weekStart) { "sunday" -> 0; "saturday" -> 6; else -> 1 }

    fun clamped(value: Double): Double {
        val bounded = minOf(maxOf(value, low), high)
        return if (kind == "flag" || kind == "choice") Math.round(bounded).toDouble() else bounded
    }

    /** The share of the way from [min] (0) to the goal (or [max]); null without one. */
    fun progress(value: Double): Double? {
        val start = if (kind == "number") min ?: 0.0 else low
        val end = target?.takeIf { it > start } ?: return null
        return ((value - start) / (end - start)).coerceIn(0.0, 1.0)
    }

    fun toJson(): JsonObject = buildJsonObject {
        put("key", key)
        put("initial", initial)
        min?.let { put("min", it) }
        max?.let { put("max", it) }
        goal?.let { put("goal", it) }
        formula?.let { put("formula", it) }
        put("reset", reset)
        type?.let { put("type", it) }
        options?.let { list -> put("options", JsonArray(list.map(SpecWriter::ltext))) }
        every?.let { put("every", it) }
        weekStart?.let { put("weekStart", it) }
    }

    companion object {
        /** Moments are larger than any other value (seconds since 1970). */
        const val DATE_LIMIT = 100_000_000_000.0
        val resets = listOf("never", "daily", "weekly", "monthly", "custom")
        val kinds = listOf("number", "flag", "choice", "timer", "date")
        val weekStarts = listOf("monday", "saturday", "sunday")

        fun parse(value: JsonObject): StateVariable {
            fun number(key: String): Double? {
                val item = value[key]?.takeUnless { it == JsonNull } ?: return null
                require(item is JsonPrimitive && !item.isString) { "state.$key must be numeric" }
                return requireNotNull(item.doubleOrNull?.takeIf { it.isFinite() }) { "state.$key must be finite" }
            }
            fun text(key: String): String? {
                val item = value[key]?.takeUnless { it == JsonNull } ?: return null
                require(item is JsonPrimitive && item.isString) { "state.$key must be text" }
                return item.content
            }
            fun choice(key: String, allowed: List<String>): String? =
                text(key)?.also { require(it in allowed) { "state.$key: \"$it\" is not one of ${allowed.joinToString(", ")}" } }
            return StateVariable(
                key = requireNotNull(text("key")) { "state: missing key" },
                formula = text("formula"),
                initial = number("initial") ?: 0.0, min = number("min"), max = number("max"), goal = number("goal"),
                reset = choice("reset", resets) ?: "never",
                type = choice("type", kinds),
                options = (value["options"] as? JsonArray)?.map { requireNotNull(SpecParser.ltext(it)) { "state.options: each is a text or {en, ar}" } },
                every = number("every")?.toInt(),
                weekStart = choice("weekStart", weekStarts),
            )
        }
    }
}

/** The commands of one tap, joined by `;` (at most 8). Each may end in `if <value> <comparison> <value>`. */
class StateProgram private constructor(val commands: List<Command>) {
    sealed class Operand {
        data class Number(val value: Double) : Operand()
        /** A variable, or one reading of it (`water.goal`). */
        data class Variable(val key: String, val reading: String) : Operand()
        /** `!key`: 1 when the variable is 0, else 0. */
        data class Not(val key: String) : Operand()
        /** The moment of the tap. */
        data object Now : Operand()
    }

    sealed class Effect {
        /** [symbol]: `=`, `+=` or `-=`. */
        data class Assign(val symbol: String, val operand: Operand) : Effect()
        /** One of [verbs]. */
        data class Verb(val name: String) : Effect()
    }

    data class Guard(val left: Operand, val symbol: String, val right: Operand)

    /** [key] is empty for `undo` and for a `reset` of everything. */
    data class Command(val key: String, val effect: Effect, val condition: Guard?)

    /** The variables the commands change (a `reset` of everything names none). */
    val targets: Set<String> get() = commands.map { it.key }.filter { it.isNotEmpty() }.toSet()

    /** Every (variable, reading) the commands read. */
    val reads: List<Operand.Variable>
        get() = commands.flatMap { command ->
            (listOfNotNull((command.effect as? Effect.Assign)?.operand) + listOfNotNull(command.condition?.left, command.condition?.right)).mapNotNull {
                when (it) {
                    is Operand.Variable -> it
                    is Operand.Not -> Operand.Variable(it.key, "")
                    else -> null
                }
            }
        }

    /** Every variable the commands name. */
    val keys: Set<String> get() = targets + reads.map { it.key }

    val isUndo: Boolean get() = commands.any { it.effect == Effect.Verb("undo") }

    /** What is wrong with these commands for these variables. */
    fun problems(variables: List<StateVariable>): List<String> {
        val problems = mutableListOf<String>()
        val known = variables.associateBy { it.key }
        for (key in (keys - known.keys).sorted()) problems += "variable \"$key\" is missing from \"state\""
        for (command in commands) {
            val variable = known[command.key] ?: continue
            if (variable.formula != null) problems += "\"${command.key}\" is calculated, so a tap can't change it"
            problem(command, variable)?.let { problems += it }
        }
        for (read in reads) known[read.key]?.let { StateReading.problem(read.reading, it) }?.let { problems += it }
        return problems
    }

    private fun problem(command: Command, variable: StateVariable): String? = when (val effect = command.effect) {
        is Effect.Assign -> when {
            effect.operand == Operand.Now -> if (variable.kind == "date") null else "\"${command.key} = now\" needs \"type\": \"date\""
            variable.kind == "timer" -> "\"${command.key}\" is a timer: use start, stop, toggle or reset"
            else -> null
        }
        is Effect.Verb -> when (effect.name) {
            "next", "previous" -> if (variable.kind == "choice") null else "next and previous need \"type\": \"choice\""
            "start", "stop" -> if (variable.kind == "timer") null else "start and stop need \"type\": \"timer\""
            "toggle" -> if (variable.kind == "timer" || variable.kind == "flag" || variable.high == 1.0) null else "toggle needs a timer or a 0/1 value"
            else -> null
        }
    }

    companion object {
        const val MAX_COMMANDS = 8
        const val LIMIT = 1_000_000_000.0
        /** Back to the first value; the next or previous option; a timer; a timer or a yes/no value; the last tap of today. */
        val verbs = listOf("reset", "next", "previous", "start", "stop", "toggle", "undo")
        val comparisons = listOf(">=", "<=", "!=", "==", ">", "<")
        private val key = Regex("[A-Za-z][A-Za-z0-9_]*")

        fun isKey(text: String) = key.matches(text)

        fun parse(text: String): StateProgram? {
            val parts = text.split(";").map { it.trim() }
            if (parts.size > MAX_COMMANDS) return null
            val program = StateProgram(parts.map { command(it) ?: return null })
            // Taking back a tap is a tap of its own.
            return program.takeUnless { it.isUndo && it.commands.size > 1 }
        }

        private fun command(text: String): Command? {
            var body = text
            var condition: Guard? = null
            val split = text.indexOf(" if ")
            if (split >= 0) {
                condition = comparison(text.substring(split + 4)) ?: return null
                body = text.substring(0, split).trim()
            }
            val equals = body.indexOf('=')
            if (equals < 0) return verb(body, condition)
            var left = body.substring(0, equals)
            var symbol = "="
            if (left.endsWith('+') || left.endsWith('-')) {
                symbol = "${left.last()}="
                left = left.dropLast(1)
            }
            val target = left.trim().takeIf(::isKey) ?: return null
            return Command(target, Effect.Assign(symbol, operand(body.substring(equals + 1).trim()) ?: return null), condition)
        }

        private fun verb(text: String, condition: Guard?): Command? {
            val words = text.split(" ").filter { it.isNotEmpty() }
            val name = words.firstOrNull()?.takeIf { it in verbs } ?: return null
            return when (words.size) {
                1 -> if (name == "undo" || name == "reset") Command("", Effect.Verb(name), condition) else null
                2 -> if (name != "undo" && isKey(words[1])) Command(words[1], Effect.Verb(name), condition) else null
                else -> null
            }
        }

        private fun comparison(text: String): Guard? {
            val symbol = comparisons.firstOrNull { it in text } ?: return null
            val at = text.indexOf(symbol)
            return Guard(operand(text.substring(0, at).trim()) ?: return null, symbol, operand(text.substring(at + symbol.length).trim()) ?: return null)
        }

        private fun operand(text: String): Operand? {
            StateMath.number(text)?.let { return Operand.Number(it) }
            if (text == "now") return Operand.Now
            if (text.startsWith("!")) return text.drop(1).trim().takeIf { isKey(it) && it != "now" }?.let { Operand.Not(it) }
            val parts = text.split(".")
            if (parts.size !in 1..2 || !isKey(parts[0]) || parts[0] == "now") return null
            if (parts.size == 2 && (parts[1].isEmpty() || StateReading.kind(parts[1]) != StateReading.Kind.NUMBER)) return null
            return Operand.Variable(parts[0], parts.getOrNull(1).orEmpty())
        }
    }
}

/** What a `state.run` button hands to the tap: everything it needs, so the design needn't be found again. */
data class StateTap(val scope: String, val variables: List<StateVariable>, val run: String) {
    val payload: String
        get() = buildJsonObject {
            put("run", run)
            put("scope", scope)
            put("variables", JsonArray(variables.map { it.toJson() }))
        }.toString()

    companion object {
        fun parse(payload: String): StateTap? = runCatching {
            val o = Json.parseToJsonElement(payload).jsonObject
            StateTap(o.getValue("scope").jsonPrimitive.content, o.getValue("variables").jsonArray.map { StateVariable.parse(it.jsonObject) }, o.getValue("run").jsonPrimitive.content)
        }.getOrNull()
    }
}
