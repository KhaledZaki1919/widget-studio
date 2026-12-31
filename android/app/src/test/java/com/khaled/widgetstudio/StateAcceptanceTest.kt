package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.StateVariable
import com.khaled.widgetstudio.spec.WidgetStates
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** The clock (S02) and what an import must refuse (I03), with the same files as StateAcceptanceTests.swift. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class StateAcceptanceTest {
    private val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState")
    private val variables = listOf(
        StateVariable("walk", reset = "daily", type = "flag"), StateVariable("cups", min = 0.0, max = 20.0, reset = "daily", goal = 8.0),
        StateVariable("week", reset = "weekly"), StateVariable("month", reset = "monthly"),
    )
    private val water by lazy { File(folder, "designs/water.json").readText() }

    @Before
    fun load() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    /** Every reading is taken from saved text read back, as a widget does after the app was closed. */
    @Test
    fun theCalendarDecidesWhenADayStarts() {
        val walks = Json.parseToJsonElement(File(folder, "clock.json").readText()).jsonArray
        assertEquals(6, walks.size)
        for (walk in walks.map { it.jsonObject }) {
            val name = walk.getValue("name").jsonPrimitive.content
            var states = WidgetStates()
            walk.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { index, step ->
                val now = Instant.parse(step.getValue("at").jsonPrimitive.content)
                val zone = ZoneId.of(step.getValue("zone").jsonPrimitive.content)
                step["tap"]?.let { states = states.run(StateTap("a", variables, it.jsonPrimitive.content), now, zone) }
                states = WidgetStates.parse(states.toJson())
                val shown = states.preview(variables, "a", now, zone)
                for ((reading, value) in step.getValue("expect").jsonObject) {
                    assertEquals("$name, step ${index + 1}: $reading", value.jsonPrimitive.double, shown["state.$reading"]?.toDouble() ?: Double.NaN, 0.0)
                }
            }
        }
    }

    @Test
    fun refusedWithItsPlace() {
        ExternalAI.importWidget(water)
        val cases = Json.parseToJsonElement(File(folder, "refused.json").readText()).jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 12)
        for (item in cases) {
            val name = item.getValue("name").jsonPrimitive.content
            var text = water
            item["from"]?.let { text = text.replace(it.jsonPrimitive.content, item.getValue("to").jsonPrimitive.content) }
            item["add"]?.let { add -> text = text.replace("\"state\": [", "\"state\": [" + add.jsonArray.joinToString("") { "$it," }) }
            assertNotEquals("$name: nothing was changed", water, text)
            try {
                ExternalAI.importWidget(text)
                fail("$name: was accepted")
            } catch (error: ExternalAI.ImportError) {
                item["path"]?.jsonPrimitive?.contentOrNull?.let { assertTrue("$name: $error", it in "$error ${error.message}") }
            }
        }
    }

    /** Far too much of something: refused at once, without a crash. */
    @Test
    fun oversizedInputIsRefusedQuickly() {
        fun state(json: String) = water.replace("\"state\": [", "\"state\": [$json,")
        val bad = mapOf(
            "a formula 5,000 deep" to state("{\"key\":\"deep\",\"formula\":\"${"abs (".repeat(5_000)}cups${")".repeat(5_000)}\"}"),
            "a thousand variables" to state((0 until 1_000).joinToString(",") { "{\"key\":\"v$it\",\"formula\":\"+ v${it + 1} 1\"}" }),
            "a thousand commands" to water.replace("cups += 1", List(1_000) { "cups += 1" }.joinToString(";")),
            "stacks 3,000 deep" to water.replace("\"layers\": [", "\"layers\": [" + "{\"type\":\"stack\",\"axis\":\"vertical\",\"children\":[".repeat(3_000) + "]}".repeat(3_000) + ","),
            "a file of three megabytes" to water + " ".repeat(10) + "{\"x\":\"" + "y".repeat(3_000_000) + "\"}",
        )
        for ((name, text) in bad) {
            val started = System.nanoTime()
            try {
                ExternalAI.importWidget(text)
                fail("$name: was accepted")
            } catch (_: ExternalAI.ImportError) {
            }
            assertTrue("$name took too long", System.nanoTime() - started < 20_000_000_000)
        }
    }

    /** S03: the second of two commands can't run, so the first isn't kept either. */
    @Test
    fun aTapHappensWholeOrNotAtAll() {
        val before = WidgetStates().run(StateTap("a", variables, "cups += 3"))
        assertEquals(before, before.run(StateTap("a", variables, "cups += 1; missing += 1")))
    }
}
