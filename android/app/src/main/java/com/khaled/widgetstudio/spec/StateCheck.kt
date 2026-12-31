package com.khaled.widgetstudio.spec

import java.time.Instant
import java.time.ZoneOffset

/**
 * Uses a layout before anyone does (ADR-058, ADR-059, StateCheck.swift): presses every `state.run` button with the real
 * engine, from the first state and from the states other taps, the next day and a finished timer lead to, and compares
 * what every other layer shows before and after.
 */
object StateCheck {
    const val MAX_VARIABLES = WidgetStates.MAX_VARIABLES
    const val MAX_STATES = 400

    /** Layer index to message, for buttons that can never change something the layout shows. */
    fun deadButtons(spec: WidgetSpec): List<Pair<Int, String>> {
        val buttons = spec.layers.mapIndexedNotNull { index, layer ->
            (layer.content as? LayerContent.Button)?.takeIf { it.action == "state.run" }?.arg?.takeIf { StateProgram.parse(it) != null }?.let { index to it }
        }
        if (buttons.isEmpty() || spec.state.size > MAX_VARIABLES || StateMath.problems(spec.state).isNotEmpty()) return emptyList()
        val walk = Walk(spec, buttons)
        walk.explore(passingTime = false)
        if (walk.waiting.isNotEmpty() && walk.isComplete) walk.explore(passingTime = true)
        return walk.waiting.sorted().map { index ->
            index to when {
                !walk.isComplete -> "incomplete coverage: not reached in $MAX_STATES states; simplify its \"when\" or the limits"
                index !in walk.seen -> "this button never shows: its \"when\" is not true in any state the other buttons lead to"
                else -> "a tap changes nothing this layout shows; show the variable with {{state.<key>}} or change the command"
            }
        }
    }

    /** The states a layout can reach, found by using it. */
    private class Walk(private val spec: WidgetSpec, private val buttons: List<Pair<Int, String>>) {
        /** [time]: seconds after the first look. */
        private class Node(val states: WidgetStates, val time: Long)

        /** Buttons that haven't changed anything yet, and those that were on screen at least once. */
        val waiting = buttons.map { it.first }.toMutableSet()
        val seen = mutableSetOf<Int>()
        var isComplete = true
            private set
        private val keepsTime = spec.state.any { it.kind == "timer" || it.kind == "date" }

        fun explore(passingTime: Boolean) {
            val queue = ArrayDeque(listOf(Node(WidgetStates(), 0)))
            val known = mutableSetOf(name(queue.first()))
            isComplete = true
            val waits = if (passingTime) listOf(86_400L) + spec.state.filter { it.kind == "timer" }.mapNotNull { it.goal?.toLong() }.toSortedSet() else emptyList()
            while (queue.isNotEmpty() && waiting.isNotEmpty()) {
                val node = queue.removeFirst()
                val resolver = resolver(node)
                val before = looks(node)
                val followers = waits.map { Node(node.states, node.time + it) }.filter { it.time <= 7 * 86_400 }.toMutableList()
                for ((index, run) in buttons) {
                    val condition = spec.layers[index].condition
                    if (condition != null && !holds(condition, resolver)) continue
                    seen += index
                    val after = Node(node.states.run(StateTap(SCOPE, spec.state, run), start.plusSeconds(node.time), ZoneOffset.UTC), node.time)
                    if (after.states == node.states) continue
                    if (index in waiting && looks(after) != before) waiting -= index
                    followers += after
                }
                for (follower in followers) {
                    if (name(follower) in known) continue
                    if (known.size >= MAX_STATES) {
                        isComplete = false
                        break
                    }
                    known += name(follower)
                    queue.addLast(follower)
                }
            }
        }

        /** Two nodes with the same name behave the same. */
        private fun name(node: Node): String {
            val saved = node.states.scopes[SCOPE].orEmpty()
            val clock = StateClock(start.plusSeconds(node.time), ZoneOffset.UTC)
            return spec.state.filter { it.formula == null }.joinToString(";") { variable ->
                val days = if (node.time > 0) saved[variable.key]?.history.orEmpty().toSortedMap().toString() else ""
                "${node.states.value(variable, SCOPE, clock)}|${saved[variable.key]?.since != null}|$days"
            } + "#${clock.today}#${node.states.journal.isEmpty()}"
        }

        private fun resolver(node: Node, later: Long = 0) = BindingResolver(
            spec, RenderContext(start.plusSeconds(node.time + later), language = "en", zone = ZoneOffset.UTC, data = DataSnapshot(states = node.states), stateScope = SCOPE),
        )

        /** What every layer but the buttons shows; with timers also a minute later, when a running one has moved on. */
        private fun looks(node: Node): List<String> = (if (keepsTime) listOf(0L, 61L) else listOf(0L)).flatMap { later ->
            val resolver = resolver(node, later)
            spec.layers.map { look(it, resolver) }
        }

        private fun look(layer: Layer, resolver: BindingResolver): String {
            if (layer.content is LayerContent.Button) return ""
            if (layer.condition != null && !holds(layer.condition, resolver)) return "hidden"
            val values = BindingNames.own(layer.copy(condition = null)).filter { it.startsWith("state.") }.joinToString(",") { name ->
                when (val value = resolver.value(name)) {
                    is BindingResolver.Value.Number -> value.value.toString()
                    null -> "--"
                    else -> resolver.display(value)
                }
            }
            val stack = layer.content as? LayerContent.Stack ?: return values
            return values + "[" + stack.children.joinToString("|") { look(it, resolver) } + "]"
        }

        /** A condition on other data (the battery, the weather) can be true at some moment, so it hides nothing here. */
        private fun holds(condition: String, resolver: BindingResolver): Boolean {
            val names = Bindings.tokenize(condition).filterIsInstance<Bindings.Token.Binding>().map { it.name.trim() }
            return names.isEmpty() || names.any { !it.startsWith("state.") } || resolver.isSatisfied(condition)
        }

        private companion object {
            const val SCOPE = "check"
            /** A Wednesday morning in the middle of a month, so a day later is still the same week and month. */
            val start: Instant = Instant.ofEpochSecond(1_781_082_000)
        }
    }
}

/**
 * Readings an AI wrote as plain text or a fixed level although the widget keeps count (ADR-059, FrozenReadings in
 * StateCheck.swift). One label that moves must never hide another that stands still, so every text, ring, bar and check
 * mark is judged on its own.
 */
object FrozenReadings {
    private const val NUMBER = "[0-9٠-٩]+"
    private const val SEPARATOR = "[ ]*(/|من|of|out of)[ ]*"
    private const val HOLE = "\uFFFC"
    const val LEVEL_MESSAGE = "frozen progress, bind the tracker to state.<key>.progress"

    /** Why this text can't be right in a widget with these variables; null when it can. */
    fun problem(text: String, variables: List<StateVariable>): String? {
        if (variables.isEmpty()) return null
        val bindings = mutableListOf<String>()
        val shape = Bindings.tokenize(text).joinToString("") { token ->
            when (token) {
                is Bindings.Token.Literal -> token.text
                is Bindings.Token.Binding -> HOLE.also { bindings += token.name.trim() }
            }
        }
        fun finds(pattern: String) = Regex(pattern).containsMatchIn(shape)
        val hasGoal = variables.any { it.goal != null }
        if (finds(NUMBER + SEPARATOR + HOLE) || (hasGoal && finds(NUMBER + SEPARATOR + NUMBER)))
            return "frozen count and goal, bind both to state: \"{{state.<key>}} / {{state.<key>.goal}}\""
        if (finds(HOLE + SEPARATOR + NUMBER) && bindings.any { name -> variables.any { it.goal != null && name == "state.${it.key}" } })
            return "frozen goal, write {{state.<key>.goal}} so it follows an edited goal"
        if (hasGoal && finds("$NUMBER[ ]*[%٪]")) return "frozen percentage, write {{state.<key>.progress}}%"
        return null
    }

    fun isFixedLevel(value: String, variables: List<StateVariable>) = variables.any { it.goal != null } && value.trim().toDoubleOrNull() != null

    /**
     * A bare number that no button carries, while the value the buttons change is nowhere to be read; and a check mark
     * that stays although a tap turns it off. Layer index to message.
     */
    fun layers(spec: WidgetSpec): List<Pair<Int, String>> {
        val buttons = spec.layers.mapNotNull { layer ->
            (layer.content as? LayerContent.Button)?.takeIf { it.action == "state.run" }?.arg?.let(StateProgram::parse)?.let { layer.frame to it }
        }
        if (buttons.isEmpty()) return emptyList()
        val shown = BindingNames.names(spec).toSet()
        val unread = buttons.flatMap { it.second.targets }.toSortedSet().filter { key ->
            spec.state.any { it.key == key && it.kind == "number" && it.max != 1.0 } && "state.$key" !in shown
        }
        val flags = spec.state.filter { it.kind == "flag" || (it.low == 0.0 && it.high == 1.0) }.map { it.key }.toSet()
        val problems = mutableListOf<Pair<Int, String>>()
        spec.layers.forEachIndexed { index, layer ->
            if (layer.condition != null) return@forEachIndexed
            val covering = buttons.filter { covers(it.first, layer.frame) }
            if (covering.isEmpty() && unread.isNotEmpty() && texts(layer).any { Regex("^$NUMBER$").matches(it.trim()) })
                problems += index to "frozen number, bind it to {{state.${unread.first()}}}"
            if (covering.any { button -> button.second.targets.any { it in flags } } && hasFixedCheck(layer))
                problems += index to "frozen check mark: show it with \"when\": \"{{state.<key>}}\" and an empty circle with \"!{{state.<key>}}\""
        }
        return problems
    }

    private fun texts(layer: Layer): List<String> = layer.flattened.filter { it.condition == null }
        .mapNotNull { (it.content as? LayerContent.Text)?.takeIf { text -> text.spans == null } }.flatMap { it.value.allValues }

    private fun hasFixedCheck(layer: Layer): Boolean =
        layer.flattened.any { it.condition == null && (it.content as? LayerContent.Icon)?.symbol?.startsWith("checkmark") == true }

    /** The middle of [inner] lies in [outer]. */
    private fun covers(outer: Frame, inner: Frame): Boolean {
        val x = inner.x + inner.w / 2
        val y = inner.y + inner.h / 2
        return x >= outer.x && x <= outer.x + outer.w && y >= outer.y && y <= outer.y + outer.h
    }
}
