package com.khaled.widgetstudio.ai

import kotlinx.serialization.json.*

/** The rule comes from bundled assets. An import can only supply scalar slot contents. */
internal object TrackerMigration {
    fun convert(input: JsonObject, rules: String): JsonObject {
        val table = Json.parseToJsonElement(rules).jsonArray
        val settings = input["settings"] as? JsonObject
        val habits = (settings?.get("habits") as? JsonObject)?.get("default") as? JsonArray
        require(habits != null && habits.size in 1..table.size) { "settings.habits.default" }
        val rule = table[habits.size - 1].jsonObject
        val slots = mutableMapOf<String, JsonElement>()
        match(rule.getValue("input"), input, "$", slots)
        return fill(rule.getValue("output"), slots).jsonObject
    }

    private fun match(pattern: JsonElement, data: JsonElement, path: String, slots: MutableMap<String, JsonElement>) {
        when {
            pattern is JsonObject && "slot" in pattern -> {
                require(data is JsonPrimitive && data !is JsonNull) { path }
                val kind = pattern.getValue("kind").jsonPrimitive.content
                if (kind == "number") {
                    require(!data.isString && data.doubleOrNull?.let { it in 0.0..1e9 } == true) { path }
                } else {
                    val limit = if (kind == "title") 60 else 100
                    require(data.isString && data.content.isNotBlank() && data.content.toByteArray().size <= limit && "{{" !in data.content) { path }
                }
                slots[pattern.getValue("slot").jsonPrimitive.content] = data
            }
            pattern is JsonObject && data is JsonObject -> {
                val differences = (pattern.keys - data.keys) + (data.keys - pattern.keys)
                require(differences.isEmpty()) { "$path.${differences.minOrNull()}" }
                for (key in pattern.keys.sorted()) match(pattern.getValue(key), data.getValue(key), "$path.$key", slots)
            }
            pattern is JsonArray && data is JsonArray -> {
                require(pattern.size == data.size) { path }
                for (i in pattern.indices) match(pattern[i], data[i], "$path[$i]", slots)
            }
            else -> require(pattern == data) { path }
        }
    }

    private fun fill(value: JsonElement, slots: Map<String, JsonElement>): JsonElement = when (value) {
        is JsonObject -> value["slot"]?.let { slots.getValue(it.jsonPrimitive.content) }
            ?: JsonObject(value.mapValues { fill(it.value, slots) })
        is JsonArray -> JsonArray(value.map { fill(it, slots) })
        else -> value
    }
}
