package com.khaled.widgetstudio.spec

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.time.Instant
import java.time.ZoneId

/**
 * ADR-058: a widget's own memory (WidgetState.swift). A spec declares variables (`state`), shows them
 * with `{{state.<key>}}` and changes them with the action `state.run`, whose `arg` holds commands such
 * as `water += 1`. Data only: no code runs. Both platforms run `Fixtures/WidgetState/vectors.json`.
 */
data class StateVariable(
    val key: String,
    val initial: Double = 0.0,
    val min: Double? = null,
    val max: Double? = null,
    /** `never`, or `daily`: back to [initial] when the day changes. */
    val reset: String = "never",
) {
    fun clamped(value: Double): Double = minOf(maxOf(value, min ?: -StateProgram.LIMIT), max ?: StateProgram.LIMIT)

    /** The share of the way from [min] (0) to [max]; null without a [max]. */
    fun progress(value: Double): Double? {
        val low = min ?: 0.0
        val high = max?.takeIf { it > low } ?: return null
        return ((value - low) / (high - low)).coerceIn(0.0, 1.0)
    }

    fun toJson(): JsonObject = buildJsonObject {
        put("key", key)
        put("initial", initial)
        min?.let { put("min", it) }
        max?.let { put("max", it) }
        put("reset", reset)
    }

    companion object {
        val resets = listOf("never", "daily")

        fun parse(value: JsonObject): StateVariable {
            fun number(key: String) = (value[key] as? JsonPrimitive)?.doubleOrNull
            return StateVariable(
                key = (value["key"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: throw IllegalArgumentException("state: missing key"),
                initial = number("initial") ?: 0.0, min = number("min"), max = number("max"),
                reset = (value["reset"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: "never",
            )
        }
    }
}

/** The commands of one tap. */
class StateProgram private constructor(private val commands: List<Command>) {
    private sealed class Operand {
        data class Number(val value: Double) : Operand()
        data class Variable(val key: String, val negated: Boolean) : Operand()
    }

    private data class Command(val key: String, val symbol: String, val operand: Operand)

    /** Every variable the commands name. */
    val keys: Set<String> get() = commands.flatMap { listOfNotNull(it.key, (it.operand as? Operand.Variable)?.key) }.toSet()

    /** The values after the commands, in order. A command on an unknown variable does nothing. */
    fun run(start: Map<String, Double>, variables: List<StateVariable>): Map<String, Double> {
        val values = start.toMutableMap()
        for (command in commands) {
            val variable = variables.firstOrNull { it.key == command.key } ?: continue
            val current = values[command.key] ?: continue
            val operand = when (val o = command.operand) {
                is Operand.Number -> o.value
                is Operand.Variable -> (values[o.key] ?: continue).let { if (!o.negated) it else if (it == 0.0) 1.0 else 0.0 }
            }
            values[command.key] = variable.clamped(
                when (command.symbol) {
                    "+=" -> current + operand
                    "-=" -> current - operand
                    else -> operand
                },
            )
        }
        return values
    }

    companion object {
        const val MAX_COMMANDS = 8
        const val LIMIT = 1_000_000_000.0
        private val number = Regex("-?[0-9]+(\\.[0-9]+)?")
        private val key = Regex("[A-Za-z][A-Za-z0-9_]*")

        fun isKey(text: String) = key.matches(text)

        fun parse(text: String): StateProgram? {
            val parts = text.split(";").map { it.trim() }
            if (parts.size > MAX_COMMANDS) return null
            return StateProgram(parts.map { command(it) ?: return null })
        }

        private fun command(text: String): Command? {
            val equals = text.indexOf('=').takeIf { it > 0 } ?: return null
            var left = text.substring(0, equals)
            var symbol = "="
            if (left.last() == '+' || left.last() == '-') {
                symbol = "${left.last()}="
                left = left.dropLast(1)
            }
            val target = left.trim().takeIf(::isKey) ?: return null
            val right = text.substring(equals + 1).trim()
            if (number.matches(right)) return Command(target, symbol, Operand.Number(right.toDouble()))
            val negated = right.startsWith("!")
            val other = (if (negated) right.drop(1).trim() else right).takeIf(::isKey) ?: return null
            return Command(target, symbol, Operand.Variable(other, negated))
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

/** The saved values of every widget by scope: the saved design's id, or the template's. */
data class WidgetStates(val scopes: Map<String, Map<String, Stored>> = emptyMap()) {
    /** [day]: `yyyy-MM-dd` of the tap that wrote it. */
    data class Stored(val value: Double, val day: String)

    fun value(variable: StateVariable, scope: String, now: Instant, zone: ZoneId): Double {
        val stored = scopes[scope]?.get(variable.key)
        if (stored == null || (variable.reset == "daily" && stored.day != day(now, zone))) return variable.clamped(variable.initial)
        return variable.clamped(stored.value)
    }

    fun run(tap: StateTap, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): WidgetStates {
        val program = StateProgram.parse(tap.run) ?: return this
        val before = tap.variables.associate { it.key to value(it, tap.scope, now, zone) }
        val day = day(now, zone)
        return WidgetStates(scopes + (tap.scope to program.run(before, tap.variables).mapValues { Stored(it.value, day) }))
    }

    fun toJson(): String = JsonObject(
        scopes.mapValues { (_, values) ->
            JsonObject(values.mapValues { (_, stored) -> buildJsonObject { put("value", stored.value); put("day", stored.day) } })
        },
    ).toString()

    companion object {
        private fun day(now: Instant, zone: ZoneId) = now.atZone(zone).toLocalDate().toString()

        fun parse(text: String?): WidgetStates = runCatching {
            WidgetStates(
                Json.parseToJsonElement(text ?: return WidgetStates()).jsonObject.mapValues { (_, values) ->
                    values.jsonObject.mapValues { (_, stored) ->
                        Stored(stored.jsonObject.getValue("value").jsonPrimitive.content.toDouble(), stored.jsonObject.getValue("day").jsonPrimitive.content)
                    }
                },
            )
        }.getOrDefault(WidgetStates())
    }
}

/** Presses every `state.run` button of one layout before anyone does (StateCheck in WidgetState.swift). */
object StateCheck {
    const val MAX_VARIABLES = 24
    private const val MAX_STATES = 400

    /** Layer indices of buttons that can never change something the layout shows. */
    fun deadButtons(spec: WidgetSpec): List<Int> {
        val buttons = spec.layers.mapIndexedNotNull { index, layer ->
            (layer.content as? LayerContent.Button)?.takeIf { it.action == "state.run" }?.arg?.let(StateProgram::parse)?.let { index to it }
        }
        if (buttons.isEmpty()) return emptyList()
        val shown = shownKeys(spec)
        val start = spec.state.associate { it.key to it.clamped(it.initial) }
        val alive = mutableSetOf<Int>()
        val seen = mutableSetOf(start)
        val queue = ArrayDeque(listOf(start))
        while (queue.isNotEmpty() && alive.size < buttons.size) {
            val values = queue.removeFirst()
            for ((index, program) in buttons) {
                val after = program.run(values, spec.state)
                if (shown.any { after[it] != values[it] }) alive += index
                if (seen.size < MAX_STATES && seen.add(after)) queue.addLast(after)
            }
        }
        return buttons.map { it.first }.filter { it !in alive }
    }

    private fun shownKeys(spec: WidgetSpec): Set<String> =
        BindingNames.names(spec.copy(layers = spec.layers.filter { it.content !is LayerContent.Button }))
            .filter { it.startsWith("state.") }.map { it.split(".")[1] }.toSet()
}
