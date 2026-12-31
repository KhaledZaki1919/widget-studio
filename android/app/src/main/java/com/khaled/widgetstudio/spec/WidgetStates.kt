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
import kotlin.math.ceil
import kotlin.math.floor

/**
 * The saved values of every widget by scope: the saved design's id, or the template's (WidgetStates.swift). Two widgets
 * that show the same design share its values; a duplicate has its own.
 */
data class WidgetStates(
    val scopes: Map<String, Map<String, Stored>> = emptyMap(),
    /** The last taps of each scope, oldest first. */
    val journal: Map<String, List<Entry>> = emptyMap(),
) {
    data class Stored(
        val value: Double,
        /** `yyyy-MM-dd` of the tap that wrote it. */
        val day: String,
        /** A daily variable's days. */
        val history: Map<String, Double> = emptyMap(),
        /** When a running timer started, in seconds since 1970; [value] is what it had counted before. */
        val since: Double? = null,
        /** The moment of the last change. */
        val at: Double? = null,
        /** What days older than [history] keeps added up to. */
        val olderTotal: Double? = null,
        val olderBest: Double? = null,
    ) {
        /** Days that reached the goal (or 1), as day numbers in order. */
        fun doneDays(variable: StateVariable): List<Int> = history.filter { it.value >= (variable.goal ?: 1.0) }.keys.mapNotNull(StateClock::number).sorted()

        fun folded(variable: StateVariable, limit: Int): Stored {
            if (history.size <= limit) return this
            val expired = history.keys.sorted().dropLast(limit)
            return copy(
                history = history - expired.toSet(),
                olderBest = maxOf(olderBest ?: 0.0, longestRun(doneDays(variable)).toDouble()),
                olderTotal = expired.fold(olderTotal ?: 0.0) { sum, day -> sum + history.getValue(day) },
            )
        }
    }

    /** One tap, kept so `undo` can take it back. */
    data class Entry(val run: String, val at: Double, val day: String, val before: List<Change>) {
        /** A variable before the tap; no [value]: it had never been saved. [dayValue]: what the tap's own day had in the history. */
        data class Change(val key: String, val value: Double?, val day: String?, val since: Double?, val at: Double?, val dayValue: Double?)
    }

    // MARK: Reading

    fun value(variable: StateVariable, scope: String, now: Instant, zone: ZoneId): Double = value(variable, scope, StateClock(now, zone))

    /** The saved value if it still counts today, plus what a running timer has added. */
    fun value(variable: StateVariable, scope: String, clock: StateClock): Double {
        val stored = scopes[scope]?.get(variable.key) ?: return variable.clamped(variable.initial)
        val start = StateClock.periodStart(clock.today, variable)
        val day = StateClock.number(stored.day) ?: clock.today
        var value = when {
            start == null || StateClock.periodStart(day, variable) == start -> stored.value
            variable.reset == "daily" -> stored.history[StateClock.text(clock.today)] ?: variable.initial
            else -> variable.initial
        }
        if (variable.kind == "timer" && stored.since != null) {
            value += maxOf(0.0, clock.now - maxOf(stored.since, start?.let(clock::start) ?: stored.since))
            variable.goal?.let { value = minOf(value, it) }
        }
        return variable.clamped(value)
    }

    fun isRunning(variable: StateVariable, scope: String, clock: StateClock): Boolean {
        if (variable.kind != "timer" || scopes[scope]?.get(variable.key)?.since == null) return false
        return variable.goal?.let { value(variable, scope, clock) < it } ?: true
    }

    fun reading(name: String, variable: StateVariable, scope: String, now: Instant, zone: ZoneId, variables: List<StateVariable>): StateReading.Value? =
        StateEvaluation(this, scope, StateClock(now, zone), variables).reading(name, variable)

    /** A numeric reading. */
    fun metric(part: String, variable: StateVariable, scope: String, now: Instant, zone: ZoneId, variables: List<StateVariable> = emptyList()): Double? =
        when (val value = reading(part, variable, scope, now, zone, variables.ifEmpty { listOf(variable) })) {
            is StateReading.Value.Number -> value.value
            is StateReading.Value.Share -> value.value
            else -> null
        }

    /** Every numeric reading by binding name, for tests and summaries. */
    fun preview(variables: List<StateVariable>, scope: String, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): Map<String, String> {
        val evaluation = StateEvaluation(this, scope, StateClock(now, zone), variables)
        return buildMap {
            for (variable in variables) for ((name, kind) in StateReading.kinds) {
                if (kind != StateReading.Kind.NUMBER) continue
                evaluation.number(variable.key, name)?.let { put("state." + variable.key + (if (name.isEmpty()) "" else ".$name"), it.toString()) }
            }
        }
    }

    // MARK: Changing

    /** One tap as one step: every command counts, or none does. */
    fun run(tap: StateTap, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): WidgetStates {
        val program = StateProgram.parse(tap.run) ?: return this
        val variables = tap.variables
        if (variables.size > MAX_VARIABLES || variables.map { it.key }.toSet().size != variables.size || program.problems(variables).isNotEmpty()) return this
        val clock = StateClock(now, zone)
        if (program.isUndo) return undone(tap.scope, clock)
        var next = this
        for (command in program.commands) next = next.applied(command, tap, clock) ?: return this
        val evaluation = StateEvaluation(next, tap.scope, clock, variables)
        if (variables.any { it.formula != null && evaluation.number(it.key, "") == null }) return this
        val before = scopes[tap.scope].orEmpty()
        val changed = next.scopes[tap.scope].orEmpty().filter { before[it.key] != it.value }.keys.sorted()
        if (changed.isEmpty()) return this
        val today = StateClock.text(clock.today)
        val entry = Entry(tap.run, clock.now, today, changed.map { key ->
            val old = before[key]
            Entry.Change(key, old?.value, old?.day, old?.since, old?.at, old?.history?.get(today))
        })
        return next.copy(journal = journal + (tap.scope to (journal[tap.scope].orEmpty() + entry).takeLast(MAX_ENTRIES)))
    }

    /** Only today's taps: yesterday's numbers are history. */
    private fun undone(scope: String, clock: StateClock): WidgetStates {
        val today = StateClock.text(clock.today)
        val entries = journal[scope].orEmpty()
        val last = entries.lastOrNull()?.takeIf { it.day == today } ?: return this
        val records = scopes[scope].orEmpty().toMutableMap()
        for (change in last.before) {
            val stored = records[change.key]
            if (change.value == null || stored == null) {
                records -= change.key
                continue
            }
            records[change.key] = stored.copy(
                value = change.value, day = change.day ?: stored.day, since = change.since, at = change.at,
                history = if (change.dayValue != null) stored.history + (today to change.dayValue) else stored.history - today,
            )
        }
        return copy(scopes = scopes + (scope to records), journal = journal + (scope to entries.dropLast(1)))
    }

    /** null = the whole tap is refused. */
    private fun applied(command: StateProgram.Command, tap: StateTap, clock: StateClock): WidgetStates? {
        val evaluation = StateEvaluation(this, tap.scope, clock, tap.variables)
        if (command.condition != null && !evaluation.holds(command.condition)) return this
        if (command.key.isEmpty()) return tap.variables.filter { it.formula == null }.fold(this) { states, it -> states.written(it, it.initial, null, tap.scope, clock) }
        val variable = tap.variables.firstOrNull { it.key == command.key && it.formula == null } ?: return null
        val current = value(variable, tap.scope, clock)
        return when (val effect = command.effect) {
            is StateProgram.Effect.Assign -> {
                val amount = evaluation.value(effect.operand) ?: return null
                written(variable, when (effect.symbol) { "+=" -> current + amount; "-=" -> current - amount; else -> amount }, null, tap.scope, clock)
            }
            is StateProgram.Effect.Verb -> ran(effect.name, variable, current, tap.scope, clock)
        }
    }

    private fun ran(verb: String, variable: StateVariable, current: Double, scope: String, clock: StateClock): WidgetStates {
        val running = isRunning(variable, scope, clock)
        val isTimer = variable.kind == "timer"
        return when {
            verb == "reset" -> written(variable, variable.initial, null, scope, clock)
            verb == "next" || verb == "previous" -> {
                val count = variable.high + 1
                val moved = current + if (verb == "next") 1 else -1
                written(variable, if (moved >= count) 0.0 else if (moved < 0) count - 1 else moved, null, scope, clock)
            }
            verb == "toggle" && !isTimer -> written(variable, if (current == 0.0) 1.0 else 0.0, null, scope, clock)
            (verb == "stop" || verb == "toggle") && running -> written(variable, current, null, scope, clock)
            verb == "stop" || (verb == "start" && running) -> this
            // A finished countdown starts over.
            else -> written(variable, if (variable.goal != null && current >= variable.goal) variable.initial else current, clock.now, scope, clock)
        }
    }

    private fun written(variable: StateVariable, value: Double, since: Double?, scope: String, clock: StateClock): WidgetStates {
        val next = variable.clamped(value)
        val old = scopes[scope]?.get(variable.key)
        if (next == value(variable, scope, clock) && since == old?.since) return this
        val today = StateClock.text(clock.today)
        var history = old?.history.orEmpty()
        if (variable.reset == "daily") {
            if (old != null) history = history + (old.day to if (old.day == today) next else settled(variable, old, clock))
            history = history + (today to next)
        }
        val stored = Stored(next, today, history, since, clock.now, old?.olderTotal, old?.olderBest).let { if (variable.reset == "daily") it.folded(variable, MAX_DAYS) else it }
        return copy(scopes = scopes + (scope to scopes[scope].orEmpty() + (variable.key to stored)))
    }

    /** What a day ended with: a timer still running counts up to midnight. */
    private fun settled(variable: StateVariable, stored: Stored, clock: StateClock): Double {
        val since = stored.since ?: return stored.value
        val day = StateClock.number(stored.day) ?: return stored.value
        val total = stored.value + maxOf(0.0, minOf(clock.start(day + 1), clock.now) - since)
        return variable.clamped(variable.goal?.let { minOf(total, it) } ?: total)
    }

    // MARK: File

    /** Without the scopes that start with [prefix]: the records of a widget that counted on its own and was removed (ADR-063). */
    fun forgetting(prefix: String) = WidgetStates(scopes.filterKeys { !it.startsWith(prefix) }, journal.filterKeys { !it.startsWith(prefix) })

    fun toJson(): String = buildJsonObject {
        for ((scope, values) in scopes) put(scope, JsonObject(values.mapValues { (_, stored) -> stored.json() }))
        // Shaped like a scope, so an app from before ADR-059 still reads the rest.
        if (journal.isNotEmpty()) put(JOURNAL, JsonObject(journal.mapValues { (_, entries) ->
            buildJsonObject { put("value", 0); put("day", ""); put("entries", JsonArray(entries.map { it.json() })) }
        }))
    }.toString()

    private fun Stored.json(): JsonObject = buildJsonObject {
        put("value", value)
        put("day", day)
        if (history.isNotEmpty()) put("history", JsonObject(history.mapValues { JsonPrimitive(it.value) }))
        since?.let { put("since", it) }
        at?.let { put("at", it) }
        olderTotal?.let { put("olderTotal", it) }
        olderBest?.let { put("olderBest", it) }
    }

    private fun Entry.json(): JsonObject = buildJsonObject {
        put("run", run)
        put("at", at)
        put("day", day)
        put("before", JsonArray(before.map { change ->
            buildJsonObject {
                put("key", change.key)
                change.value?.let { put("value", it) }
                change.day?.let { put("day", it) }
                change.since?.let { put("since", it) }
                change.at?.let { put("at", it) }
                change.dayValue?.let { put("dayValue", it) }
            }
        }))
    }

    companion object {
        /** Ten years of days per variable; older ones are folded into the total and the longest streak. */
        const val MAX_DAYS = 3660
        const val MAX_VARIABLES = 24
        private const val MAX_ENTRIES = 10
        private const val JOURNAL = "#journal"

        fun longestRun(days: List<Int>): Int {
            var best = 0
            var run = 0
            var last: Int? = null
            for (day in days) {
                run = if (last == day - 1) run + 1 else 1
                best = maxOf(best, run)
                last = day
            }
            return best
        }

        fun parse(text: String?): WidgetStates = parseOrNull(text) ?: WidgetStates()

        /** null when there is a text this version can't read: the caller sets it aside before writing. */
        fun parseOrNull(text: String?): WidgetStates? {
            if (text == null) return WidgetStates()
            return runCatching {
                val root = Json.parseToJsonElement(text).jsonObject
                val scopes = (root - JOURNAL).mapValues { (_, values) -> values.jsonObject.mapValues { (_, stored) -> stored(stored.jsonObject) } }
                // A journal this version can't read costs an undo, never the values.
                val journal = runCatching {
                    root[JOURNAL]?.jsonObject?.mapValues { (_, value) -> value.jsonObject.getValue("entries").jsonArray.map { entry(it.jsonObject) } }
                }.getOrNull().orEmpty()
                WidgetStates(scopes, journal)
            }.getOrNull()
        }

        private fun JsonObject.number(key: String): Double? = (this[key] as? JsonPrimitive)?.doubleOrNull
        private fun JsonObject.text(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun stored(o: JsonObject) = Stored(
            o.getValue("value").jsonPrimitive.content.toDouble(), o.getValue("day").jsonPrimitive.content,
            o["history"]?.jsonObject?.mapValues { it.value.jsonPrimitive.content.toDouble() }.orEmpty(),
            o.number("since"), o.number("at"), o.number("olderTotal"), o.number("olderBest"),
        )

        private fun entry(o: JsonObject) = Entry(
            o.text("run").orEmpty(), o.number("at") ?: 0.0, o.text("day").orEmpty(),
            o.getValue("before").jsonArray.map { it.jsonObject }.map {
                Entry.Change(it.text("key").orEmpty(), it.number("value"), it.text("day"), it.number("since"), it.number("at"), it.number("dayValue"))
            },
        )
    }
}

/** Reads one scope at one instant, calculating each formula once. */
class StateEvaluation(private val states: WidgetStates, private val scope: String, private val clock: StateClock, variables: List<StateVariable>) {
    private val variables = variables.asReversed().associateBy { it.key }
    private val results = mutableMapOf<String, Double?>()
    private val active = mutableSetOf<String>()

    fun number(key: String, name: String): Double? {
        val variable = variables[key] ?: return null
        return when (val reading = reading(name, variable)) {
            is StateReading.Value.Number -> reading.value
            is StateReading.Value.Share -> reading.value
            is StateReading.Value.Date -> if (name.isEmpty()) reading.instant.toEpochMilli() / 1000.0 else null
            else -> null
        }
    }

    fun value(operand: StateProgram.Operand): Double? = when (operand) {
        is StateProgram.Operand.Number -> operand.value
        is StateProgram.Operand.Now -> clock.now
        is StateProgram.Operand.Variable -> number(operand.key, operand.reading)
        is StateProgram.Operand.Not -> number(operand.key, "")?.let { if (it == 0.0) 1.0 else 0.0 }
    }

    fun holds(condition: StateProgram.Guard): Boolean {
        val left = value(condition.left) ?: return false
        val right = value(condition.right) ?: return false
        return when (condition.symbol) {
            ">=" -> left >= right
            "<=" -> left <= right
            "!=" -> left != right
            "==" -> left == right
            ">" -> left > right
            else -> left < right
        }
    }

    private fun current(variable: StateVariable): Double? {
        val formula = variable.formula ?: return states.value(variable, scope, clock)
        if (variable.key in results) return results[variable.key]
        if (!active.add(variable.key)) return null
        val result = StateMath.parse(formula)?.let { StateMath.value(it, ::number) }
        active -= variable.key
        results[variable.key] = result
        return result
    }

    fun reading(name: String, variable: StateVariable): StateReading.Value? {
        if (StateReading.problem(name, variable) != null) return null
        val current = current(variable) ?: return null
        val isTimer = variable.kind == "timer"
        fun number(value: Double) = StateReading.Value.Number(value)
        fun date(seconds: Double) = StateReading.Value.Date(StateClock.instant(seconds))
        return when (name) {
            "" -> if (variable.kind == "date") (if (current > 0) date(current) else null) else number(if (isTimer) floor(current) else current)
            "goal" -> variable.target?.let(::number)
            // A timer's seconds are whole.
            "remaining" -> variable.target?.let { number(maxOf(0.0, it - current).let { left -> if (isTimer) ceil(left) else left }) }
            "progress" -> variable.progress(current)?.let { StateReading.Value.Share(it) }
            "label" -> variable.options?.getOrNull(current.toInt())?.let { StateReading.Value.Text(it) }
            "running" -> number(if (states.isRunning(variable, scope, clock)) 1.0 else 0.0)
            "clock" -> if (states.isRunning(variable, scope, clock)) date(variable.goal?.let { clock.now + it - current } ?: (clock.now - current)) else null
            "time" -> StateReading.Value.Text(LText.Plain(StateReading.duration(variable.goal?.let { ceil(it - current) } ?: current)))
            "last" -> stored(variable)?.at?.let(::date)
            "days" -> if (current > 0) number(maxOf(clock.today - StateClock.day(StateClock.instant(current), clock.zone), 0).toDouble()) else null
            "hours" -> if (current > 0) number(floor(maxOf(clock.now - current, 0.0) / 3600)) else null
            "minutes" -> if (current > 0) number(floor(maxOf(clock.now - current, 0.0) / 60)) else null
            else -> days(name, variable, current)
        }
    }

    private fun stored(variable: StateVariable) = states.scopes[scope]?.get(variable.key)

    // MARK: Days

    private fun amount(day: Int, variable: StateVariable, current: Double): Double {
        if (day == clock.today) return current
        val stored = stored(variable) ?: return 0.0
        val text = StateClock.text(day)
        return if (stored.day == text) stored.value else stored.history[text] ?: 0.0
    }

    /** Today counts with its value now; the others as they ended. */
    private fun days(name: String, variable: StateVariable, current: Double): StateReading.Value? {
        val today = clock.today
        val goal = variable.goal ?: 1.0
        fun sum(range: IntRange) = range.sumOf { amount(it, variable, current) }
        fun isDone(day: Int) = amount(day, variable, current) >= goal
        fun number(value: Double) = StateReading.Value.Number(value)
        fun saved(record: WidgetStates.Stored) = record.history + (record.day to record.value) + (StateClock.text(today) to current)
        val week = StateClock.weekStart(today, variable.firstWeekday)
        val month = StateClock.monthStart(today)
        return when (name) {
            "streak" -> {
                // Not done yet today? Count from yesterday, so the streak survives the morning.
                val first = if (isDone(today)) today else today - 1
                var day = first
                while (first - day <= WidgetStates.MAX_DAYS && isDone(day)) day -= 1
                number((first - day).toDouble())
            }
            "best" -> {
                val record = stored(variable) ?: WidgetStates.Stored(0.0, StateClock.text(today))
                number(maxOf(record.olderBest ?: 0.0, WidgetStates.longestRun(record.copy(history = saved(record)).doneDays(variable)).toDouble()))
            }
            "week" -> number(sum(week..today))
            "month" -> number(sum(month..today))
            "weekDays" -> number((week..today).count(::isDone).toDouble())
            "monthDays" -> number((month..today).count(::isDone).toDouble())
            "total" -> number(stored(variable)?.let { (it.olderTotal ?: 0.0) + saved(it).values.sum() } ?: current)
            "average" -> {
                // The last seven days, fewer in the first week.
                val first = stored(variable)?.let { record -> saved(record).keys.mapNotNull(StateClock::number).minOrNull() } ?: today
                val start = maxOf(today - 6, minOf(first, today))
                number(sum(start..today) / (today - start + 1))
            }
            "history" -> StateReading.Value.Levels((today - 5..today).map { if (isDone(it)) 1.0 else 0.0 })
            "weekHistory" -> StateReading.Value.Levels((week..week + 6).map { if (it <= today && isDone(it)) 1.0 else 0.0 })
            "chart" -> {
                val values = (today - 6..today).map { amount(it, variable, current) }
                val top = variable.target ?: maxOf(values.max(), 1.0)
                StateReading.Value.Levels(values.map { if (top > 0) (it / top).coerceIn(0.0, 1.0) else 0.0 })
            }
            else -> name.removePrefix("day").toIntOrNull()?.takeIf { it in 0..6 }?.let { number(if (isDone(today - it)) 1.0 else 0.0) }
        }
    }
}
