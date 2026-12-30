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
    val goal: Double? = null,
) {
    fun clamped(value: Double): Double = minOf(maxOf(value, min ?: -StateProgram.LIMIT), max ?: StateProgram.LIMIT)

    /** The share of the way from [min] (0) to [max]; null without a [max]. */
    fun progress(value: Double): Double? {
        val low = min ?: 0.0
        val high = (goal ?: max)?.takeIf { it > low } ?: return null
        return ((value - low) / (high - low)).coerceIn(0.0, 1.0)
    }

    fun toJson(): JsonObject = buildJsonObject {
        put("key", key)
        put("initial", initial)
        min?.let { put("min", it) }
        max?.let { put("max", it) }
        goal?.let { put("goal", it) }
        put("reset", reset)
    }

    companion object {
        val resets = listOf("never", "daily", "weekly", "monthly")

        fun parse(value: JsonObject): StateVariable {
            fun number(key: String): Double? {
                val item = value[key] ?: return null
                if (item == kotlinx.serialization.json.JsonNull) return null
                require(item is JsonPrimitive && !item.isString) { "state.$key must be numeric" }
                return requireNotNull(item.doubleOrNull?.takeIf { it.isFinite() }) { "state.$key must be finite" }
            }
            return StateVariable(
                key = (value["key"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: throw IllegalArgumentException("state: missing key"),
                initial = number("initial") ?: 0.0, min = number("min"), max = number("max"), goal = number("goal"),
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

    /** The values after the commands, in order. A missing operand invalidates the transaction. */
    fun run(start: Map<String, Double>, variables: List<StateVariable>): Map<String, Double> {
        if (!start.keys.containsAll(keys) || !variables.map { it.key }.containsAll(keys)) return start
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
            if (number.matches(right)) return Command(target, symbol, Operand.Number(right.toDouble().takeIf { it in -LIMIT..LIMIT } ?: return null))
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
    data class Stored(val value: Double, val day: String, val history: Map<String, Double> = emptyMap())

    fun value(variable: StateVariable, scope: String, now: Instant, zone: ZoneId): Double {
        val fresh = variable.clamped(variable.initial)
        val stored = scopes[scope]?.get(variable.key) ?: return fresh
        val today = now.atZone(zone).toLocalDate()
        val monday = today.minusDays(today.dayOfWeek.value - 1L)
        return variable.clamped(when {
            stored.day == today.toString() || variable.reset == "never" -> stored.value
            variable.reset == "daily" -> stored.history[today.toString()] ?: fresh
            variable.reset == "monthly" && stored.day.take(7) == today.toString().take(7) -> stored.value
            variable.reset == "weekly" && stored.day >= monday.toString() && stored.day < monday.plusWeeks(1).toString() -> stored.value
            else -> fresh
        })
    }

    fun metric(part: String, variable: StateVariable, scope: String, now: Instant, zone: ZoneId): Double? {
        val current = value(variable, scope, now, zone)
        val target = variable.goal ?: variable.max
        when (part) {
            "" -> return current
            "goal" -> return target
            "remaining" -> return target?.let { maxOf(0.0, it - current) }
            "progress" -> return variable.progress(current)
        }
        if (variable.reset != "daily") return null
        val today = now.atZone(zone).toLocalDate()
        val stored = scopes[scope]?.get(variable.key) ?: return 0.0
        fun completed(offset: Int): Boolean {
            val date = today.minusDays(offset.toLong()).toString()
            val amount = if (stored.day == date) stored.value else stored.history[date] ?: 0.0
            return amount >= (variable.goal ?: 1.0)
        }
        if (part == "streak") {
            val first = if (completed(0)) 0 else 1
            var offset = first
            while (offset <= 3660 && completed(offset)) offset++
            return (offset - first).toDouble()
        }
        return part.removePrefix("day").toIntOrNull()?.takeIf { it in 0..5 }?.let { if (completed(it)) 1.0 else 0.0 }
    }

    fun run(tap: StateTap, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): WidgetStates {
        val program = StateProgram.parse(tap.run) ?: return this
        val before = tap.variables.associate { it.key to value(it, tap.scope, now, zone) }
        if (before.size != tap.variables.size || before.size > 24 || !before.keys.containsAll(program.keys)) return this
        val day = day(now, zone)
        val after = program.run(before, tap.variables)
        val records = scopes[tap.scope].orEmpty().toMutableMap()
        for (variable in tap.variables) {
            val key = variable.key
            val value = after.getValue(key)
            if (before[key] == value) continue
            val old = records[key]
            val history = old?.history.orEmpty().toMutableMap()
            if (variable.reset == "daily") {
                if (old != null) history[old.day] = old.value
                history[day] = value
                if (history.size > 3660) history.keys.sorted().dropLast(3660).forEach { history.remove(it) }
            }
            records[key] = Stored(value, day, history)
        }
        return WidgetStates(scopes + (tap.scope to records))
    }

    fun toJson(): String = JsonObject(
        scopes.mapValues { (_, values) ->
            JsonObject(values.mapValues { (_, stored) -> buildJsonObject { put("value", stored.value); put("day", stored.day)
                if (stored.history.isNotEmpty()) put("history", JsonObject(stored.history.mapValues { JsonPrimitive(it.value) })) } })
        },
    ).toString()

    companion object {
        private fun day(now: Instant, zone: ZoneId) = now.atZone(zone).toLocalDate().toString()

        fun parse(text: String?): WidgetStates = runCatching {
            WidgetStates(
                Json.parseToJsonElement(text ?: return WidgetStates()).jsonObject.mapValues { (_, values) ->
                    values.jsonObject.mapValues { (_, stored) ->
                        Stored(stored.jsonObject.getValue("value").jsonPrimitive.content.toDouble(), stored.jsonObject.getValue("day").jsonPrimitive.content,
                            stored.jsonObject["history"]?.jsonObject?.mapValues { it.value.jsonPrimitive.content.toDouble() }.orEmpty())
                    }
                },
            )
        }.getOrDefault(WidgetStates())
    }
}
