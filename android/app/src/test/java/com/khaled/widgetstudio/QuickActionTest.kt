package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.design.QuickAction
import com.khaled.widgetstudio.design.QuickActions
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.WidgetStates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** A widget's button in Quick Settings (ADR-063), as QuickActionTests.swift: the same store, the same limits. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class QuickActionTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/designs")

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun design(name: String) = ExternalAI.importWidget(File(folder, "$name.json").readText()).design("en")

    @Test
    fun aPressHereAndInTheWidgetCountTogether() {
        val water = design("water")
        val habits = design("daily-habits")
        val six = design("six-habits")
        val all = QuickActions.all(listOf(water, habits, six))
        assertEquals(listOf("cups -= 1", "cups += 1"), all.filter { it.designId == water.id }.map { it.run })
        assertEquals(listOf("المياه", "المشي", "القراية", "النوم بدري"), all.filter { it.designId == habits.id }.map { it.title.resolved("ar") })
        assertEquals("turning a page is not offered", 6, all.count { it.designId == six.id })

        val action = QuickAction.parse(all.first { it.run == "cups += 1" }.toJson())!!
        val now = Instant.parse("2026-10-21T09:00:00Z")
        val zone = ZoneId.of("Africa/Cairo")
        var states = WidgetStates()
        repeat(2) { states = states.run(QuickActions.tap(action, listOf(water))!!, now, zone) }
        states = states.run(StateTap(water.stateScope, water.spec.state, "cups += 1"), now, zone)
        val status = QuickActions.status(action, listOf(water), states, "ar", now, zone)!!
        assertEquals("3 / 8", status.value)
        assertEquals("زوّد كوب", status.title)
        repeat(30) { states = states.run(QuickActions.tap(action, listOf(water))!!, now, zone) }
        assertEquals("20 / 8", QuickActions.status(action, listOf(water), states, "en", now, zone)!!.value)
        val changed = water.copy(spec = water.spec.copy(layers = emptyList(), sizes = emptyMap()))
        assertNull(QuickActions.tap(action, listOf(changed)))
        assertNull(QuickActions.status(action, emptyList(), states, "en", now, zone))
        assertNull(QuickAction.parse(null))
    }

    /** ADR-063: a placed widget can count on its own; removing it takes only its own record away. */
    @Test
    fun aWidgetThatCountsAloneLeavesTheOthersAlone() {
        val water = design("water")
        val now = Instant.parse("2026-10-21T09:00:00Z")
        val zone = ZoneId.of("Africa/Cairo")
        val cups = water.spec.state.first { it.key == "cups" }
        val alone = "widget.7.design:${water.id}"
        val another = "widget.70.design:${water.id}"
        var states = WidgetStates()
        repeat(3) { states = states.run(StateTap(water.stateScope, water.spec.state, "cups += 1"), now, zone) }
        states = states.run(StateTap(alone, water.spec.state, "cups += 1"), now, zone)
        repeat(2) { states = states.run(StateTap(another, water.spec.state, "cups += 1"), now, zone) }
        states = WidgetStates.parse(states.toJson())
        assertEquals(listOf(3.0, 1.0, 2.0), listOf(water.stateScope, alone, another).map { states.value(cups, it, now, zone) })
        val left = states.forgetting("widget.7.")
        assertEquals(listOf(3.0, 0.0, 2.0), listOf(water.stateScope, alone, another).map { left.value(cups, it, now, zone) })
        assertEquals("its undo goes with it", states.journal.keys - alone, left.journal.keys)
    }
}
