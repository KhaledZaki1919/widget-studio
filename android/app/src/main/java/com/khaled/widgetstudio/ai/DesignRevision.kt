package com.khaled.widgetstudio.ai

import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.SpecTokens
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.StateVariable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * A saved design changed by the user's words (ADR-061). It is a proposal: the editor shows it beside the design, says what
 * changed and what would be lost, and nothing is saved before the user accepts. Twin of DesignRevision.swift.
 */
data class DesignRevision(
    /** The proposal: the same design, with the same id, photo and history. */
    val design: SavedDesign,
    /** What the model says it changed, in the user's language. */
    val changes: List<String>,
    /** Variables whose saved days would no longer show: removed, or counting something else now. */
    val lost: List<String>,
    /** Sizes the reply left out; they stay as they were. */
    val kept: List<Family>,
    val model: String,
) {
    companion object {
        /** Keys of [old] whose history [new] can't show any more: gone, of another type, or starting over at another time. */
        fun lost(old: List<StateVariable>, new: List<StateVariable>): List<String> = old.filter { it.formula == null }.filter { before ->
            val after = new.firstOrNull { it.key == before.key } ?: return@filter true
            after.formula != null || after.kind != before.kind || after.reset != before.reset
        }.map { it.key }

        /** The design as the model sees it: its texts as the user sees them, but no links, contacts, places or history. */
        fun written(design: SavedDesign): JsonObject {
            val spec = design.spec.copy(
                theme = design.effectiveTheme,
                fields = design.spec.fields.map { field ->
                    when (field.type) {
                        "text", "number" -> field.copy(default = design.fieldValues[field.key] ?: field.default)
                        "url" -> field.copy(default = null)
                        else -> field
                    }
                },
            )
            val palette = listOf("bg", "fg", "accent").mapNotNull { token -> SpecTokens.hex(token, design.effectiveTheme)?.let { token to it } }.toMap() + design.colors
            val hidden = setOf("schemaVersion", "id", "category", "refresh")
            return JsonObject(SpecWriter.write(spec).filterKeys { it !in hidden } + ("specVersion" to JsonPrimitive(2)) +
                ("palette" to JsonObject(palette.mapValues { JsonPrimitive(it.value) })))
        }

        /**
         * [design] with a reply as its content. Everything the reply can't know stays: id, name, photo, values of fields it
         * didn't touch, and the sizes it left out.
         */
        fun of(design: SavedDesign, reply: AIWidgetParser.Parsed, changes: List<String>, model: String): DesignRevision {
            val old = design.spec
            val values = design.fieldValues.toMutableMap()
            val fields = reply.spec.fields.map { wrote ->
                val field = old.fields.firstOrNull { it.key == wrote.key } ?: return@map wrote
                if (field.type == "text" || field.type == "number") {
                    wrote.default?.takeIf { it != (design.fieldValues[field.key] ?: field.default) }?.let { values[field.key] = it }
                }
                field
            }
            var spec = reply.spec.copy(id = old.id, name = old.name, category = old.category, fields = fields)
            val kept = mutableListOf<Family>()
            for (family in old.layoutFamilies) if (!spec.hasLayout(family)) {
                val candidate = spec.withLayout(old.layout(family), family)
                // A size that shows something the change removed can't stay.
                if (SpecValidator(ai = false).validate(candidate).isNotEmpty()) continue
                spec = candidate
                kept += family
            }
            val next = design.copy(spec = spec, colors = design.colors + reply.colors, fieldValues = values.filterKeys { key -> spec.fields.any { it.key == key } })
            return DesignRevision(next, changes, lost(old.state, spec.state), kept, model)
        }
    }
}
