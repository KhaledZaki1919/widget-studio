package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.design.SpecLayout
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.design.StateEditing
import com.khaled.widgetstudio.design.TypedNumber
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.WidgetStates
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.design.DesignSharing
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.StateVariable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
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
import java.time.Instant
import java.time.ZoneId

/** Editing a tracker's variables and rows (ADR-062). StateEditingTests.swift runs the same `editing.json`. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class StateEditingTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState")

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun design(name: String) = ExternalAI.importWidget(File(folder, "designs/$name.json").readText())
    private fun JsonObject.strings(key: String) = this[key]?.jsonArray?.map { it.jsonPrimitive.content }

    @Test
    fun numbersAreReadAsPeopleTypeThem() {
        val cases = Json.parseToJsonElement(File(folder, "typed-numbers.json").readText()).jsonArray
        assertTrue(cases.size >= 20)
        for (pair in cases.map { it.jsonArray }) {
            val expected = pair[1].jsonPrimitive.contentOrNull?.toDouble()
            assertEquals("$pair", expected, TypedNumber.read(pair[0].jsonPrimitive.content))
            assertEquals("$pair again", expected, TypedNumber.read(TypedNumber.text(expected)))
        }
    }

    @Test
    fun everyEditLeavesAWidgetThatWorks() {
        for (entry in Json.parseToJsonElement(File(folder, "editing.json").readText()).jsonArray) {
            val item = entry.jsonObject
            val name = item.getValue("name").jsonPrimitive.content
            var spec = design(item.getValue("design").jsonPrimitive.content).spec
            item["remove"]?.let { spec = StateEditing.removing(it.jsonPrimitive.content, spec) }
            item["add"]?.let { key ->
                val called = item.getValue("as").jsonObject
                val addition = StateEditing.adding(key.jsonPrimitive.content, LText.Localized(called.getValue("en").jsonPrimitive.content, called.getValue("ar").jsonPrimitive.content), spec)!!
                assertEquals(name, item["key"]?.jsonPrimitive?.content, addition.key)
                assertEquals(name, item.strings("full").orEmpty(), addition.full.map { it.raw })
                spec = addition.spec
            }
            item.strings("swap")?.let { (a, b) -> spec = StateEditing.swapping(a, b, spec) }

            assertEquals(name, item.strings("state"), spec.state.map { it.key })
            item["formulas"]?.jsonObject?.forEach { (key, formula) -> assertEquals(name, formula.jsonPrimitive.content, spec.state.first { it.key == key }.formula) }
            item.strings("fields")?.let { fields -> assertEquals(name, fields, spec.fields.map { it.key }) }
            item["lists"]?.jsonObject?.forEach { (family, keys) -> assertEquals("$name: $family", keys.jsonArray.map { it.jsonPrimitive.content }, StateEditing.list(spec.layout(Family.of(family)))) }
            val text = SpecWriter.write(spec.copy(name = LText.Plain(""))).toString()
            for (key in item.strings("gone").orEmpty()) {
                assertTrue("$name: $key is still there", "state.$key" !in text && "\"$key\"" !in text && " $key" !in text)
                assertEquals(name, emptyList<StateEditing.Use>(), StateEditing.uses(key, spec))
            }
            item["buttons"]?.let { count -> assertEquals(name, count.jsonPrimitive.int, spec.layers.count { it.content is LayerContent.Button }) }
            item["layers"]?.let { count -> assertEquals(name, count.jsonPrimitive.int, spec.layers.size) }
            // The result passes the same checks as any design, in every size, and still works.
            assertEquals(name, emptyList<String>(), SpecValidator(ai = false).validate(spec))
            val resolver = BindingResolver(spec, RenderContext(now = Instant.now(), language = "en", zone = ZoneId.of("Africa/Cairo")))
            item.getValue("shows").jsonObject.forEach { (template, expected) -> assertEquals("$name: $template", expected.jsonPrimitive.content, resolver.render(template)) }
            for (layout in spec.allLayouts) {
                assertEquals("$name: ${layout.family}", emptyList<Pair<Int, Int>>(), SpecLayout.textOverlaps(layout.layers))
                for (layer in layout.layers) assertTrue("$name: ${layout.family}", layer.frame.y >= 0 && layer.frame.y + layer.frame.h <= layout.canvasHeight)
            }
        }
    }

    /** Taking a habit out and putting it back later: the same key, so the same days (H03). */
    @Test
    fun aHabitComesBackWithItsDays() {
        val design = design("daily-habits").design("ar")
        val start = Instant.parse("2026-10-21T09:00:00Z")
        val zone = ZoneId.of("Africa/Cairo")
        var states = WidgetStates()
        for (day in 0L..2L) states = states.run(StateTap("mine", design.spec.state, "toggle walk"), start.plusSeconds(day * 86_400), zone)
        val without = StateEditing.shelving("walk", design)
        assertEquals(listOf("walk"), without.shelf.map { it.variable.key })
        assertTrue(without.spec.state.none { it.key == "walk" })
        assertEquals(emptyList<String>(), SpecValidator(ai = false).validate(without.spec))
        assertTrue("shelf" !in DesignSharing.encode(without, null).decodeToString())
        val back = StateEditing.restoring("walk", SavedDesign.fromJson(without.toJson()))!!
        assertEquals(emptyList<Any>(), back.shelf)
        assertEquals(listOf("water", "read", "sleep", "walk"), StateEditing.list(back.spec))
        val resolver = BindingResolver(back.spec, RenderContext(now = start.plusSeconds(2 * 86_400), language = "ar", zone = zone, data = DataSnapshot(states = states), stateScope = "mine"))
        assertEquals("المشي: 3, 3", resolver.render("{{field.walkName}}: {{state.walk.streak}}, {{state.pending}}"))
        assertEquals(null, StateEditing.restoring("walk", back))
    }

    @Test
    fun variablesHaveTheNamesPeopleSee() {
        val design = design("daily-habits").design("en").let { it.copy(fieldValues = mapOf("walkName" to LText.Plain("Evening walk"))) }
        assertEquals("Evening walk", StateEditing.name("walk", design, "en"))
        assertEquals("المياه", StateEditing.name("water", design, "ar"))
        assertEquals("pending", StateEditing.name("pending", design, "en"))
        assertEquals("Less coffee", StateEditing.name("coffee", design("water-coffee").design("en"), "en"))
        assertTrue(StateEditing.Use.Formula("pending") in StateEditing.uses("walk", design.spec))
    }

    @Test
    fun everyOfferedVariableAndCommandIsAccepted() {
        val empty = design("countdown").spec
        for (kind in StateVariable.kinds) {
            val variable = StateEditing.make(kind, empty)
            for (command in StateEditing.commands(variable)) assertEquals(command, emptyList<String>(), StateProgram.parse(command)?.problems(listOf(variable)))
        }
        assertEquals("done2", StateEditing.make("flag", empty.copy(state = listOf(StateEditing.make("flag", empty)))).key)
    }
}
