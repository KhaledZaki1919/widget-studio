package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.spec.BatteryReading
import com.khaled.widgetstudio.spec.BatteryReading.State
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.spec.DownloadPause
import com.khaled.widgetstudio.spec.Measurements
import com.khaled.widgetstudio.spec.RefreshOutcome
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.SourcePolicy
import com.khaled.widgetstudio.spec.StateStore
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.StateVariable
import com.khaled.widgetstudio.spec.TemplateLibrary
import com.khaled.widgetstudio.spec.WidgetReads
import com.khaled.widgetstudio.spec.WidgetStates
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/** The battery, the source table and the taps' own files (ADR-068); the battery's cases are shared with BatteryTests.swift. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class BatteryTest {
    private val now = Instant.ofEpochSecond(1_798_711_200)
    private val zone = ZoneId.of("Africa/Cairo")
    private val library by lazy { TemplateLibrary(ApplicationProvider.getApplicationContext<Application>().assets) }

    @Before
    fun catalog() = Capabilities.load(ApplicationProvider.getApplicationContext<Application>().assets)

    private fun resolver(reading: BatteryReading?): BindingResolver {
        val measured = Measurements(listOfNotNull(reading?.let { "device" to it.measured }).toMap())
        val data = DataSnapshot(batteryLevel = reading?.level, live = (reading?.live(now) ?: emptyMap()) + measured.live(now, "en"))
        return BindingResolver(library.template("mono.battery.gauge")!!, RenderContext(now, "en", zone, data = data))
    }

    /** Text, ring, icon, charger and age come from one reading and agree. */
    @Test
    fun everyValueAgrees() {
        val shown = Json.parseToJsonElement(File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/Refresh/battery.json").readText()).jsonObject.getValue("shown").jsonArray
        assertTrue(shown.size >= 10)
        for (item in shown.map { it.jsonObject }) {
            val id = item.getValue("id").jsonPrimitive.content
            val percent = item.getValue("percent").jsonPrimitive.double
            val state = item.getValue("state").jsonPrimitive.contentOrNull?.let { name -> State.entries.first { it.id == name } }
            val reading = BatteryReading(percent / 100, state, now.minusSeconds((item.getValue("ageMinutes").jsonPrimitive.double * 60).toLong()))
            val expected = item.getValue("expected").jsonObject.mapValues { it.value.jsonPrimitive.content }
            val resolver = resolver(reading)
            assertEquals(id, expected["text"], resolver.render("{{battery.level}}"))
            assertEquals(id, percent / 100, resolver.number("{{battery.level}}")!!, 0.0001)
            assertEquals(id, expected["symbol"], resolver.render("{{battery.symbol}}"))
            assertTrue(id, resolver.isSatisfied("{{battery.state}} == ${expected["state"]}"))
            assertEquals("$id: a person reads words", BatteryReading.words(expected["state"]!!, "en") ?: "--", resolver.render("{{battery.state}}"))
            assertEquals(id, expected["charging"] == "1", resolver.isSatisfied("{{battery.charging}}"))
            assertEquals(id, expected["plugged"] == "1", resolver.isSatisfied("{{battery.plugged}}"))
            assertEquals(id, expected["isStale"], resolver.render("{{battery.isStale}}"))
            assertEquals(id, expected["isStale"], resolver.render("{{data.isStale}}"))
        }
    }

    /** What Android's broadcast says, with its own numbers. */
    @Test
    fun theBroadcastDecides() {
        fun state(status: Int, plugged: Int) = BatteryReading.of(80, 100, status, plugged, now)?.state
        assertEquals(State.CHARGING, state(2, 1))
        assertEquals(State.UNPLUGGED, state(3, 0))
        assertEquals(State.FULL, state(5, 1))
        assertEquals("some phones say full for minutes after the charger is gone", State.UNPLUGGED, state(5, 0))
        assertEquals("or charging", State.UNPLUGGED, state(2, 0))
        assertEquals("held at 80%", State.NOT_CHARGING, state(4, 2))
        assertEquals("a weak charger", State.NOT_CHARGING, state(3, 1))
        assertNull(state(1, 1))
        assertNull(state(-1, -1))
        // Levels are not always out of a hundred.
        assertEquals(0.5, BatteryReading.of(127, 254, 2, 1, now)!!.level, 0.0001)
        for ((level, scale) in listOf(-1 to 100, 50 to 0, 50 to -1, 101 to 100)) assertNull("$level of $scale", BatteryReading.of(level, scale, 2, 1, now))
    }

    @Test
    fun anUnknownBatteryShowsNothingMadeUp() {
        val resolver = resolver(null)
        assertEquals("--%", resolver.render("{{battery.level}}%"))
        assertFalse(resolver.isSatisfied("{{battery.charging}}") || resolver.isSatisfied("{{battery.plugged}}"))
    }

    @Test
    fun everySourceHasAPolicy() {
        for (capability in Capabilities.bindings + Capabilities.actions) assertTrue(capability.id, SourcePolicy.of(capability.group) != null)
        assertEquals(setOf("weather", "location"), SourcePolicy.withNeeds(setOf("weather")))
        assertEquals(3300L, SourcePolicy.fresh("weather", 0))
        val old = Measurements(mapOf("weather" to now.minusSeconds(7200), "device" to now))
        assertFalse(old.isStale(now))
        assertTrue("the battery is old half an hour later", old.isStale(now.plusSeconds(1800)))
        assertEquals("مفيش إنترنت", RefreshOutcome.OFFLINE.text("ar"))
    }

    @Test
    fun aFailedDownloadWaitsLongerEachTime() {
        var pause: DownloadPause? = null
        for (minutes in listOf(1, 2, 4, 8, 16, 30, 30)) {
            pause = DownloadPause.after(pause, 0)
            assertEquals(minutes * 60_000L, pause.untilMillis)
            assertTrue(pause.isPaused(minutes * 60_000L - 1) && !pause.isPaused(minutes * 60_000L))
        }
        assertFalse("the clock was set back", pause!!.isPaused(-86_400_000))
    }

    // MARK: Which widgets a change reaches

    @Test
    fun aTapReachesOnlyTheWidgetsThatShowIt() {
        fun reads(id: String) = WidgetReads.of(library.template(id)!!, id)
        val tasbeeh = reads("mono.counter.tasbeeh")
        assertTrue(tasbeeh.isChangedBy("counter.increment", null) && !tasbeeh.isChangedBy("media.next", null) && !tasbeeh.isChangedBy("state.run", "other"))
        assertTrue(tasbeeh.isChangedBy("state.run", "mono.counter.tasbeeh"))
        val battery = reads("mono.battery.gauge")
        assertTrue("device" in battery.groups && !battery.moves && !battery.isChangedBy("counter.increment", null))
        assertTrue(reads("mono.clock.digital").moves && reads("mono.clock.analog").moves && reads("mono.countdown.trip").groups.isNotEmpty())
        assertTrue(reads("mono.weather.forecast").groups.containsAll(setOf("weather")))
        assertTrue(reads("mono.media.player").isChangedBy("media.playPause", null))
    }

    // MARK: Taps

    private fun folder() = java.nio.file.Files.createTempDirectory("states").toFile().also { it.deleteOnExit() }
    private val cups = StateVariable(key = "cups", min = 0.0, max = 60.0, reset = "daily", goal = 8.0)
    private fun tap(run: String, scope: String = "mine") = StateTap(scope, listOf(cups), run)
    private fun value(store: StateStore, scope: String = "mine", at: Instant = now) = store.load(listOf(scope)).value(cups, scope, at, zone)

    @Test
    fun fastPressesAllCount() {
        for (count in listOf(1, 5, 10, 50, 1000)) {
            val folder = folder()
            val store = StateStore(folder) { null }
            repeat(count) { store.run(tap("cups += 1"), now, zone) }
            assertEquals(minOf(count, 60).toDouble(), value(store), 0.0)
            // A new process reads the same.
            StateStore.endProcess()
            val again = StateStore(folder) { null }
            assertEquals(minOf(count, 60).toDouble(), value(again), 0.0)
            assertEquals(minOf(count, 60), again.revision("mine"))
            assertFalse("at the limit nothing changes", count >= 60 && store.run(tap("cups += 1"), now, zone).changed)
            store.run(tap("undo"), now, zone)
            assertEquals(minOf(count, 60) - 1.0, value(store), 0.0)
        }
    }

    @Test
    fun pressesFromEverywhereAddUp() {
        val store = StateStore(folder()) { null }
        val total = StateVariable(key = "total")
        val gate = CountDownLatch(1)
        val threads = (0 until 10).map { index ->
            thread {
                gate.await()
                val scope = if (index % 2 == 0) "own" else "shared"
                repeat(100) { store.run(StateTap(scope, listOf(total), "total += 1"), now, zone) }
            }
        }
        gate.countDown()
        threads.forEach { it.join(TimeUnit.SECONDS.toMillis(60)) }
        val states = store.load(listOf("own", "shared"))
        for (scope in listOf("own", "shared")) assertEquals(scope, 500.0, states.value(total, scope, now, zone), 0.0)
    }

    @Test
    fun olderRecordsGoOnAndDamagedOnesAreKept() {
        val old = WidgetStates().run(tap("cups += 1"), now, zone).run(tap("cups += 1", "other"), now, zone).toJson()
        val folder = folder()
        val store = StateStore(folder) { old }
        assertEquals(1.0, value(store), 0.0)
        store.run(tap("cups += 1"), now, zone)
        assertEquals(2.0, value(store), 0.0)
        assertEquals(1.0, value(store, "other"), 0.0)
        assertEquals(setOf("mine", "other"), store.load().scopes.keys)
        val file = folder.listFiles()!!.single()
        file.writeText("{\"revision\":1,\"sta")
        StateStore.endProcess()
        val damaged = StateStore(folder) { null }
        damaged.run(tap("cups += 1"), now, zone)
        assertEquals(1.0, value(damaged), 0.0)
        assertTrue(File(folder, file.name + ".unreadable").readText().endsWith("sta"))
        damaged.run(tap("cups += 1", "widget.7.design:a/b"), now, zone)
        damaged.forget("widget.7.")
        assertEquals(setOf("mine"), damaged.load().scopes.keys)
        assertEquals(0.0, value(damaged, "widget.7.design:a/b"), 0.0)
    }

    @Test
    fun aTapAfterMidnightCountsForTheNewDay() {
        val store = StateStore(folder()) { null }
        repeat(8) { store.run(tap("cups += 1"), now, zone) }
        val morning = now.plusSeconds(13 * 3600)
        assertEquals(0.0, value(store, at = morning), 0.0)
        store.run(tap("cups += 1"), morning, zone)
        assertEquals(1.0, value(store, at = morning), 0.0)
        assertEquals(1.0, store.load(listOf("mine")).metric("streak", cups, "mine", morning, zone)!!, 0.0)
    }

    /** Printed on every run: the old path (all records in one text) beside the new one (ADR-068). */
    @Test
    fun howLongATapTakes() {
        val folder = folder()
        val store = StateStore(folder) { null }
        var all = WidgetStates()
        val habits = (0 until 6).map { StateVariable(key = "h$it", reset = "daily") }
        // Twelve widgets with six daily values and a hundred days behind them.
        for (day in 0 until 100) for (widget in 0 until 12) {
            all = all.run(StateTap("w$widget", habits, habits.joinToString("; ") { "${it.key} += 1" }), now.minusSeconds((100L - day) * 86_400), zone)
        }
        val text = all.toJson()
        val file = File(folder, "all.txt")
        fun measure(name: String, body: () -> Unit): Double {
            val times = (0 until 30).map { val start = System.nanoTime(); body(); (System.nanoTime() - start) / 1e6 }.sorted()
            println("LATENCY android $name: P50 %.2f P95 %.2f worst %.2f ms".format(times[15], times[28], times[29]))
            return times[15]
        }
        val before = measure("before: one text for all") { file.writeText(WidgetStates.parse(text).run(tap("cups += 1"), now, zone).toJson()) }
        val after = measure("after: one file for each") { store.run(tap(if (value(store) >= 60) "reset cups" else "cups += 1"), now, zone) }
        assertTrue("$after ms after, $before ms before", after < before)
    }
}
