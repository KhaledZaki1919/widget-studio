package com.khaled.widgetstudio.spec

import java.time.Instant

/**
 * What can be read from a variable besides its value: `{{state.<key>.<reading>}}` (ADR-059, StateReading.swift).
 * The catalog (`capabilities.json`) lists the same names; `CapabilityCatalogTest` compares them.
 */
object StateReading {
    enum class Kind { TEXT, NUMBER, LEVELS, DATE }

    sealed class Value {
        data class Number(val value: Double) : Value()
        /** A share 0…1, shown as whole percent. */
        data class Share(val value: Double) : Value()
        data class Text(val text: LText) : Value()
        data class Date(val instant: Instant) : Value()
        data class Levels(val levels: List<Double>) : Value()
    }

    val daily = setOf(
        "streak", "best", "day0", "day1", "day2", "day3", "day4", "day5", "day6", "week", "weekDays", "month", "monthDays", "total", "average",
        "history", "weekHistory", "chart",
    )

    val kinds: Map<String, Kind> = buildMap {
        for (name in listOf("", "progress", "goal", "remaining", "running", "days", "hours", "minutes") + daily) put(name, Kind.NUMBER)
        for (name in listOf("history", "weekHistory", "chart")) put(name, Kind.LEVELS)
        for (name in listOf("label", "time")) put(name, Kind.TEXT)
        for (name in listOf("clock", "last")) put(name, Kind.DATE)
    }

    fun kind(reading: String): Kind? = kinds[reading]

    /** The kind of `{{state.<key>.<reading>}}` for this variable (a date variable's own value is a moment). */
    fun kind(reading: String, variable: StateVariable): Kind? = if (reading.isEmpty() && variable.kind == "date") Kind.DATE else kinds[reading]

    /** Why this variable has no such reading; null when it does. */
    fun problem(reading: String, variable: StateVariable): String? {
        val name = "state.${variable.key}" + if (reading.isEmpty()) "" else ".$reading"
        if (reading !in kinds) return "\"$name\" is not a reading; use ${kinds.keys.filter { it.isNotEmpty() }.sorted().joinToString(", ")}"
        if (reading in daily && (variable.reset != "daily" || variable.formula != null))
            return "\"$name\" needs a variable with \"reset\": \"daily\" (its days are what is saved)"
        return when (reading) {
            "progress", "goal", "remaining" -> if (variable.target == null || variable.progress(0.0) == null) "\"$name\" needs a \"goal\" or a \"max\" on the variable" else null
            "label" -> if (variable.kind == "choice") null else "\"$name\" needs \"type\": \"choice\" with \"options\""
            "running", "clock", "time" -> if (variable.kind == "timer") null else "\"$name\" needs \"type\": \"timer\""
            "days", "hours", "minutes" -> if (variable.kind == "date") null else "\"$name\" needs \"type\": \"date\""
            "last" -> if (variable.formula == null) null else "\"$name\" is calculated, so it has no last change"
            else -> null
        }
    }

    /** `12:05`, or `1:02:05` from an hour on. */
    fun duration(seconds: Double): String {
        val whole = maxOf(seconds, 0.0).toLong()
        fun two(value: Long) = if (value < 10) "0$value" else "$value"
        val minutes = whole / 60 % 60
        return if (whole >= 3600) "${whole / 3600}:${two(minutes)}:${two(whole % 60)}" else "$minutes:${two(whole % 60)}"
    }
}
