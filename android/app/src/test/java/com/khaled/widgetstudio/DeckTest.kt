package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.design.DesignRules
import com.khaled.widgetstudio.render.TapAreas
import com.khaled.widgetstudio.spec.BatteryReading
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.Measurements
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.StateStore
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.WidgetSpec
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** One widget with live data and buttons, used the way a person uses it (ADR-068), on the steps iOS's `DeckTests` walks. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class DeckTest {
    private val file = Json.parseToJsonElement(File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/Refresh/deck.json").readText()).jsonObject
    private val design by lazy { SpecParser.spec(file.getValue("design").jsonObject) }
    private val zone = ZoneId.of("Africa/Cairo")

    @Before fun load() = Capabilities.load(ApplicationProvider.getApplicationContext<Application>().assets)

    private fun context(now: Instant, language: String, battery: BatteryReading?, store: StateStore): RenderContext {
        val measured = Measurements(listOfNotNull(battery?.let { "device" to it.measured }).toMap())
        val data = DataSnapshot(batteryLevel = battery?.level, live = (battery?.live(now) ?: emptyMap()) + measured.live(now, language), states = store.load(listOf("deck")))
        return RenderContext(now, language, zone, data = data, stateScope = "deck")
    }

    private fun shows(layer: Layer, resolver: BindingResolver) = layer.condition?.let(resolver::isSatisfied) ?: true
    private fun placed(layer: Layer, spec: WidgetSpec, language: String) = if (language == "ar" && layer.mirror == true) layer.frame.mirrored(spec.canvasWidth) else layer.frame

    /** The button a finger at a point reaches: the last of the areas the widget lays over its picture. */
    private fun button(x: Double, y: Double, spec: WidgetSpec, context: RenderContext): LayerContent.Button? {
        val resolver = BindingResolver(spec, context)
        val shown = spec.layers.filter { it.content is LayerContent.Button && shows(it, resolver) }
        val areas = TapAreas.grown(shown.map { placed(it, spec, context.language) }, spec.canvasWidth, spec.canvasHeight, 44.0)
        val index = areas.indexOfLast { x >= it.x && x < it.x + it.w && y >= it.y && y < it.y + it.h }
        return shown.getOrNull(index)?.content as? LayerContent.Button
    }

    private fun middle(label: String, spec: WidgetSpec, context: RenderContext): Pair<Double, Double>? {
        val resolver = BindingResolver(spec, context)
        val layer = spec.layers.firstOrNull { (it.content as? LayerContent.Button)?.label?.resolved(context.language) == label && shows(it, resolver) } ?: return null
        return placed(layer, spec, context.language).let { it.x + it.w / 2 to it.y + it.h / 2 }
    }

    private fun visible(spec: WidgetSpec, context: RenderContext): List<String> {
        val resolver = BindingResolver(spec, context)
        return spec.layers.filter { shows(it, resolver) }.mapNotNull { layer ->
            when (val c = layer.content) {
                is LayerContent.Text -> resolver.render(c.value.resolved(context.language))
                is LayerContent.Icon -> resolver.render(c.symbol)
                else -> null
            }
        }
    }

    @Test fun aFingerOnTheButtonsAndTheBatteryBesideThem() {
        val folder = java.nio.file.Files.createTempDirectory("deck").toFile().also { it.deleteOnExit() }
        val store = StateStore(folder) { null }
        var now = Instant.ofEpochSecond(file.getValue("start").jsonPrimitive.content.toLong())
        var battery: BatteryReading? = null
        var age = 0.0
        val steps = file.getValue("steps").jsonArray.map { it.jsonObject }
        assertTrue(steps.size >= 30)
        for (step in steps) {
            fun text(key: String) = step[key]?.jsonPrimitive?.contentOrNull
            fun texts(key: String) = step[key]?.jsonArray?.map { it.jsonPrimitive.content } ?: emptyList()
            val id = text("id")!!
            now = now.plusSeconds(text("after")?.toDouble()?.toLong() ?: 0)
            step["battery"]?.let { item ->
                val o = item as? JsonObject
                age = o?.get("ageMinutes")?.jsonPrimitive?.double ?: 0.0
                battery = if (item is JsonNull || o == null) null else BatteryReading(o.getValue("percent").jsonPrimitive.double / 100,
                    BatteryReading.State.entries.first { it.id == o["state"]?.jsonPrimitive?.content }, now.minusSeconds((age * 60).toLong()))
            }
            if (age == 0.0) battery = battery?.copy(measured = now)
            val language = text("language") ?: "en"
            val spec = design.layout(text("size")?.let { Family.ofOrNull(it) } ?: Family.SMALL)
            fun current() = context(now, language, battery, store)
            text("absent")?.let { assertNull("$id: $it should be hidden", middle(it, spec, current())) }
            step["finger"]?.jsonArray?.map { it.jsonPrimitive.double }?.let { (x, y) ->
                assertEquals(id, text("hits"), button(x, y, spec, current())?.label?.resolved(language))
            }
            text("press")?.let { label ->
                repeat(step["times"]?.jsonPrimitive?.int ?: 1) {
                    val context = current()
                    val point = middle(label, spec, context) ?: throw AssertionError("$id: no button $label")
                    val button = button(point.first, point.second, spec, context) ?: throw AssertionError("$id: nothing under the finger")
                    assertEquals("$id: another button is on top", label, button.label?.resolved(language))
                    val tap = StateTap.parse(BindingResolver(spec, context).argument(button)!!)
                    assertNotNull(id, tap)
                    store.run(tap!!, now, zone)
                }
            }
            val visible = visible(spec, current())
            for (expected in texts("texts")) assertTrue("$id: $expected is missing from $visible", expected in visible)
            for (hidden in texts("hidden")) assertFalse("$id: $hidden still shows", hidden in visible)
            step["shows"]?.jsonObject?.forEach { (binding, expected) -> assertEquals("$id: $binding", expected.jsonPrimitive.content, BindingResolver(spec, current()).render(binding)) }
        }
    }

    /** The walk above would notice: a frozen percentage, a bolt that is always there, a covered button, a missing one. */
    @Test fun brokenWidgetsAreNoticed() {
        val store = StateStore(java.nio.file.Files.createTempDirectory("deck").toFile()) { null }
        val context = context(Instant.ofEpochSecond(1_798_711_200), "en", null, store)
        fun changed(index: Int, change: (Layer) -> Layer) = design.copy(layers = design.layers.mapIndexed { i, layer -> if (i == index) change(layer) else layer })

        val frozen = changed(0) { it.copy(content = (it.content as LayerContent.Text).copy(value = LText.Plain("87%"))) }
        assertTrue("87%" in visible(frozen, context) && "87%" !in visible(design, context))
        assertTrue(DesignRules.check(frozen).findings.any { it.rule == DesignRules.Rule.LIVE })

        val bolt = changed(2) { it.copy(condition = null) }
        assertTrue("bolt.fill" in visible(bolt, context) && "bolt.fill" !in visible(design, context))
        assertTrue(DesignRules.check(bolt).findings.any { it.rule == DesignRules.Rule.ALIVE && it.element == "bolt.fill" })
        assertTrue(DesignRules.check(design).findings.none { it.rule == DesignRules.Rule.ALIVE || it.rule == DesignRules.Rule.LIVE })

        val (x, y) = middle("Add a cup", design, context)!!
        val covered = design.copy(layers = design.layers + Layer(Frame(x - 30, y - 30, 60.0, 60.0), null, null, null, null, LayerContent.Button("open.app", null)))
        assertEquals("open.app", button(x, y, covered, context)?.action)
        assertEquals("cups += 1", button(x, y, design, context)?.arg)
        assertNull(button(x, y, design.copy(layers = design.layers.filterNot { (it.content as? LayerContent.Button)?.arg == "cups += 1" }), context))
    }
}
