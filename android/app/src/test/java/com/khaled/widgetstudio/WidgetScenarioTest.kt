package com.khaled.widgetstudio

import android.app.Application
import android.graphics.Bitmap
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.AIStackRepair
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.ai.GeneratedWidget
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.render.SpecRenderer
import com.khaled.widgetstudio.spec.BindingResolver
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.DataSnapshot
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.StateTap
import com.khaled.widgetstudio.spec.WidgetSpec
import com.khaled.widgetstudio.spec.WidgetStates
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import java.time.Instant
import java.time.ZoneId

/** Whole trackers, pressed the way a person presses them (ADR-059). WidgetScenarioTests.swift walks the same `scenarios.json`. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35])
class WidgetScenarioTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val zone = ZoneId.of("Africa/Cairo")
    private val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState")

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun design(name: String): GeneratedWidget = ExternalAI.importWidget(File(folder, "designs/$name.json").readText())

    private fun context(states: WidgetStates, now: Instant, language: String, widget: GeneratedWidget) =
        RenderContext(now = now, language = language, zone = zone, data = DataSnapshot(states = states), stateScope = "mine", tokenOverrides = widget.colors)

    /** What each layer shows right now; null while its `when` hides it. */
    private fun shown(spec: WidgetSpec, context: RenderContext): List<List<String>?> {
        val resolver = BindingResolver(spec, context)
        fun visit(layer: Layer): List<String>? {
            if (layer.condition != null && !resolver.isSatisfied(layer.condition!!)) return null
            return when (val content = layer.content) {
                is LayerContent.Text -> listOf(resolver.render(content.value.resolved(context.language)))
                is LayerContent.Icon -> listOf(resolver.render(content.symbol))
                is LayerContent.Ring -> listOf("${resolver.number(content.progress)}")
                is LayerContent.ProgressBar -> listOf("${resolver.number(content.progress)}")
                is LayerContent.DotGrid -> listOf("${resolver.levels(content.values)}")
                is LayerContent.Stack -> content.children.flatMap { visit(it).orEmpty() }
                else -> emptyList()
            }
        }
        return spec.layers.map(::visit)
    }

    private fun crop(bitmap: Bitmap, box: Frame): Bitmap =
        Bitmap.createBitmap(bitmap, (box.x * 2).toInt(), (box.y * 2).toInt(), (box.w * 2).toInt(), (box.h * 2).toInt())

    @Test
    fun everyScenarioShowsWhatItShould() {
        val renderer = SpecRenderer(app)
        for (entry in Json.parseToJsonElement(File(folder, "scenarios.json").readText()).jsonArray) {
            val scenario = entry.jsonObject
            val name = scenario.getValue("id").jsonPrimitive.content
            val widget = design(scenario.getValue("design").jsonPrimitive.content)
            var now = Instant.parse(scenario.getValue("start").jsonPrimitive.content)
            var states = WidgetStates()
            val drawn = mutableMapOf<String, Pair<List<List<String>?>, Bitmap>>()
            scenario.getValue("steps").jsonArray.map { it.jsonObject }.forEachIndexed { index, step ->
                val at = "$name, step ${index + 1}"
                now = now.plusSeconds(step["after"]?.jsonPrimitive?.long ?: 0)
                val spec = step["size"]?.let { widget.spec.layout(Family.of(it.jsonPrimitive.content)) } ?: widget.spec
                val language = step["language"]?.jsonPrimitive?.content ?: "en"
                fun frame() = context(states, now, language, widget)
                step["tap"]?.jsonPrimitive?.content?.let { run ->
                    repeat(step["times"]?.jsonPrimitive?.int ?: 1) {
                        val resolver = BindingResolver(spec, frame())
                        val button = spec.layers.single { layer ->
                            (layer.content as? LayerContent.Button)?.arg == run && (layer.condition == null || resolver.isSatisfied(layer.condition!!))
                        }
                        // The way a real tap travels: through the drawn button's payload, into the file and back.
                        val hit = renderer.render(spec, frame(), (spec.family.width * 2).toInt(), (spec.family.height * 2).toInt()).buttons
                            .single { it.action == "state.run" && StateTap.parse(it.arg!!)?.run == run }
                        assertTrue("$at: small button", minOf(hit.rect.width(), hit.rect.height()) >= 88f)
                        assertEquals("$at: label", (button.content as LayerContent.Button).label?.resolved(language)?.let { BindingResolver(spec, frame()).render(it) }, hit.label)
                        states = WidgetStates.parse(states.run(StateTap.parse(hit.arg!!)!!, now, zone).toJson())
                    }
                }
                    check(at, step, spec, frame())
                compare(at, "${spec.family}.$language", spec, shown(spec, frame()),
                    renderer.render(spec, frame(), (spec.family.width * 2).toInt(), (spec.family.height * 2).toInt()).bitmap, drawn)
            }
        }
    }

    private fun check(at: String, step: JsonObject, spec: WidgetSpec, context: RenderContext) {
        val resolver = BindingResolver(spec, context)
        step["shows"]?.jsonObject?.forEach { (text, expected) -> assertEquals("$at: $text", expected.jsonPrimitive.content, resolver.render(text)) }
        step["numbers"]?.jsonObject?.forEach { (text, expected) -> assertEquals("$at: $text", expected.jsonPrimitive.double, resolver.number(text)!!, 1e-9) }
        step["levels"]?.jsonObject?.forEach { (text, expected) -> assertEquals("$at: $text", expected.jsonArray.map { it.jsonPrimitive.double }, resolver.levels(text)) }
        val visible = shown(spec, context).filterNotNull().flatten()
        step["texts"]?.jsonArray?.forEach { assertTrue("$at: \"${it.jsonPrimitive.content}\" is missing from $visible", it.jsonPrimitive.content in visible) }
        step["hidden"]?.jsonArray?.forEach { assertTrue("$at: \"${it.jsonPrimitive.content}\" still shows", it.jsonPrimitive.content !in visible) }
    }

    /** A layer whose reading changed must change on the screen, whatever else moved; the same readings must draw the same picture. */
    private fun compare(at: String, key: String, spec: WidgetSpec, now: List<List<String>?>, bitmap: Bitmap, drawn: MutableMap<String, Pair<List<List<String>?>, Bitmap>>) {
        val before = drawn[key]
        drawn[key] = now to bitmap
        if (before == null) return
        if (before.first == now) return assertTrue("$at: the same readings drew another picture", before.second.sameAs(bitmap))
        val rtl = key.endsWith(".ar")
        for (index in now.indices) if (now[index] != before.first[index]) {
            val layer = spec.layers[index]
            val box = if (rtl && layer.mirror == true) layer.frame.mirrored(spec.canvasWidth) else layer.frame
            assertTrue("$at: layer $index froze at ${before.first[index]} → ${now[index]}", !crop(before.second, box).sameAs(crop(bitmap, box)))
        }
    }

    @Test
    fun designsImportSaveAndDrawInEverySize() {
        val renderer = SpecRenderer(app)
        val out = System.getenv("RENDER_OUT")?.let { File(it, "interactive/designs").apply { mkdirs() } }
        for (file in File(folder, "designs").listFiles().orEmpty().sorted()) {
            val widget = ExternalAI.importWidget(file.readText())
            assertEquals(file.name, widget.spec, SpecParser.spec(SpecWriter.write(widget.spec)))
            assertEquals(file.name, emptyList<String>(), SpecValidator(ai = false).validate(widget.spec))
            // The import adds no tap area of its own: a hidden one would do something nobody asked for (ADR-062).
            val written = Json.parseToJsonElement(file.readText()).jsonObject.getValue("layers").jsonArray.map { it.jsonObject }
                .filter { it["type"]?.jsonPrimitive?.content == "button" }.map { it.getValue("action").jsonPrimitive.content }
            assertEquals(file.name, written, widget.spec.layers.mapNotNull { (it.content as? LayerContent.Button)?.action })
            for (family in listOf(Family.SMALL, Family.MEDIUM, Family.LARGE).filter { it in widget.spec.layoutFamilies }) for (language in listOf("ar", "en")) {
                val spec = widget.spec.layout(family)
                val image = renderer.render(spec, context(WidgetStates(), Instant.parse("2026-10-21T09:00:00Z"), language, widget),
                    (family.width * 2).toInt(), (family.height * 2).toInt()).bitmap
                out?.let { dir -> File(dir, "${file.nameWithoutExtension}.${family.raw}.$language.png").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) } }
            }
        }
    }

    /** Small mistakes in a reply are put right, not shown (ADR-059). WidgetScenarioTests.swift runs the same file. */
    @Test
    fun repliesArePutRight() {
        for (entry in Json.parseToJsonElement(File(folder, "reply-fixes.json").readText()).jsonArray.map { it.jsonObject }) {
            val name = entry.getValue("name").jsonPrimitive.content
            val reply = """{"specVersion":2,"inventory":[],"wiring":[],"name":{"en":"T","ar":"ت"},"family":"small","theme":"dark","palette":${entry["palette"]},
                "background":{"type":"solid","color":"@bg"},"fields":[],"layers":${entry["layers"]}}"""
            val widget = ExternalAI.importWidget(reply)
            entry["mirror"]?.jsonArray?.let { expected -> assertEquals(name, expected.map { it.jsonPrimitive.boolean }, widget.spec.layers.map { it.mirror == true }) }
            entry["symbols"]?.jsonArray?.let { expected -> assertEquals(name, expected.map { it.jsonPrimitive.content }, widget.spec.layers.mapNotNull { (it.content as? LayerContent.Icon)?.symbol }) }
            entry["inks"]?.jsonArray?.let { expected -> assertEquals(name, expected.map { it.jsonPrimitive.content }, widget.spec.layers.mapNotNull { (it.content as? LayerContent.Icon)?.color }) }
            if ("muted" in entry) when (val muted = entry["muted"]?.jsonPrimitive?.contentOrNull) {
                "contrast" -> {
                    val (text, card) = listOf("muted", "bg").map { luminance(widget.colors.getValue(it)) }
                    assertTrue("$name: ${widget.colors["muted"]}", (maxOf(text, card) + 0.05) / (minOf(text, card) + 0.05) >= 3)
                    entry["exact"]?.jsonPrimitive?.content?.let { assertEquals(name, it, widget.colors["muted"]) }
                }
                else -> assertEquals(name, muted, widget.colors["muted"])
            }
        }
    }

    /** Slips a real model made (ADR-065): each has one meaning, so the reply isn't sent back for it. */
    @Test
    fun slipsInStacksArePutRight() {
        val file = Json.parseToJsonElement(File(folder, "stack-repair.json").readText()).jsonObject
        val cases = file.getValue("layers").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 11)
        for (item in cases) {
            val name = item.getValue("name").jsonPrimitive.content
            val becomes = item.getValue("becomes")
            assertEquals(name, becomes, AIStackRepair.layers(item.getValue("layers")))
            assertEquals("$name again", becomes, AIStackRepair.layers(becomes))
        }
        for (pair in file.getValue("formulas").jsonArray.map { it.jsonArray }) assertEquals(pair[1].jsonPrimitive.content, AIStackRepair.names(pair[0].jsonPrimitive.content))
    }

    private fun luminance(hex: String): Double {
        fun channel(start: Int): Double {
            val value = hex.substring(start, start + 2).toInt(16) / 255.0
            return if (value <= 0.03928) value / 12.92 else Math.pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(1) + 0.7152 * channel(3) + 0.0722 * channel(5)
    }

    /** Two habits with one name stay two habits, whatever they are called and wherever they stand (H03). */
    @Test
    fun renamingAndReorderingKeepEachHabitsDays() {
        val widget = design("daily-habits")
        val start = Instant.parse("2026-10-21T09:00:00Z")
        val texts = mapOf("walkName" to "Water", "waterName" to "Water")
        val renamed = widget.spec.copy(fields = widget.spec.fields.map { field -> texts[field.key]?.let { field.copy(default = com.khaled.widgetstudio.spec.LText.Plain(it)) } ?: field })
        var states = WidgetStates().run(StateTap("mine", renamed.state, "toggle walk"), start, zone)
        states = states.run(StateTap("mine", renamed.state, "toggle walk"), start.plusSeconds(86_400), zone)
        val reordered = renamed.copy(state = renamed.state.reversed(), layers = renamed.layers.reversed())
        states = WidgetStates.parse(states.toJson())
        val resolver = BindingResolver(reordered, context(states, start.plusSeconds(86_400), "en", widget))
        assertEquals("Water: 2, Water: 0", resolver.render("{{field.walkName}}: {{state.walk.streak}}, {{field.waterName}}: {{state.water.streak}}"))
        assertEquals("3", resolver.render("{{state.pending}}"))
    }
}
