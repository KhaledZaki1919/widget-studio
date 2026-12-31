package com.khaled.widgetstudio.spec

import com.khaled.widgetstudio.spec.BindingResolver.Value
import java.time.Instant

/**
 * One measurement of this phone's battery (ADR-068, BatteryReading.swift): level and charger of the same moment, from the
 * broadcast Android's own status bar uses. What the phone doesn't say stays null and shows as unknown; nothing is guessed.
 */
data class BatteryReading(val level: Double, val state: State?, val measured: Instant) {
    enum class State(val id: String) { UNPLUGGED("unplugged"), CHARGING("charging"), FULL("full"), NOT_CHARGING("notCharging") }

    /** The level is going up. A full battery, or one the phone holds back, is only plugged in. */
    val isCharging: Boolean? get() = state?.let { it == State.CHARGING }
    val isPlugged: Boolean? get() = state?.let { it != State.UNPLUGGED }

    fun isStale(now: Instant): Boolean = java.time.Duration.between(measured, now).seconds !in 0 until STALE_AFTER

    /** The catalog's values, all from this one reading. */
    fun live(now: Instant): Map<String, Value> = buildMap {
        fun bool(value: Boolean) = Value.Text(if (value) "1" else "0")
        put("battery.symbol", Value.Text(symbol(level)))
        put("battery.state", Value.Text(state?.id ?: "unknown"))
        put("battery.lastUpdated", Value.Date(measured))
        put("battery.isStale", bool(isStale(now)))
        // Android gives whole percent.
        put("battery.isExact", bool(true))
        isCharging?.let { put("battery.charging", bool(it)) }
        isPlugged?.let { put("battery.plugged", bool(it)) }
    }

    companion object {
        /** `battery.state` as a person reads it; conditions compare the name itself (BatteryReading.swift). */
        fun words(state: String, language: String): String? {
            val (en, ar) = when (State.entries.firstOrNull { it.id == state }) {
                State.CHARGING -> "Charging" to "بيشحن"
                State.FULL -> "Fully charged" to "البطارية ممتلئة"
                State.UNPLUGGED -> "On battery" to "على البطارية"
                State.NOT_CHARGING -> "Connected, not charging" to "متوصل من غير شحن"
                null -> return null
            }
            return if (language == "ar") ar else en
        }

        /** Seconds; the same as on iPhone. */
        const val STALE_AFTER = 1800L

        /** BatteryManager's constants, here so the tests need no phone. */
        private const val CHARGING = 2
        private const val DISCHARGING = 3
        private const val NOT_CHARGING = 4
        private const val FULL = 5

        /**
         * The extras of `ACTION_BATTERY_CHANGED`: `level` out of `scale`, `status` and `plugged` (0 = no charger, -1 = not said).
         * The plug decides first: some phones still say "full" for minutes after the charger is pulled out.
         */
        fun of(level: Int, scale: Int, status: Int, plugged: Int, measured: Instant): BatteryReading? {
            if (level < 0 || scale <= 0 || level > scale) return null
            val state = when {
                plugged == 0 -> State.UNPLUGGED
                status == CHARGING -> State.CHARGING
                status == FULL -> State.FULL
                plugged > 0 && (status == NOT_CHARGING || status == DISCHARGING) -> State.NOT_CHARGING
                status == DISCHARGING -> State.UNPLUGGED
                else -> null
            }
            return BatteryReading(level.toDouble() / scale, state, measured)
        }

        /** The nearest drawing, so 51% is half full (DeviceFormat.batterySymbol). */
        fun symbol(level: Double): String = when {
            level < 0.125 -> "battery.0"
            level < 0.375 -> "battery.25"
            level < 0.625 -> "battery.50"
            level < 0.875 -> "battery.75"
            else -> "battery.100"
        }
    }
}
