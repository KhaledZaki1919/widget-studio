package com.khaled.widgetstudio.design

import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.WidgetStates
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.time.Instant
import java.time.ZoneId

/**
 * One button of a saved design, offered outside its widget: on Android as a Quick Settings tile (ADR-063, QuickAction.swift).
 * It names the design and the command; the values, the limits and the store are the widget's own, so a press here and a
 * press there count together.
 */
data class QuickAction(val designId: String, val run: String, val title: LText, val design: String) {
    val id: String get() = "$designId|$run"

    fun toJson(): String = JsonObject(mapOf("designID" to JsonPrimitive(designId), "run" to JsonPrimitive(run), "en" to JsonPrimitive(title.resolved("en")),
        "ar" to JsonPrimitive(title.resolved("ar")), "design" to JsonPrimitive(design))).toString()

    companion object {
        fun parse(text: String?): QuickAction? = runCatching {
            val o = Json.parseToJsonElement(text!!).jsonObject
            fun get(key: String) = o.getValue(key).jsonPrimitive.content
            QuickAction(get("designID"), get("run"), LText.Localized(get("en"), get("ar")), get("design"))
        }.getOrNull()
    }
}

/** What the tile shows now: [value] is "3 / 8", "5:00", a chosen name, or empty for a simple check; [isOn] is done, or running. */
data class QuickActionStatus(val title: String, val value: String, val isOn: Boolean)

object QuickActions {
    /** Every button that can be offered, once each, by design. */
    fun all(designs: List<SavedDesign>): List<QuickAction> = designs.flatMap { design ->
        design.spec.allLayouts.flatMap { it.layers }.mapNotNull { layer ->
            val button = layer.content as? LayerContent.Button ?: return@mapNotNull null
            val run = button.arg?.takeIf { button.action == "state.run" } ?: return@mapNotNull null
            val program = StateProgram.parse(run) ?: return@mapNotNull null
            if (turnsPages(program, design)) return@mapNotNull null
            fun text(language: String) = button.label?.let {
                BindingResolver(design.spec, RenderContext(now = Instant.now(), language = language, zone = ZoneId.systemDefault(), fieldValues = design.fieldValues)).render(it.resolved(language))
            } ?: run
            QuickAction(design.id, run, LText.Localized(text("en"), text("ar")), design.name)
        }.distinctBy { it.run }
    }

    /** Paging a widget means nothing away from it. */
    private fun turnsPages(program: StateProgram, design: SavedDesign): Boolean = program.targets.isNotEmpty() && program.targets.all { key ->
        design.spec.state.firstOrNull { it.key == key }?.kind == "choice" && design.spec.allLayouts.flatMap { it.layers }.any { layer ->
            layer.content is LayerContent.Button && layer.condition?.contains(Regex("\\{\\{\\s*state\\.$key\\s*\\}\\}")) == true
        }
    }

    /** The design may have been edited since: the button must still be there. */
    private fun design(action: QuickAction, designs: List<SavedDesign>): SavedDesign? = designs.firstOrNull { design ->
        design.id == action.designId && design.spec.allLayouts.flatMap { it.layers }.any { (it.content as? LayerContent.Button)?.let { b -> b.action == "state.run" && b.arg == action.run } ?: false }
    }

    /** The tap to run, with the design's variables as they are now; null when the design or its button is gone. */
    fun tap(action: QuickAction, designs: List<SavedDesign>): StateTap? = design(action, designs)?.let { StateTap(it.stateScope, it.spec.state, action.run) }

    /** What the tile shows; null when the design or its button is gone. */
    fun status(action: QuickAction, designs: List<SavedDesign>, states: WidgetStates, language: String, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): QuickActionStatus? {
        val design = design(action, designs) ?: return null
        val program = StateProgram.parse(action.run) ?: return null
        val title = action.title.resolved(language)
        val variable = design.spec.state.firstOrNull { it.key in program.targets && it.formula == null } ?: return QuickActionStatus(title, "", false)
        val resolver = BindingResolver(design.spec, RenderContext(now = now, language = language, zone = zone, data = DataSnapshot(states = states), stateScope = design.stateScope))
        val name = "{{state.${variable.key}"
        return when (variable.kind) {
            "flag" -> QuickActionStatus(title, "", resolver.number("$name}}") == 1.0)
            "choice" -> QuickActionStatus(title, resolver.render("$name.label}}"), false)
            "timer" -> QuickActionStatus(title, resolver.render("$name.time}}"), resolver.number("$name.running}}") == 1.0)
            "date" -> QuickActionStatus(title, "", false)
            else -> QuickActionStatus(title, resolver.render(if (variable.target == null) "$name}}" else "$name}} / $name.goal}}"), (resolver.number("$name.progress}}") ?: 0.0) >= 1)
        }
    }
}
