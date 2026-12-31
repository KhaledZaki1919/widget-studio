package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.ai.ReferenceFormat
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.Capabilities
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** The version 1 format (ADR-060), with the files iOS runs (ReferenceFormatTests.swift). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ReferenceFormatTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private fun json(file: String) = Json.parseToJsonElement(File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/$file").readText())

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun edited(value: JsonElement?, path: List<JsonElement>, new: JsonElement): JsonElement {
        val step = path.firstOrNull()?.jsonPrimitive ?: return new
        val rest = path.drop(1)
        return when (value) {
            is JsonArray -> JsonArray(value.mapIndexed { index, item -> if (index == step.int) edited(item, rest, new) else item })
            is JsonObject -> JsonObject(value + (step.content to edited(value[step.content], rest, new)))
            else -> edited(JsonObject(emptyMap()), path, new)
        }
    }

    /** 8 and 8.0 are one number. */
    private fun plain(value: JsonElement): Any? = when (value) {
        is JsonObject -> value.mapValues { plain(it.value) }
        is JsonArray -> value.map(::plain)
        is JsonNull -> null
        is JsonPrimitive -> if (value.isString) value.content else value.doubleOrNull ?: value.content
    }

    @Test
    fun theExampleBecomesTheSameWidgetOnBothPlatforms() {
        assertEquals(plain(json("converted.json")), plain(ReferenceFormat.convert(json("reference.json").jsonObject)))
    }

    @Test
    fun editsImportOrNameTheirProblem() {
        for (item in json("reference-cases.json").jsonArray.map { it.jsonObject }) {
            val name = item.getValue("name").jsonPrimitive.content
            val source = item.getValue("set").jsonArray.fold(json("reference.json")) { value, edit -> edited(value, edit.jsonArray[0].jsonArray, edit.jsonArray[1]) }
            val result = runCatching { ExternalAI.importWidget(source.toString()) }
            assertEquals("$name: ${result.exceptionOrNull()?.message}", item["ok"]?.jsonPrimitive?.boolean == true, result.isSuccess)
            result.getOrNull()?.let { assertTrue(name, it.spec.state.isNotEmpty()) }
            item["error"]?.jsonPrimitive?.content?.let { path -> assertTrue("$name: ${result.exceptionOrNull()?.message}", result.exceptionOrNull()?.message.orEmpty().startsWith("$path:")) }
        }
    }
}
