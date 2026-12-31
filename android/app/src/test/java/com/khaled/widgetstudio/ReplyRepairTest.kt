package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.AIReplyRepair
import com.khaled.widgetstudio.ai.AISignFix
import com.khaled.widgetstudio.ai.AIStackRepair
import com.khaled.widgetstudio.ai.AIValidationError
import com.khaled.widgetstudio.ai.AIWidgetParser
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.ai.GenerationMode
import com.khaled.widgetstudio.ai.GenerationOptions
import com.khaled.widgetstudio.ai.TrackerRequest
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.StateCheck
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** What real models get wrong and what becomes of it (ADR-065, ADR-066), with the same files as ReplyRepairTests.swift. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ReplyRepairTest {
    private val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState")
    private val demo = "عايز أتابع شرب المياه والمشي والقراية والنوم بدري، وكل يوم أعرف فاضلي كام وآخر ست أيام"

    @Before
    fun load() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun file(name: String) = Json.parseToJsonElement(File(folder, name).readText())

    @Test
    fun calculationsBecomeVariables() {
        val cases = file("stack-repair.json").jsonObject.getValue("calculations").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 6)
        for (item in cases) assertEquals(item.getValue("name").jsonPrimitive.content, item.getValue("out"), AIReplyRepair.calculations(item.getValue("in").jsonObject))
    }

    @Test
    fun aLayersOwnFieldsAreItsFrame() {
        val cases = file("stack-repair.json").jsonObject.getValue("frames").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 4)
        for (item in cases) {
            val name = item.getValue("name").jsonPrimitive.content
            val expected = item["error"]?.jsonArray?.map { it.jsonPrimitive.content }.orEmpty()
            val read = runCatching { AIWidgetParser.placed(AIWidgetParser.cleanedLayers(item.getValue("in"))) }
            if (expected.isEmpty()) assertEquals(name, item.getValue("out"), read.getOrThrow())
            else assertTrue("$name: $read", read.exceptionOrNull() is AIValidationError && expected.all { it in read.exceptionOrNull()?.message.orEmpty() })
        }
    }

    /** The seventh live run: the plus was drawn inside a stack and its button stood beside it. */
    @Test
    fun aButtonStandsOverItsSign() {
        val cases = file("sign-places.json").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 7)
        val water = AIWidgetParser.parseWidget(File(folder, "designs/water.json").readText(), GenerationOptions(), "t", enforceLayout = false).spec
        for (item in cases) {
            val name = item.getValue("name").jsonPrimitive.content
            val spec = water.copy(family = Family.ofOrNull(item.getValue("family").jsonPrimitive.content)!!, layers = item.getValue("layers").jsonArray.map { SpecParser.layer(it.jsonObject, child = false) })
            val fixed = TrackerRequest.signed(spec)
            assertEquals(name, item.getValue("buttons").jsonArray.map { frame -> frame.jsonArray.map { it.jsonPrimitive.double } },
                fixed.layers.filter { it.content is LayerContent.Button }.map { listOf(it.frame.x, it.frame.y, it.frame.w, it.frame.h) })
            assertEquals(name, item.getValue("misplaced").jsonPrimitive.int, AISignFix.misplaced(fixed).size)
            assertEquals("$name again", fixed, TrackerRequest.signed(fixed))
            item["rows"]?.jsonArray?.map { row -> row.jsonArray.map { it.jsonPrimitive.double } }?.let { rows ->
                assertEquals(name, rows, fixed.layers.filter { it.content is LayerContent.Stack }.map { listOf(it.frame.x, it.frame.y, it.frame.w, it.frame.h) })
            }
            item["icons"]?.jsonArray?.map { it.jsonPrimitive.content }?.let { icons ->
                assertEquals(name, icons, fixed.layers.flatMap { it.flattened }.mapNotNull { it.content as? LayerContent.Icon }.map { "${it.symbol} ${it.color}" })
            }
        }
    }

    @Test
    fun namesBelongToAChoice() {
        for (item in file("stack-repair.json").jsonObject.getValue("variables").jsonArray.map { it.jsonObject })
            assertEquals(item.getValue("name").jsonPrimitive.content, item.getValue("out"), AIStackRepair.variables(item.getValue("in")))
    }

    @Test
    fun commonWordsGetTheirArabic() {
        val cases = file("stack-repair.json").jsonObject.getValue("words").jsonArray.map { it.jsonArray }
        assertTrue(cases.size >= 10)
        for (pair in cases) assertEquals(pair[0].jsonPrimitive.content, pair[1].jsonPrimitive.contentOrNull, AIReplyRepair.arabic(pair[0].jsonPrimitive.content))
    }

    @Test
    fun theFirstAnswerIsAskedForWhatIsMissing() {
        val cases = file("tracker-requests.json").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 7)
        for (item in cases) {
            val name = item.getValue("name").jsonPrimitive.content
            val expected = item.getValue("problems").jsonArray.map { it.jsonPrimitive.content }
            var text = File(folder, "designs/${item.getValue("design").jsonPrimitive.content}.json").readText()
            item["replace"]?.jsonArray?.map { it.jsonPrimitive.content }?.let { (from, to) ->
                assertTrue(name, from in text)
                text = text.replace(from, to)
            }
            val spec = AIWidgetParser.parseWidget(text, GenerationOptions(), "t", enforceLayout = false).spec
            val problems = TrackerRequest.problems(spec, item.getValue("words").jsonPrimitive.content)
            assertTrue("$name: $problems", problems.size == expected.size && problems.zip(expected).all { (problem, part) -> part in problem })
        }
    }

    /** First answers of `gemini-3.5-flash-lite` to the owner's words; the two made from the image were refused before. */
    @Test
    fun realFirstAnswersWork() {
        val cases = listOf(Triple("image-ar-1", GenerationMode.RECREATE, "large"), Triple("image-ar-2", GenerationMode.RECREATE, "large"),
            Triple("image-ar-3", GenerationMode.RECREATE, "large"), Triple("image-ar-4", GenerationMode.RECREATE, "large"), Triple("words-ar-2", GenerationMode.DESCRIBE, "large"),
            Triple("image-ar-5", GenerationMode.RECREATE, "large"), Triple("words-ar-3", GenerationMode.DESCRIBE, "large"), Triple("words-ar-4", GenerationMode.DESCRIBE, "large"), Triple("words-ar-5", GenerationMode.DESCRIBE, "large"), Triple("words-ar-6", GenerationMode.DESCRIBE, "large"), Triple("words-ar-7", GenerationMode.DESCRIBE, "large"), Triple("words-en-2", GenerationMode.DESCRIBE, "medium"), Triple("words-en-3", GenerationMode.DESCRIBE, "medium"), Triple("words-en-4", GenerationMode.DESCRIBE, "medium"), Triple("image-ar-6", GenerationMode.RECREATE, "large"),
            Triple("words-ar", GenerationMode.DESCRIBE, "large"), Triple("words-en", GenerationMode.DESCRIBE, "medium"))
        for ((name, mode, size) in cases) {
            val spec = AIWidgetParser.parseWidget(File(folder, "replies/$name.json").readText(), GenerationOptions(mode = mode, size = size), "t", enforceLayout = false).spec
            assertEquals(name, emptyList<Any>(), StateCheck.deadButtons(spec))
            assertTrue(name, TrackerRequest.problems(spec, demo).none { "how many are left" in it || "last days" in it })
            if (name == "words-ar-4" || name == "words-en-3") assertTrue(name, TrackerRequest.problems(spec, demo).none { "nothing drawn" in it })
            assertEquals(name, emptyList<Any>(), AISignFix.misplaced(spec))
            // Layers without a place of their own stood on each other in the corner of a live answer.
            assertTrue(name, spec.layers.filter { it.content !is LayerContent.Button }.groupBy { it.frame.x to it.frame.y }.values.all { it.size <= 3 })
            for (layer in spec.layers.flatMap { it.flattened }) {
                val text = layer.content as? LayerContent.Text ?: continue
                assertNull(name, text.path)
                val arabic = text.value.resolved("ar").replace(Regex("\\{\\{[^}]*\\}\\}"), "")
                assertTrue("$name: $arabic", arabic.none { it.code < 128 && it.isLetter() })
            }
            if (mode == GenerationMode.DESCRIBE) assertTrue(name, spec.layers.all { it.mirror == true })
        }
    }

    /** The first real reply had turned its rows already: naming the side must not turn them back. */
    @Test
    fun aLayoutAlreadyTurnedStays() {
        val reply = File(folder, "replies/image-ar-1.json").readText()
        val named = ExternalAI.importWidget(reply.replace("{\"specVersion\": 2,", "{\"specVersion\": 2, \"imageDirection\": \"rtl\",")).spec
        assertEquals(ExternalAI.importWidget(reply).spec.layers.map { it.frame }, named.layers.map { it.frame })
        assertTrue(named.layers.all { it.mirror == true })
    }

    /** A row copied from an Arabic image is the Arabic side of the widget; English gets it turned around. */
    @Test
    fun anArabicImageIsTurnedAround() {
        val reply = """{"specVersion": 2, "inventory": [], "wiring": [], "name": {"en": "Walk", "ar": "المشي"}, "family": "medium", "theme": "dark", "imageDirection": "rtl",
            "card": {"shape": "roundedRect"}, "palette": {"bg": "#10231A", "fg": "#F1F6FB", "accent": "#7DDC9A"}, "background": {"type": "solid", "color": "@bg"},
            "fields": [], "layers": [
             {"type": "ring", "progress": "{{battery.level}}", "color": "@accent", "trackColor": "@dim", "lineWidth": 5, "frame": {"x": 14, "y": 14, "w": 44, "h": 44}},
             {"type": "stack", "axis": "horizontal", "frame": {"x": 14, "y": 80, "w": 300, "h": 50}, "children": [
               {"type": "text", "value": "{{battery.level}}%", "font": {"family": "system", "size": 16}, "color": "@fg", "maxLines": 1},
               {"type": "spacer"},
               {"type": "stack", "axis": "vertical", "alignItems": "end", "children": [
                 {"type": "text", "value": {"en": "Battery", "ar": "البطارية"}, "font": {"family": "system", "size": 16}, "color": "@fg", "align": "trailing", "maxLines": 1}]}]}]}"""
        val spec = ExternalAI.importWidget(reply).spec
        assertTrue(spec.layers.all { it.mirror == true })
        assertEquals(listOf(306.0, 50.0), spec.layers.map { it.frame.x })
        val row = (spec.layers[1].content as LayerContent.Stack).children
        assertTrue(row[0].content is LayerContent.Stack && row[1].content is LayerContent.Spacer && row[2].content is LayerContent.Text)
        val column = row[0].content as LayerContent.Stack
        assertEquals("start", column.alignItems ?: "start")
        assertEquals("leading", (column.children[0].content as LayerContent.Text).align)
        assertEquals(14.0, ExternalAI.importWidget(reply.replace("\"rtl\"", "null")).spec.layers[0].frame.x, 0.0)
    }
}
