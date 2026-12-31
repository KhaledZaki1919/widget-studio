package com.khaled.widgetstudio.spec

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/**
 * One instant read in one time zone (ADR-059, StateClock.swift). Days are whole numbers since 1970-01-01, so
 * "yesterday" is a subtraction: no month end, leap day or daylight-saving hour can shift it.
 */
class StateClock(instant: Instant, val zone: ZoneId) {
    /** Seconds since 1970. */
    val now: Double = instant.epochSecond + instant.nano / 1e9
    val today: Int = day(instant, zone)

    /** The instant a local day begins (01:00 on the days Cairo's clocks jump at midnight). */
    fun start(day: Int): Double = LocalDate.ofEpochDay(day.toLong()).atStartOfDay(zone).toEpochSecond().toDouble()

    companion object {
        fun day(instant: Instant, zone: ZoneId): Int = instant.atZone(zone).toLocalDate().toEpochDay().toInt()

        fun instant(seconds: Double): Instant = Instant.ofEpochMilli(Math.round(seconds * 1000))

        /** 0 = Sunday … 6 = Saturday. */
        fun weekday(day: Int): Int = Math.floorMod(day + 4, 7)

        /** `yyyy-MM-dd`, the form days are saved in. */
        fun text(day: Int): String = LocalDate.ofEpochDay(day.toLong()).toString()

        fun number(text: String): Int? = runCatching { LocalDate.parse(text).toEpochDay().toInt() }.getOrNull()

        fun monthStart(day: Int): Int = day - LocalDate.ofEpochDay(day.toLong()).dayOfMonth + 1

        fun weekStart(day: Int, first: Int): Int = day - (weekday(day) - first + 7) % 7

        /** The first day of the period [day] is in; null for values that never start again. */
        fun periodStart(day: Int, variable: StateVariable): Int? = when (variable.reset) {
            "daily" -> day
            "weekly" -> weekStart(day, variable.firstWeekday)
            "monthly" -> monthStart(day)
            "custom" -> maxOf(variable.every ?: 1, 1).let { Math.floorDiv(day, it) * it }
            else -> null
        }
    }
}
