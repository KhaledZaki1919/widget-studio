package com.khaled.widgetstudio.spec

import java.time.Instant
import kotlin.math.cos
import kotlin.math.floor

/** ADR-034: the moon's phase from the date alone (MoonPhase.swift, same cases in the tests). */
class MoonPhase(now: Instant) {
    /** Days since the last new moon, 0 ..< 29.53. */
    val age: Double = run {
        val days = (now.epochSecond - REFERENCE) / 86_400.0
        val cycles = days / SYNODIC
        (cycles - floor(cycles)) * SYNODIC
    }

    val illumination: Double get() = (1 - cos(2 * Math.PI * age / SYNODIC)) / 2
    val index: Int get() = floor(age / SYNODIC * 8 + 0.5).toInt() % 8
    val symbol: String get() = SYMBOLS[index]
    val name: LText get() = NAMES[index]

    companion object {
        /** 2000-01-06 18:14 UTC, a new moon. */
        const val REFERENCE = 947_182_440L
        const val SYNODIC = 29.530588853
        private val SYMBOLS = listOf(
            "moonphase.new.moon", "moonphase.waxing.crescent", "moonphase.first.quarter", "moonphase.waxing.gibbous",
            "moonphase.full.moon", "moonphase.waning.gibbous", "moonphase.last.quarter", "moonphase.waning.crescent",
        )
        private val NAMES = listOf(
            LText.Localized("New moon", "محاق"), LText.Localized("Waxing crescent", "هلال متزايد"),
            LText.Localized("First quarter", "تربيع أول"), LText.Localized("Waxing gibbous", "أحدب متزايد"),
            LText.Localized("Full moon", "بدر"), LText.Localized("Waning gibbous", "أحدب متناقص"),
            LText.Localized("Last quarter", "تربيع ثانٍ"), LText.Localized("Waning crescent", "هلال متناقص"),
        )
    }
}
