package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.data.LiveRepository
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.design.DesignStore
import com.khaled.widgetstudio.design.DesignSharing
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.render.SpecRenderer
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.FrozenReadings
import com.khaled.widgetstudio.spec.StateMath
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.StateReading
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.StateVariable
import com.khaled.widgetstudio.spec.WidgetSpec
import com.khaled.widgetstudio.spec.WidgetStates
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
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
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** ADR-058, with the vectors iOS runs (WidgetStateTests.swift). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class WidgetStateTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val zone = ZoneId.of("Africa/Cairo")
    private val vectors = Json.parseToJsonElement(File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/vectors.json").readText()).jsonObject

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun spec(state: JsonElement, text: String = "Hi", buttons: List<String> = emptyList()): WidgetSpec {
        val taps = buttons.mapIndexed { i, run -> """,{"type":"button","action":"state.run","arg":${JsonPrimitive(run)},"frame":{"x":${10 + i * 50},"y":110,"w":44,"h":44}}""" }.joinToString("")
        return SpecParser.parse(
            """{"schemaVersion":1,"id":"t","name":{"en":"T","ar":"ت"},"family":"small","background":{"type":"solid","color":"#000000"},"state":$state,
            "layers":[{"type":"text","value":${JsonPrimitive(text)},"font":{"family":"system","size":20},"color":"#FFFFFF","frame":{"x":10,"y":10,"w":150,"h":40}}$taps]}""",
        )
    }

    @Test
    fun tapsChangeTheValues() {
        for (entry in vectors.getValue("runs").jsonArray) {
            val run = entry.jsonObject
            val spec = spec(run.getValue("state"))
            var states = WidgetStates()
            for (tap in run.getValue("taps").jsonArray) {
                val payload = StateTap("mine", spec.state, tap.jsonObject.getValue("run").jsonPrimitive.content).payload
                states = states.run(StateTap.parse(payload)!!, Instant.parse(tap.jsonObject.getValue("at").jsonPrimitive.content), zone)
                // As stored and read back.
                states = WidgetStates.parse(states.toJson())
            }
            val data = DataSnapshot(states = states)
            val resolver = BindingResolver(spec, RenderContext(now = Instant.parse(run.getValue("at").jsonPrimitive.content), language = "en", zone = zone, data = data, stateScope = "mine"))
            for ((text, expected) in run.getValue("shows").jsonObject) assertEquals("${run["name"]}: $text", expected.jsonPrimitive.content, resolver.render(text))
        }
    }

    @Test
    fun brokenCommandsAreRefused() {
        for (text in vectors.getValue("invalidCommands").jsonArray) assertNull("$text", StateProgram.parse(text.jsonPrimitive.content))
    }

    @Test
    fun brokenFormulasAreRefused() {
        for (text in vectors.getValue("invalidFormulas").jsonArray.map { it.jsonPrimitive.content }) {
            val variables = listOf(StateVariable("water"), StateVariable("x", formula = text))
            assertTrue(text, StateMath.problems(variables).isNotEmpty())
            assertNull(text, WidgetStates().metric("", variables[1], "a", Instant.now(), zone, variables))
        }
        // Every branch is checked for circles, also the one an `if` doesn't take.
        val circle = listOf(StateVariable("a", formula = "if 0 b 1"), StateVariable("b", formula = "add a 1"))
        assertEquals(listOf(0, 1), StateMath.problems(circle).map { it.first })
    }

    @Test
    fun frozenReadingsAreFound() {
        val variables = listOf(StateVariable("water", min = 0.0, max = 20.0, reset = "daily", goal = 8.0), StateVariable("page", initial = 1.0, min = 1.0, max = 3.0))
        for (entry in vectors.getValue("frozen").jsonArray.map { it.jsonObject }) {
            val text = entry.getValue("text").jsonPrimitive.content
            assertEquals(text, entry.getValue("problem").jsonPrimitive.boolean, FrozenReadings.problem(text, variables) != null)
            assertNull(text, FrozenReadings.problem(text, emptyList()))
        }
    }

    @Test
    fun theCatalogListsEveryReading() {
        val ids = Capabilities.bindings.filter { it.id.startsWith("state.<key>") }.associate { it.id.removePrefix("state.<key>").removePrefix(".") to it.type?.uppercase() }
        assertEquals(StateReading.kinds.mapValues { it.value.name }, ids)
    }

    @Test
    fun theValidatorPressesEveryButton() {
        for (entry in vectors.getValue("layouts").jsonArray) {
            val layout = entry.jsonObject
            fun strings(key: String) = (layout.getValue(key) as JsonArray).map { it.jsonPrimitive.content }
            val whens = (layout["whens"] as? JsonArray)?.map { it.jsonPrimitive.contentOrNull }.orEmpty()
            val drawn = spec(layout.getValue("state"), layout.getValue("text").jsonPrimitive.content, strings("buttons")).let { spec ->
                spec.copy(layers = spec.layers.mapIndexed { index, layer -> if (whens.getOrNull(index - 1) != null) layer.copy(condition = whens[index - 1]) else layer })
            }
            val issues = SpecValidator(ai = layout["ai"]?.jsonPrimitive?.boolean == true).validate(drawn)
            for (path in strings("problems")) assertTrue("${layout["name"]}: no problem at $path, got $issues", issues.any { it.startsWith("$path:") })
            if (strings("problems").isEmpty()) assertEquals("${layout["name"]}", emptyList<String>(), issues)
        }
    }

    /** Values this version can't read stay where they are: new taps have files of their own (ADR-068), and nothing is written over. */
    @Test
    fun unreadableValuesAreKept() {
        val prefs = app.getSharedPreferences("live", 0)
        prefs.edit().putString("widget-state", "{\"a\":{\"wat").apply()
        val live = LiveRepository(app)
        val tap = StateTap("a", listOf(StateVariable("water")), "water += 1")
        for (expected in listOf(1.0, 2.0)) {
            live.runState(tap)
            assertEquals(expected, live.states.value(tap.variables[0], "a", Instant.now(), zone), 0.0)
            assertEquals("{\"a\":{\"wat", prefs.getString("widget-state", null))
        }
    }

    /** Eleven years of a habit: the oldest days leave the list, the total and the longest streak stay true. */
    @Test
    fun oldDaysAreFoldedNotLost() {
        val walk = StateVariable("walk", reset = "daily", type = "flag")
        val first = LocalDate.parse("2015-01-01").atTime(12, 0).atZone(zone)
        // 400 days in a row, one missed, then every other day.
        val days = (0L until 400L) + (401L until 401L + 2 * 3400 step 2)
        val states = days.fold(WidgetStates()) { states, day -> states.run(StateTap("a", listOf(walk), "toggle walk"), first.plusDays(day).toInstant(), zone) }
        val now = first.plusDays(days.last()).plusHours(1).toInstant()
        assertEquals(WidgetStates.MAX_DAYS, states.scopes.getValue("a").getValue("walk").history.size)
        assertEquals(3800.0, states.metric("total", walk, "a", now, zone)!!, 0.0)
        assertEquals(400.0, states.metric("best", walk, "a", now, zone)!!, 0.0)
        assertEquals(1.0, states.metric("streak", walk, "a", now, zone)!!, 0.0)
    }

    /** Flying west repeats a day and flying east skips one: no tap counts twice and none is lost. */
    @Test
    fun travelKeepsEveryDay() {
        val cups = StateVariable("cups", min = 0.0, max = 20.0, reset = "daily", goal = 1.0)
        val tap = StateTap("a", listOf(cups), "cups += 1")
        val newYork = ZoneId.of("America/New_York")
        val tokyo = ZoneId.of("Asia/Tokyo")
        var states = WidgetStates().run(tap, Instant.parse("2026-12-30T22:30:00Z"), zone)
        assertEquals(0.0, states.value(cups, "a", Instant.parse("2026-12-31T02:00:00Z"), newYork), 0.0)
        states = states.run(tap, Instant.parse("2026-12-31T02:00:00Z"), newYork)
        assertEquals(mapOf("2026-12-30" to 1.0, "2026-12-31" to 1.0), states.scopes.getValue("a").getValue("cups").history)
        assertEquals(2.0, states.metric("streak", cups, "a", Instant.parse("2026-12-31T09:00:00Z"), tokyo)!!, 0.0)
        assertEquals(2.0, states.metric("total", cups, "a", Instant.parse("2026-12-31T09:00:00Z"), tokyo)!!, 0.0)
    }

    /** The whole way of a real tap: the drawn button's area, its payload, the store, the next drawing. */
    @Test
    fun aDrawnButtonCountsInTheStore() {
        val spec = spec(Json.parseToJsonElement("""[{"key":"water","min":0,"max":8}]"""), "{{state.water}}", listOf("water += 1", "water -= 1"))
        val live = LiveRepository(app)
        val renderer = SpecRenderer(app)
        fun context() = RenderContext(now = Instant.now(), language = "en", data = DataSnapshot(states = live.states), stateScope = "design")
        for (expected in listOf("1", "2")) {
            val plus = renderer.render(spec, context(), 340, 340).buttons.first()
            assertEquals("state.run", plus.action)
            live.runState(StateTap.parse(plus.arg!!)!!)
            assertEquals(expected, BindingResolver(spec, context()).render("{{state.water}}"))
        }
        live.runState(StateTap.parse(renderer.render(spec, context(), 340, 340).buttons[1].arg!!)!!)
        assertEquals("1", BindingResolver(spec, context()).render("{{state.water}}"))
    }

    @Test
    fun savedSpecsKeepTheirVariables() {
        val spec = spec(Json.parseToJsonElement("""[{"key":"water","initial":1,"min":0,"max":8,"reset":"daily"}]"""))
        assertEquals(spec, SpecParser.spec(SpecWriter.write(spec)))
    }

    @Test
    fun importTrackersAndRejectFrozenOutputs() {
        val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState")
        val water = File(folder, "water.json").readText()
        val habits = File(folder, "daily-habits.json").readText()
        val importer = com.khaled.widgetstudio.ai.ExternalAI
        for (name in listOf("reference.json", "converted.json", "paged-habits.json")) {
            val result = importer.importWidget(File(folder, name).readText()).spec
            assertTrue(result.state.isNotEmpty())
            assertEquals(result, SpecParser.spec(SpecWriter.write(result)))
        }
        assertEquals(8.0, importer.importWidget(water).spec.state.single().goal)
        assertEquals(5, importer.importWidget(habits).spec.state.size)
        val importedHabits = importer.importWidget(habits).spec
        for (key in listOf("waterName", "walkName", "readName", "sleepName")) {
            assertEquals("text", importedHabits.field(key)?.type)
            assertTrue("missing editable $key", "field.$key" in com.khaled.widgetstudio.spec.BindingNames.names(importedHabits))
        }
        for ((source, replacement) in listOf("{{state.cups}} / {{state.cups.goal}}" to "0 / 8", "{{state.cups.progress}}" to "0.5",
            "cups += 1" to "missing += 1", "cups += 1" to "alert(1)", "\"goal\": 8" to "\"goal\": 0")) {
            val broken = water.replace(source, replacement)
            assertTrue(broken != water)
            assertTrue(runCatching { importer.importWidget(broken) }.isFailure)
        }
    }

    @Test
    fun linkedCopiesSurviveReloadAndAreNeverExportedAsLinks() {
        val root = java.nio.file.Files.createTempDirectory("linked-designs").toFile()
        try {
            val store = DesignStore.at(root)
            val spec = spec(Json.parseToJsonElement("""[{"key":"water","min":0,"max":8}]"""), "{{state.water}}", listOf("water += 1"))
            val original = store.save(SavedDesign.new(spec, "en"))
            val linked = store.duplicate(original, " linked", linked = true)
            val independent = store.duplicate(linked, " independent")
            val third = store.duplicate(linked, " third", linked = true)
            assertEquals(original.id, DesignStore.at(root).design(linked.id)!!.stateScope)
            assertEquals(original.id, third.stateScope)
            assertEquals(independent.id, independent.stateScope)
            val bytes = DesignSharing.encode(linked, null)
            assertTrue(!bytes.decodeToString().contains(original.id))
            val received = DesignSharing.decode(bytes).first
            assertEquals(received.id, received.stateScope)
            assertTrue(received.id != original.id)
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun conditionalTapNeedsTwoSteps() {
        fun example(command: String, threshold: String): WidgetSpec {
            val vars = Json.parseToJsonElement("""[{"key":"cups","min":0,"max":8,"goal":8}]""")
            val base = spec(vars, "{{state.cups}}", listOf("cups += 1", command))
            return base.copy(layers = base.layers.mapIndexed { i, layer ->
                if (i == 2) layer.copy(condition = "{{state.cups.progress}} >= $threshold") else layer
            })
        }
        val issues = SpecValidator(ai = false).validate(example("missing = 1", "0.25"))
        assertTrue(issues.any { it.startsWith("layers[2].arg:") })
        val checker = com.khaled.widgetstudio.spec.StateCheck
        assertEquals(listOf(2), checker.deadButtons(example("cups = 0", "1.1")).map { it.first })
        assertTrue(checker.deadButtons(example("cups = 0", "0.25")).isEmpty())
    }

    @Test
    fun simultaneousWritersUseTheSameCache() {
        val scope = java.util.UUID.randomUUID().toString()
        val variable = com.khaled.widgetstudio.spec.StateVariable("cups", min = 0.0, max = 100.0)
        val tap = StateTap(scope, listOf(variable), "cups += 1")
        val pool = java.util.concurrent.Executors.newFixedThreadPool(2)
        try {
            val results = List(2) {
                pool.submit {
                    val live = LiveRepository(app)
                    repeat(25) { live.runState(tap) }
                }
            }
            results.forEach { it.get(30, java.util.concurrent.TimeUnit.SECONDS) }
            assertEquals(50.0, LiveRepository(app).states.value(variable, scope, Instant.now(), zone), 0.0)
        } finally {
            pool.shutdownNow()
        }
    }
}
