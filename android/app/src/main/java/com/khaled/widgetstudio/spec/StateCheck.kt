package com.khaled.widgetstudio.spec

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
        val start = StateMath.resolve(spec.state, spec.state.associate { it.key to it.clamped(it.initial) }) ?: return emptyList()
        val alive = mutableSetOf<Int>()
        val seen = mutableSetOf(start)
        val queue = ArrayDeque(listOf(start))
        while (queue.isNotEmpty() && alive.size < buttons.size) {
            val values = queue.removeFirst()
            val resolver = BindingResolver(spec, RenderContext(java.time.Instant.EPOCH, language = "en",
                overrides = buildMap {
                    for (variable in spec.state) {
                        val value = values[variable.key] ?: continue
                        val key = "state." + variable.key
                        put(key, value.toString())
                        (variable.goal ?: variable.max)?.let { goal ->
                            put("$key.goal", goal.toString())
                            put("$key.remaining", maxOf(0.0, goal - value).toString())
                            variable.progress(value)?.let { put("$key.progress", it.toString()) }
                        }
                        if (variable.reset == "daily") {
                            val done = if (value >= (variable.goal ?: 1.0)) "1" else "0"
                            put("$key.day0", done)
                            put("$key.streak", done)
                        }
                    }
                }))
            for ((index, program) in buttons) {
                val condition = spec.layers[index].condition
                if (condition != null && "state." in condition && !resolver.isSatisfied(condition)) continue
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
