package com.khaled.widgetstudio.design

import android.content.Context
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.Theme
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** ADR-032: a color palette for a whole design (palettes.json, Palettes.swift). */
data class Palette(val id: String, val name: LText, val theme: Theme, val colors: Map<String, String>) {
    companion object {
        fun parse(text: String): List<Palette> = Json.parseToJsonElement(text).jsonObject["palettes"]?.jsonArray.orEmpty().map { element ->
            val o = element.jsonObject
            val name = o["name"]!!.jsonObject
            Palette(
                id = o["id"]!!.jsonPrimitive.content,
                name = LText.Localized(name["en"]!!.jsonPrimitive.content, name["ar"]!!.jsonPrimitive.content),
                theme = if (o["theme"]?.jsonPrimitive?.content == "light") Theme.LIGHT else Theme.DARK,
                colors = o["colors"]!!.jsonObject.mapValues { it.value.jsonPrimitive.content },
            )
        }

        fun load(context: Context): List<Palette> =
            runCatching { parse(context.assets.open("spec/palettes.json").bufferedReader().readText()) }.getOrDefault(emptyList())
    }
}
