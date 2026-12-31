package com.khaled.widgetstudio.spec

import java.time.Instant

/** How a data source stays current (ADR-068, SourcePolicy.swift): the catalog's `groups[].refresh`, one table for both platforms. Seconds. */
data class SourcePolicy(
    val strategy: String,
    /** A stored value is used this long without asking again. */
    val fresh: Long,
    /** After this a value is shown as old; null = it doesn't age. */
    val stale: Long?,
    /** A stored value may stand in this long when a new one can't be had. */
    val keep: Long?,
    val network: Boolean,
    val needs: List<String>,
    val android: List<String>,
) {
    companion object {
        fun of(group: String): SourcePolicy? = Capabilities.policies[group]
        fun fresh(group: String, otherwise: Long): Long = of(group)?.fresh ?: otherwise
        fun keep(group: String, otherwise: Long): Long = of(group)?.keep ?: otherwise

        /** The groups a widget reads and what those are worked out from (prayer times need the place). */
        fun withNeeds(groups: Set<String>): Set<String> = groups + groups.flatMap { of(it)?.needs ?: emptyList() }
    }
}

/** When the values on a widget were measured, by source, and what went wrong last (Measurements in SourcePolicy.swift). */
data class Measurements(val dates: Map<String, Instant> = emptyMap(), val problem: RefreshOutcome? = null) {
    /** The oldest value on the widget; null when it shows nothing that is measured. */
    val oldest: Instant? get() = dates.values.minOrNull()

    fun isStale(now: Instant): Boolean = dates.any { (source, measured) ->
        val stale = SourcePolicy.of(source)?.stale ?: return@any false
        !measured.isAfter(now) && java.time.Duration.between(measured, now).seconds >= stale
    }

    fun live(now: Instant, language: String): Map<String, BindingResolver.Value> = mapOf(
        "data.lastUpdated" to BindingResolver.Value.Date(oldest ?: now),
        "data.isStale" to BindingResolver.Value.Text(if (isStale(now)) "1" else "0"),
        "data.status" to BindingResolver.Value.Text((problem ?: RefreshOutcome.UPDATED).text(language)),
    )
}

/** What a refresh brought, said only when it is known. */
enum class RefreshOutcome(private val en: String, private val ar: String) {
    UPDATED("Updated", "اتحدّث"), OFFLINE("Offline", "مفيش إنترنت"), PERMISSION("Permission needed", "محتاج إذن"), UNAVAILABLE("Not available", "البيانات مش متاحة");

    fun text(language: String): String = if (language.startsWith("ar")) ar else en
}

/** How often a design asks for new data (ADR-068). The user's choice in the editor; designs without one are smart. */
enum class RefreshMode(val id: String) {
    SMART("smart"), SAVER("saver"), MANUAL("manual");

    /** Whether the background may ask for new data now; `sinceMillis`: since it last did for this widget, null = never. */
    fun isDue(sinceMillis: Long?): Boolean = when (this) {
        SMART -> true
        SAVER -> sinceMillis == null || sinceMillis < 0 || sinceMillis >= SAVER_MILLIS
        MANUAL -> false
    }

    companion object {
        /** Four of the worker's 15 minutes, less its slack. */
        const val SAVER_MILLIS = 55 * 60_000L

        fun of(id: String?): RefreshMode? = entries.firstOrNull { it.id == id }
    }
}

/** After a failed download the address is left alone, longer each time, unless the user asks (Downloads.swift). */
data class DownloadPause(val failures: Int, val untilMillis: Long) {
    fun isPaused(now: Long): Boolean = now < untilMillis && untilMillis - now <= LONGEST

    companion object {
        const val LONGEST = 1_800_000L

        fun after(previous: DownloadPause?, now: Long): DownloadPause {
            val failures = minOf((previous?.failures ?: 0) + 1, 10)
            return DownloadPause(failures, now + minOf(60_000L shl (failures - 1), LONGEST))
        }
    }
}
