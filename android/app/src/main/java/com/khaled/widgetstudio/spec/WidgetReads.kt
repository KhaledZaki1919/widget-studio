package com.khaled.widgetstudio.spec

/**
 * What one widget reads (ADR-068): data source → value → design → widget. An event, a download or a tap redraws the widgets
 * that read it and no others; WidgetIndex.swift keeps the same thing on iPhone.
 */
data class WidgetReads(
    /** The bindings of every size, and the actions of its buttons. */
    val names: Set<String>,
    /** The catalog groups of the bindings. */
    val groups: Set<String>,
    /** Whose variables it shows. */
    val scope: String,
    /** Moves by itself: a clock, a countdown, a running timer. */
    val moves: Boolean,
) {
    /** Whether a tap on `action` can change what this widget shows. `tapScope`: whose variables a `state.run` changed. */
    fun isChangedBy(action: String, tapScope: String?): Boolean = when {
        action == "state.run" -> tapScope == scope
        else -> changes.firstOrNull { (prefix, _) -> action.startsWith(prefix) }?.second?.any { changed -> names.any { it.startsWith(changed) } } ?: false
    }

    companion object {
        private val changes = listOf(
            "counter." to listOf("counter."), "stopwatch." to listOf("stopwatch.", "focus."), "timer." to listOf("timer."), "task." to listOf("tasks.", "reminders."),
            "media." to listOf("media."), "volume." to listOf("volume.", "system.silent"), "brightness." to listOf("brightness."), "system." to listOf("system."),
        )
        private val moving = listOf(
            "time.", "tz.", "day.", "hourly.", "prayer.next", "calendar.next", "timer.", "stopwatch.", "focus.", "tasks.", "media.elapsed", "media.remaining", "media.progress",
        )

        fun of(spec: WidgetSpec, scope: String): WidgetReads {
            val layers = spec.allLayouts.flatMap { it.layers }.flatMap { it.flattened }
            val bindings = layers.flatMap(BindingNames::own).toMutableSet()
            if (layers.any { it.content is LayerContent.ForecastRow }) bindings += "weather.temp"
            val timers = spec.state.any { it.kind == "timer" || it.kind == "date" }
            val moves = timers || bindings.any { name -> moving.any { name.startsWith(it) } } ||
                layers.any { it.content is LayerContent.AnalogClock || (it.content as? LayerContent.Text)?.liveKind != null }
            return WidgetReads(bindings + layers.mapNotNull { (it.content as? LayerContent.Button)?.action }, bindings.mapNotNull(::group).toSet(), scope, moves)
        }

        /** The catalog group of a binding, also of the ones that carry a key of the design. */
        fun group(name: String): String? = Capabilities.binding(name)?.group ?: when (name.substringBefore('.')) {
            "stock", "feed" -> "market"
            "state" -> "app"
            "field" -> "field"
            "tz", "days" -> "time"
            else -> null
        }
    }
}
