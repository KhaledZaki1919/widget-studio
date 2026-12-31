package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.BulkImport
import com.khaled.widgetstudio.design.AutoWire
import com.khaled.widgetstudio.design.DesignRules
import com.khaled.widgetstudio.design.DesignSharing
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.BatteryReading
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Bindings
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.Measurements
import com.khaled.widgetstudio.spec.RefreshMode
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.WidgetSpec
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

/** Live data in widgets an AI made (ADR-068), on the file iOS's `LiveWidgetsTests` reads. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class LiveWidgetsTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val now = Instant.ofEpochSecond(1_798_711_200)

    @Before fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun imported(): List<SavedDesign> {
        val bytes = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/Refresh/live-widgets.zip").readBytes()
        val result = BulkImport.run(BulkImport.contents(bytes, "live-widgets.zip").sources, emptyList(), "en")
        assertTrue(result.failed.toString(), result.failed.isEmpty())
        return result.added.map { it.design }
    }

    private fun shown(layers: List<Layer>, resolver: BindingResolver, language: String): List<String> = layers.flatMap { layer ->
        if (layer.condition?.let(resolver::isSatisfied) == false) emptyList()
        else when (val c = layer.content) {
            is LayerContent.Text -> listOf(resolver.render(c.value.resolved(language)))
            is LayerContent.Icon -> listOf(resolver.render(c.symbol))
            is LayerContent.Stack -> shown(c.children, resolver, language)
            else -> emptyList()
        }
    }

    private val signs = setOf("bolt.fill", "bolt", "Charging", "يشحن", "بيشحن")

    /** Draws a layout with three batteries and says what doesn't follow them. */
    private fun problems(spec: WidgetSpec, language: String): List<String> {
        val problems = mutableListOf<String>()
        val icons = mutableListOf<Set<String>>()
        for ((percent, state) in listOf(7 to BatteryReading.State.CHARGING, 43 to BatteryReading.State.UNPLUGGED, 100 to BatteryReading.State.FULL)) {
            val reading = BatteryReading(percent / 100.0, state, now)
            val data = DataSnapshot(batteryLevel = reading.level, live = reading.live(now) + Measurements(mapOf("device" to now)).live(now, language))
            val texts = shown(spec.layers, BindingResolver(spec, RenderContext(now, language, ZoneId.of("Africa/Cairo"), data = data)), language)
            // The number itself: the 7 in "76%" is not 7%.
            if (texts.none { "$percent" in it.split(Regex("[^0-9.]+")) }) problems += "$percent% isn't shown: $texts"
            if (state != BatteryReading.State.CHARGING && texts.any { it in signs }) problems += "says charging while ${state.id}"
            icons += texts.filter { it.startsWith("battery.") }.toSet()
        }
        if (icons.any { it.isNotEmpty() } && icons.toSet().size == 1) problems += "the battery icon never changes"
        for (item in AutoWire.walk(spec.layers)) (item.layer.content as? LayerContent.Ring)?.let { if (Bindings.soleBinding(it.progress) == null) problems += "a ring at ${it.progress}" }
        return problems
    }

    @Test fun everyImportedWidgetIsLiveInEverySize() {
        val designs = imported()
        assertEquals(3, designs.size)
        for (design in designs) for (layout in design.spec.allLayouts) {
            for (language in listOf("en", "ar")) assertEquals("${design.name} ${layout.family} $language", emptyList<String>(), problems(layout, language))
            assertEquals("${design.name} ${layout.family}", emptyList<Any>(), DesignRules.check(layout).findings.filter { it.rule != DesignRules.Rule.INTERACTIVE })
        }
        assertEquals(3, designs[0].spec.allLayouts.size)
    }

    @Test fun aDrawnRefreshSignWorksAndNoneIsAdded() {
        fun buttons(spec: WidgetSpec) = spec.layers.count { (it.content as? LayerContent.Button)?.action == "widget.refresh" }
        val designs = imported()
        for (design in designs.take(2)) for (layout in design.spec.allLayouts) assertEquals("${design.name} ${layout.family}", 1, buttons(layout))
        assertEquals(0, buttons(designs[2].spec))
    }

    @Test fun sharingKeepsWhatIsLive() {
        for (design in imported().map { it.copy(refresh = RefreshMode.MANUAL) }) {
            val copy = DesignSharing.decode(DesignSharing.encode(design, null)).first
            assertEquals(design.spec, copy.spec)
            assertEquals(RefreshMode.MANUAL, copy.refresh)
            for (layout in copy.spec.allLayouts) assertEquals(design.name, emptyList<String>(), problems(layout, "ar"))
        }
    }
}
