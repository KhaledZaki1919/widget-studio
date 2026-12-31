package com.khaled.widgetstudio.design

import com.khaled.widgetstudio.spec.BindingNames
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.FieldSpec
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.StateCheck
import com.khaled.widgetstudio.spec.StateMath
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.StateReading
import com.khaled.widgetstudio.spec.StateVariable
import com.khaled.widgetstudio.spec.WidgetSpec
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import java.time.Instant
import java.time.ZoneId
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * What the editor does to a widget's variables (ADR-062): where one is used, taking one out with everything that shows it,
 * and the list of rows or tiles many trackers are (add one like another, reorder them). Keys never change, so the saved
 * days stay with the right one. Twin of StateEditing.swift; both run `Fixtures/WidgetState/editing.json`.
 */
object StateEditing {
    /** A place that reads or changes a variable. */
    sealed class Use {
        data class InLayer(val family: Family, val index: Int) : Use()
        /** A calculated variable, by key. */
        data class Formula(val key: String) : Use()
    }

    /** One thing on the card: the button that changes only this variable, and what is drawn inside its frame. */
    class Block(val button: Int, val layers: List<Int>, val frame: Frame, val isPaged: Boolean) {
        val all: List<Int> get() = layers + button
    }

    // MARK: Reading

    private val stateName = Regex("state\\.([A-Za-z][A-Za-z0-9_]*)(\\..*)?")
    private fun stateKeys(names: List<String>): Set<String> = names.mapNotNull { stateName.matchEntire(it)?.groupValues?.get(1) }.toSet()
    private fun program(button: LayerContent.Button): StateProgram? = if (button.action == "state.run") button.arg?.let(StateProgram::parse) else null

    /** The variables a layer reads or changes. */
    fun keys(layer: Layer): Set<String> =
        stateKeys(BindingNames.own(layer)) + ((layer.content as? LayerContent.Button)?.let(::program)?.keys ?: emptySet())

    fun uses(key: String, spec: WidgetSpec): List<Use> =
        spec.allLayouts.flatMap { layout ->
            layout.layers.indices.filter { index -> layout.layers[index].flattened.any { key in keys(it) } }.map { Use.InLayer(layout.family, it) }
        } + spec.state.filter { variable -> variable.formula?.let(StateMath::parse)?.let { node -> StateMath.references(node).any { it.key == key } } ?: false }
            .map { Use.Formula(it.key) }

    /** What people call a variable: the name written beside its button, else that button's label, else its key. */
    fun name(key: String, design: SavedDesign, language: String): String {
        val resolver = BindingResolver(design.spec, RenderContext(now = Instant.now(), language = language, zone = ZoneId.systemDefault(), fieldValues = design.fieldValues))
        for (layout in design.spec.allLayouts) for (block in blocks(layout)[key].orEmpty()) {
            val texts = block.layers.flatMap { layout.layers[it].flattened }.mapNotNull { layer ->
                (layer.content as? LayerContent.Text)?.value?.takeIf { value -> value.allValues.any { "{{field." in it } }?.let { resolver.render(it.resolved(language)) }
            }
            texts.firstOrNull()?.takeIf { it.isNotEmpty() }?.let { return it }
            (layout.layers[block.button].content as? LayerContent.Button)?.label?.let { resolver.render(it.resolved(language)) }?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        return key
    }

    /** What a variable can show, as a binding with its title: only readings it has, and only those this kind of layer draws. */
    fun readings(variable: StateVariable, layer: String? = null): List<Pair<String, LText>> =
        Capabilities.bindings.filter { it.parametric && it.id.startsWith("state.<key>") && (layer == null || layer in it.layers) }.mapNotNull { capability ->
            val reading = capability.id.removePrefix("state.<key>").removePrefix(".")
            if (StateReading.problem(reading, variable) != null) return@mapNotNull null
            "state.${variable.key}" + (if (reading.isEmpty()) "" else ".$reading") to capability.title
        }

    /** A `state.run` button as it is drawn now, for the preview's "Try it": where (in the widget's canvas), what it runs and says. */
    data class TapArea(val index: Int, val frame: Frame, val run: String, val label: String)

    fun tapAreas(spec: WidgetSpec, context: RenderContext): List<TapArea> {
        val resolver = BindingResolver(spec, context)
        val card = spec.cardFrame
        return spec.layers.mapIndexedNotNull { index, layer ->
            val button = layer.content as? LayerContent.Button ?: return@mapIndexedNotNull null
            val run = button.arg
            if (button.action != "state.run" || run == null || !(layer.condition?.let(resolver::isSatisfied) ?: true)) return@mapIndexedNotNull null
            val frame = if (context.language == "ar" && layer.mirror == true) layer.frame.mirrored(spec.canvasWidth) else layer.frame
            TapArea(index, frame.copy(x = frame.x + card.x, y = frame.y + card.y), run, button.label?.let { resolver.render(it.resolved(context.language)) } ?: run)
        }
    }

    /** Each variable's blocks. A button that changes two variables is nobody's. */
    fun blocks(spec: WidgetSpec): Map<String, List<Block>> {
        val layers = spec.layers
        val owners = layers.indices.mapNotNull { index ->
            val key = (layers[index].content as? LayerContent.Button)?.let(::program)?.targets?.singleOrNull() ?: return@mapNotNull null
            if (layers[index].frame.w * layers[index].frame.h >= spec.canvasWidth * spec.canvasHeight * 0.7) null else index to key
        }
        val result = linkedMapOf<String, MutableList<Block>>()
        for ((button, key) in owners) {
            val frame = layers[button].frame
            // A page's rows share their cards with the other pages'.
            val shared = owners.any { it.second != key && layers[it.first].frame == frame }
            val known = keys(layers[button])
            val inside = layers.indices.filter { index ->
                val layer = layers[index]
                if (layer.content is LayerContent.Button || !contains(frame, layer.frame)) return@filter false
                val read = layer.flattened.flatMap { keys(it) }.toSet()
                known.containsAll(read) && (!shared || key in read)
            }
            result.getOrPut(key) { mutableListOf() } += Block(button, inside, frame, layers[button].condition != null)
        }
        return result
    }

    private fun contains(outer: Frame, inner: Frame) =
        inner.x >= outer.x - 1 && inner.y >= outer.y - 1 && inner.x + inner.w <= outer.x + outer.w + 1 && inner.y + inner.h <= outer.y + outer.h + 1

    // MARK: Taking one out

    /**
     * The spec without a variable: its buttons, what is drawn for it, its place in the totals, and names nothing shows any
     * more. The rows left spread over its place.
     */
    fun removing(key: String, spec: WidgetSpec): WidgetSpec {
        val gone = mutableSetOf(key)
        var variables = spec.state.filter { it.key != key }
        while (true) {
            val broken = mutableListOf<String>()
            variables = variables.map { variable ->
                val node = variable.formula?.let(StateMath::parse) ?: return@map variable
                if (StateMath.references(node).none { it.key in gone }) return@map variable
                val left = dropping(gone, node)
                if (left == null) broken += variable.key
                if (left == null) variable else variable.copy(formula = text(left))
            }
            if (broken.isEmpty()) break
            gone += broken
            variables = variables.filter { it.key !in broken }
        }
        val before = fieldsUsed(spec)
        var result = spec
        for (family in layouts(spec)) {
            var layout = spec.layout(family)
            val rows = rows(layout)
            val region = region(rows)
            val own = gone.flatMap { blocks(layout)[it].orEmpty().flatMap(Block::all) + panel(it, layout) }.toSet()
            val left = rows?.map { it.first }?.filter { it != key }
            // Tiles after the gap move up one place, so the empty one is the last.
            val place = rows?.indexOfFirst { it.first == key } ?: -1
            if (rows != null && region == null && place >= 0) {
                val moved = layout.layers.toMutableList()
                for (index in place + 1 until rows.size) {
                    val from = rows[index].second
                    val to = rows[index - 1].second.frame
                    for (layer in from.all) moved[layer] = moved[layer].let { it.copy(frame = it.frame.copy(x = it.frame.x + to.x - from.frame.x, y = it.frame.y + to.y - from.frame.y)) }
                }
                layout = layout.copy(layers = moved)
            }
            layout = layout.copy(layers = layout.layers.indices.filter { it !in own }.mapNotNull { without(gone, layout.layers[it]) })
            if (left != null && region != null && left.size == rows.size - 1 && left.isNotEmpty())
                layout = spread(left, region, region.height * 1.3, layout) ?: layout
            result = set(layout, family, result)
        }
        result = result.copy(state = variables)
        val after = fieldsUsed(result)
        return result.copy(fields = result.fields.filterNot { it.key in before && it.key !in after })
    }

    /**
     * The card a variable has to itself (a coffee panel beside a water panel), with its title and icon: the smallest shape
     * around all its buttons, unless another variable is on it too.
     */
    private fun panel(key: String, spec: WidgetSpec): List<Int> {
        val layers = spec.layers
        val own = blocks(spec)[key].orEmpty()
        if (own.size < 2) return emptyList()
        fun area(index: Int) = layers[index].frame.w * layers[index].frame.h
        val card = layers.indices.filter { index ->
            layers[index].content is LayerContent.Shape && area(index) < spec.canvasWidth * spec.canvasHeight * 0.6 && own.all { contains(layers[index].frame, it.frame) }
        }.minByOrNull(::area) ?: return emptyList()
        val inside = layers.indices.filter { contains(layers[card].frame, layers[it].frame) }
        return if (inside.any { index -> layers[index].flattened.flatMap { keys(it) }.any { it != key } }) emptyList() else inside
    }

    /** The layer without what reads [gone]: null when nothing of it is left. */
    private fun without(gone: Set<String>, layer: Layer): Layer? {
        fun hidden() = layer.condition?.let { text -> stateKeys(names(text)).any { it in gone } } ?: false
        val content = layer.content
        if (content is LayerContent.Stack) {
            if (hidden()) return null
            val children = content.children.mapNotNull { without(gone, it) }
            if (children == content.children) return layer
            if (children.all { it.content is LayerContent.Spacer }) return null
            return layer.copy(content = content.copy(children = children))
        }
        val program = (content as? LayerContent.Button)?.let(::program)
        if (content is LayerContent.Button && program != null) {
            if (hidden()) return null
            if (program.keys.none { it in gone }) return layer
            val kept = content.arg!!.split(";").map { it.trim() }.filter { command -> StateProgram.parse(command)?.keys?.none { it in gone } ?: false }
            return if (kept.isEmpty()) null else layer.copy(content = content.copy(arg = kept.joinToString("; ")))
        }
        return if (keys(layer).any { it in gone }) null else layer
    }

    private val bindingPattern = Regex("\\{\\{\\s*([^}]*?)\\s*\\}\\}")
    private fun names(text: String): List<String> = bindingPattern.findAll(text).map { it.groupValues[1] }.toList()

    private fun fieldsUsed(spec: WidgetSpec): Set<String> =
        spec.allLayouts.flatMap { it.layers }.flatMap { it.flattened }.flatMap { layer ->
            BindingNames.own(layer) + ((layer.content as? LayerContent.Button)?.label?.allValues.orEmpty().flatMap(::names))
        }.filter { it.startsWith("field.") }.map { it.removePrefix("field.") }.toSet()

    // MARK: The list

    /**
     * The variables that make the widget's list, in the order they are drawn: equal rows or tiles, one button each. Null
     * when this layout has no such list (or pages it).
     */
    fun list(spec: WidgetSpec): List<String>? = rows(spec)?.map { it.first }

    private fun rows(spec: WidgetSpec): List<Pair<String, Block>>? {
        val single = blocks(spec).filter { it.value.size == 1 && !it.value[0].isPaged }.map { it.key to it.value[0] }
        // The biggest group of equal frames.
        val rows = single.groupBy { it.second.frame.w to it.second.frame.h }.values.filter { it.size >= 2 }
            .maxWithOrNull(compareBy({ it.size }, { group -> -group.minOf { it.second.frame.y } })) ?: return null
        return rows.sortedWith(compareBy({ it.second.frame.y }, { it.second.frame.x }))
    }

    /** One column of rows: where they are, the space between them and their height. */
    private class Region(val frame: Frame, val gap: Double, val height: Double)

    private fun region(rows: List<Pair<String, Block>>?): Region? {
        val first = rows?.firstOrNull()?.second?.frame ?: return null
        val last = rows.last().second.frame
        if (rows.any { it.second.frame.x != first.x }) return null
        val gap = if (rows.size > 1) rows[1].second.frame.y - first.y - first.h else 8.0
        return Region(Frame(first.x, first.y, first.w, last.y + last.h - first.y), max(gap, 2.0), first.h)
    }

    /** Two neighbors in the list change places in every size that lists both. */
    fun swapping(first: String, second: String, spec: WidgetSpec): WidgetSpec {
        var result = spec
        for (family in layouts(spec)) {
            val layout = spec.layout(family)
            val rows = rows(layout) ?: continue
            val a = rows.firstOrNull { it.first == first }?.second ?: continue
            val b = rows.firstOrNull { it.first == second }?.second ?: continue
            val dx = b.frame.x - a.frame.x
            val dy = b.frame.y - a.frame.y
            val moved = layout.layers.mapIndexed { index, layer ->
                when (index) {
                    in a.all -> layer.copy(frame = layer.frame.copy(x = layer.frame.x + dx, y = layer.frame.y + dy))
                    in b.all -> layer.copy(frame = layer.frame.copy(x = layer.frame.x - dx, y = layer.frame.y - dy))
                    else -> layer
                }
            }
            result = set(layout.copy(layers = moved), family, result)
        }
        return result
    }

    /** [field] holds the new one's name; [full] are sizes with no room for one more (they still count it). */
    data class Addition(val spec: WidgetSpec, val key: String, val field: String?, val full: List<Family>)

    /** The smallest row a finger still hits. */
    private const val SHORTEST = 44.0

    /**
     * One more thing like [key]: its own variable, name and row, counted in the same totals. Null when no size has room.
     * [returning]: a variable that was taken out comes back as itself, with its own key.
     */
    fun adding(key: String, name: LText, spec: WidgetSpec, returning: StateVariable? = null): Addition? {
        val model = returning ?: spec.state.firstOrNull { it.key == key } ?: return null
        if (spec.state.size >= StateCheck.MAX_VARIABLES) return null
        val new = returning?.key ?: newKey(key, spec)
        if (spec.state.any { it.key == new }) return null
        val state = spec.state.map { item -> item.formula?.let(StateMath::parse)?.let { item.copy(formula = text(addingTo(new, key, it))) } ?: item }.toMutableList()
        state.add(state.indexOfLast { it.formula == null && it.kind == model.kind && it.reset == model.reset } + 1, model.copy(key = new))
        var result = spec.copy(state = state)
        val names = linkedMapOf<String, String>()
        val full = mutableListOf<Family>()
        for (family in layouts(spec)) {
            val layout = spec.layout(family)
            val rows = rows(layout)
            val row = rows?.firstOrNull { it.first == key }?.second
            val region = region(rows)
            val count = (rows?.size ?: 0) + 1
            if (rows == null || row == null || region == null || (region.frame.h - region.gap * (count - 1)) / count < SHORTEST) { full += family; continue }
            for (index in row.layers) for (field in layout.layers[index].flattened.flatMap(BindingNames::own)) {
                if (field in names || !field.startsWith("field.")) continue
                if (spec.fields.any { it.key == field.removePrefix("field.") && it.type == "text" }) names[field] = "field.${new}Name" + if (names.isEmpty()) "" else "${names.size + 1}"
            }
            // Beside the canvas until every row has its place, so it never counts as part of the row it was made from.
            val copies = row.all.map { copyOf(layout.layers[it], key, new, names).let { layer -> layer.copy(frame = layer.frame.copy(y = layer.frame.y + 10_000)) } }
            val at = layout.layers.indexOfFirst { it.content is LayerContent.Button }.let { if (it < 0) layout.layers.size else it }
            val layers = layout.layers.take(at) + copies.dropLast(1) + layout.layers.drop(at) + copies.last()
            val placed = if (layers.count { it.content !is LayerContent.Button } > SpecValidator.MAX_LAYERS) null
                else spread(rows.map { it.first } + new, region, region.height, layout.copy(layers = layers))
            if (placed == null) { full += family; continue }
            result = set(placed, family, result)
        }
        if (full.size == layouts(spec).size) return null
        val fields = names.entries.sortedBy { it.value }.mapIndexedNotNull { index, (from, to) ->
            val old = spec.fields.firstOrNull { it.key == from.removePrefix("field.") } ?: return@mapIndexedNotNull null
            FieldSpec(to.removePrefix("field."), "text", if (index == 0) name else old.label, if (index == 0) name else old.default)
        }
        return Addition(result.copy(fields = result.fields + fields), new, if (names.isEmpty()) null else "${new}Name", full)
    }

    /** `walk2`, `walk3`… : a key nobody has, also not a name field's. */
    fun newKey(key: String, spec: WidgetSpec): String {
        val base = key.trimEnd { it.isDigit() }
        var number = 2
        while (spec.state.any { it.key == "$base$number" } || spec.fields.any { it.key == "$base${number}Name" }) number += 1
        return "$base$number"
    }

    // MARK: Out and back

    /** The design without a variable; it can come back with its days ([restoring]). */
    fun shelving(key: String, design: SavedDesign): SavedDesign {
        val variable = design.spec.state.firstOrNull { it.key == key } ?: return design
        val spec = removing(key, design.spec)
        val shelf = if (variable.formula != null) design.shelf
            else design.shelf.filter { it.variable.key != key } + ShelvedVariable(variable, LText.Localized(name(key, design, "en"), name(key, design, "ar")))
        val gone = design.spec.fields.map { it.key }.toSet() - spec.fields.map { it.key }.toSet()
        return design.copy(spec = spec, shelf = shelf, fieldValues = design.fieldValues - gone)
    }

    /**
     * Puts a shelved variable back: as a row beside the others when the widget is a list with room, else as a variable to
     * place by hand. Null when its key is taken or there are too many.
     */
    fun restoring(key: String, design: SavedDesign): SavedDesign? {
        val shelved = design.shelf.firstOrNull { it.variable.key == key } ?: return null
        val spec = design.spec
        if (spec.state.any { it.key == key } || spec.state.size >= StateCheck.MAX_VARIABLES) return null
        val neighbor = layouts(spec).flatMap { list(spec.layout(it)).orEmpty() }.firstOrNull { other -> spec.state.any { it.key == other && it.kind == shelved.variable.kind } }
        val next = neighbor?.let { adding(it, shelved.name, spec, shelved.variable) }?.spec ?: spec.copy(state = spec.state + shelved.variable)
        return design.copy(spec = next, shelf = design.shelf.filter { it.variable.key != key })
    }

    private fun copyOf(layer: Layer, old: String, new: String, fields: Map<String, String>): Layer {
        var text = SpecWriter.layer(layer, child = false).toString().replace(Regex("state\\.$old(?=[.}\\s])"), "state.$new")
        for ((before, after) in fields) text = text.replace(Regex(Regex.escape(before) + "(?=[}\\s])"), after)
        val copy = SpecParser.layer(Json.parseToJsonElement(text).jsonObject, child = false)
        val button = copy.content as? LayerContent.Button ?: return copy
        return copy.copy(content = button.copy(arg = button.arg?.replace(Regex("(?<![A-Za-z0-9_.])$old(?![A-Za-z0-9_])"), new)))
    }

    /**
     * Puts the rows of [keys] one under the other over the region, evenly, each at most [tallest] high. What is in a row keeps
     * its place across, and stays centered or fills it as before. Null when a row is missing.
     */
    private fun spread(keys: List<String>, region: Region, tallest: Double, spec: WidgetSpec): WidgetSpec? {
        val all = blocks(spec)
        val layers = spec.layers.toMutableList()
        val height = min(floor((region.frame.h - region.gap * (keys.size - 1)) / keys.size), tallest)
        for ((position, key) in keys.withIndex()) {
            val block = all[key]?.firstOrNull() ?: return null
            val top = region.frame.y + position * (height + region.gap)
            for (index in block.all) {
                val old = layers[index].frame
                val share = old.h / block.frame.h
                // Something as high as the row stays so; a mark or a line of text keeps its own height.
                val new = if (share > 0.7) rounded(height * share) else min(old.h, height)
                val middle = (old.y + old.h / 2 - block.frame.y) / block.frame.h
                layers[index] = layers[index].copy(frame = old.copy(y = rounded(min(max(top + middle * height - new / 2, top), top + height - new)), h = new))
            }
        }
        return spec.copy(layers = layers)
    }

    private fun rounded(value: Double) = floor(value + 0.5)
    private fun layouts(spec: WidgetSpec): List<Family> = if (spec.family.isLockScreen) listOf(spec.family) else spec.layoutFamilies
    private fun set(layout: WidgetSpec, family: Family, spec: WidgetSpec): WidgetSpec =
        if (family == spec.family) spec.copy(layers = layout.layers) else spec.withLayout(layout, family)

    // MARK: Commands to pick from

    /** The taps that make sense for a variable, as commands. */
    fun commands(variable: StateVariable): List<String> {
        if (variable.formula != null) return emptyList()
        val key = variable.key
        return when (variable.kind) {
            "flag" -> listOf("toggle $key")
            "choice" -> listOf("next $key", "previous $key")
            "timer" -> listOf("toggle $key", "reset $key")
            "date" -> listOf("$key = now", "reset $key")
            else -> listOf("$key += 1", "$key -= 1", "$key += 5", "reset $key")
        }
    }

    /** A new variable of a kind, with the everyday values. */
    fun make(kind: String, spec: WidgetSpec): StateVariable {
        val base = mapOf("flag" to "done", "choice" to "choice", "timer" to "timer", "date" to "moment")[kind] ?: "count"
        val key = if (spec.state.any { it.key == base }) newKey(base, spec) else base
        return when (kind) {
            "flag" -> StateVariable(key, reset = "daily", type = "flag")
            "choice" -> StateVariable(key, type = "choice", options = listOf(LText.Localized("One", "الأول"), LText.Localized("Two", "الثاني")))
            "timer" -> StateVariable(key, goal = 1500.0, type = "timer")
            "date" -> StateVariable(key, type = "date")
            else -> StateVariable(key, min = 0.0, max = 20.0, reset = "daily", goal = 8.0)
        }
    }

    // MARK: Formulas

    /** Operations that take any number of things, so one can leave or join. */
    private val lists = setOf("sum", "avg", "min", "max", "left", "count", "and", "or")

    /** A formula as it is written. */
    fun text(node: StateMath.Node, isRoot: Boolean = true): String = when (node) {
        is StateMath.Node.Number -> if (node.value == Math.rint(node.value)) node.value.toLong().toString() else node.value.toString()
        is StateMath.Node.Reference -> if (node.reading.isEmpty()) node.key else "${node.key}.${node.reading}"
        is StateMath.Node.Call -> (listOf(node.name) + node.arguments.map { text(it, isRoot = false) }).joinToString(" ").let { if (isRoot) it else "($it)" }
    }

    /** "done out of how many": the number follows the list. */
    private fun share(node: StateMath.Node.Call): StateMath.Node.Call? =
        (node.arguments.firstOrNull() as? StateMath.Node.Call)?.takeIf {
            node.name == "div" && node.arguments.size == 2 && it.name in lists && node.arguments[1] == StateMath.Node.Number(it.arguments.size.toDouble())
        }

    /** The formula without these variables; null when it can't be calculated without them. */
    private fun dropping(gone: Set<String>, node: StateMath.Node): StateMath.Node? = when (node) {
        is StateMath.Node.Number -> node
        is StateMath.Node.Reference -> node.takeIf { it.key !in gone }
        is StateMath.Node.Call -> share(node)?.let { list ->
            (dropping(gone, list) as? StateMath.Node.Call)?.let { StateMath.Node.Call(node.name, listOf(it, StateMath.Node.Number(it.arguments.size.toDouble()))) }
        } ?: run {
            val kept = node.arguments.mapNotNull { dropping(gone, it) }
            when {
                kept.size == node.arguments.size -> StateMath.Node.Call(node.name, kept)
                node.name !in lists || kept.size !in StateMath.operations.getValue(node.name) || kept.all { StateMath.references(it).isEmpty() } -> null
                else -> StateMath.Node.Call(node.name, kept)
            }
        }
    }

    /** The formula with [new] in every list that has [key]. */
    private fun addingTo(new: String, key: String, node: StateMath.Node): StateMath.Node {
        if (node !is StateMath.Node.Call) return node
        share(node)?.let { list ->
            val grown = addingTo(new, key, list) as StateMath.Node.Call
            return StateMath.Node.Call(node.name, listOf(grown, StateMath.Node.Number(grown.arguments.size.toDouble())))
        }
        val arguments = node.arguments.map { addingTo(new, key, it) }
        val joins = node.name in lists && StateMath.Node.Reference(key, "") in node.arguments && arguments.size < 24
        return StateMath.Node.Call(node.name, if (joins) arguments + StateMath.Node.Reference(new, "") else arguments)
    }
}
