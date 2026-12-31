package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.ai.AIWidgetParser
import com.khaled.widgetstudio.ai.DesignRevision
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.ai.GenerationMode
import com.khaled.widgetstudio.ai.GenerationOptions
import com.khaled.widgetstudio.ai.WidgetPrompt
import com.khaled.widgetstudio.design.LayoutRepair
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.render.Icons
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.FieldSpec
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.StateVariable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/** Making a widget from words alone, and changing a saved one by words (ADR-061), as DesignRevisionTests.swift. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class DesignRevisionTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val folder = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/WidgetState/designs")

    @Before
    fun load() {
        Icons(app.assets)
        Capabilities.load(app.assets)
    }

    private fun design(name: String): SavedDesign = ExternalAI.importWidget(File(folder, "$name.json").readText()).design("ar")
    private fun parsed(design: SavedDesign, colors: Map<String, String> = emptyMap()) = AIWidgetParser.Parsed(design.spec, colors, LayoutRepair.Clean)

    @Test
    fun wordsAloneAreTheWholeRequest() {
        val wish = "عايز أتابع شرب المياه والمشي والقراية والنوم بدري، وكل يوم أعرف فاضلي كام وآخر ست أيام"
        val request = WidgetPrompt(app.assets).request(GenerationOptions(mode = GenerationMode.DESCRIBE, size = "large", instructions = wish), null)
        assertTrue(request.images.isEmpty())
        assertTrue(wish in request.userText && "there is no image" in request.userText && "inside the image" !in request.userText)
        val long = "كوب ".repeat(200) + "النهاية"
        assertTrue("النهاية" in WidgetPrompt.userText(GenerationOptions(mode = GenerationMode.DESCRIBE, instructions = long), 0, 0))
        assertTrue("النهاية" !in WidgetPrompt.userText(GenerationOptions(instructions = long), 100, 100))
    }

    @Test
    fun aNewNameKeepsTheHistoryAndLinksStayHere() {
        val made = design("daily-habits")
        val saved = made.copy(
            spec = made.spec.copy(fields = made.spec.fields + FieldSpec("link", "url", LText.Plain("Link"), null)),
            fieldValues = mapOf("readName" to LText.Plain("كتاب الليل"), "link" to LText.Plain("https://example.com/private")),
        )
        val request = WidgetPrompt(app.assets).revisionRequest(saved, GenerationOptions(mode = GenerationMode.EDIT, size = "large", instructions = "غيّر المشي لـ المشي ساعة"))
        assertTrue("<current_spec>" in request.userText && "كتاب الليل" in request.userText && "example.com" !in request.userText)
        val reply = JsonObject(DesignRevision.written(saved) + ("differences" to JsonArray(listOf(JsonPrimitive("غيّرت الاسم"))))).toString()
        assertTrue("\"المشي\"" in reply)
        val changed = reply.replace("\"المشي\"", "\"المشي ساعة\"")
        assertEquals(listOf("غيّرت الاسم"), AIWidgetParser.differences(changed))
        val answer = AIWidgetParser.parseWidget(changed, GenerationOptions(mode = GenerationMode.EDIT, size = "large"), saved.spec.id, enforceLayout = true)
        val revision = DesignRevision.of(saved, answer, AIWidgetParser.differences(changed), "m")
        assertEquals(emptyList<String>(), revision.lost)
        assertEquals(saved.id, revision.design.id)
        assertEquals(saved.stateScope, revision.design.stateScope)
        assertEquals("المشي ساعة", revision.design.fieldValues["walkName"]?.resolved("ar"))
        assertEquals(saved.fieldValues["readName"], revision.design.fieldValues["readName"])
        assertEquals(saved.fieldValues["link"], revision.design.fieldValues["link"])
        assertEquals(saved.spec.layoutFamilies, revision.design.spec.layoutFamilies)
        assertEquals(emptyList<String>(), SpecValidator(ai = false).validate(revision.design.spec))
    }

    @Test
    fun whatWouldBeLostIsNamedAndForgottenSizesStay() {
        val saved = design("water-coffee")
        val water = design("water")
        val weekly = water.copy(spec = water.spec.copy(state = listOf(StateVariable("water", min = 0.0, max = 20.0, reset = "weekly", goal = 8.0))))
        assertEquals(listOf("water", "coffee"), DesignRevision.of(saved, parsed(weekly), emptyList(), "m").lost)
        assertEquals(emptyList<String>(), DesignRevision.lost(saved.spec.state, saved.spec.state))

        val small = water.copy(spec = water.spec.copy(sizes = emptyMap()))
        val revision = DesignRevision.of(water, parsed(small, mapOf("accent" to "#FF0000")), emptyList(), "m")
        assertEquals(listOf(Family.MEDIUM), revision.kept)
        assertEquals(water.spec.layout(Family.MEDIUM).layers, revision.design.spec.layout(Family.MEDIUM).layers)
        assertEquals("#FF0000", revision.design.colors["accent"])
        val bare = small.copy(spec = small.spec.copy(state = emptyList()))
        assertEquals(emptyList<Family>(), DesignRevision.of(water, parsed(bare), emptyList(), "m").kept)
    }

    /** Without a key: the same request for another AI, and its answer through the same checks. */
    @Test
    fun anotherAICanDoBoth() {
        val prompt = WidgetPrompt(app.assets)
        val words = ExternalAI.instructions(prompt, GenerationOptions(mode = GenerationMode.DESCRIBE, instructions = "متابع مياه هدفه ٨"))
        assertTrue("متابع مياه هدفه ٨" in words && "there is no image" in words && "The user attached an image" !in words)
        assertTrue("The user attached an image" in ExternalAI.instructions(prompt, GenerationOptions()))
        val saved = design("water")
        val request = ExternalAI.revisionRequest(prompt, saved, "خلي الهدف ١٠")
        assertTrue("خلي الهدف ١٠" in request && "<current_spec>" in request && saved.id !in request)
        val written = JsonObject(DesignRevision.written(saved) + ("differences" to JsonArray(listOf(JsonPrimitive("الهدف بقى ١٠"))))).toString()
        val goal = Regex("\"goal\":8(\\.0)?")
        assertTrue(goal.containsMatchIn(written))
        val reply = "Here it is:\n```json\n" + written.replace(goal, "\"goal\":10") + "\n```"
        val revision = ExternalAI.revision(saved, reply)
        assertEquals(10.0, revision.design.spec.state.first().goal!!, 0.0)
        assertEquals(listOf("الهدف بقى ١٠"), revision.changes)
        assertEquals(emptyList<String>(), revision.lost)
        assertEquals(ExternalAI.ImportError.NoJSON, runCatching { ExternalAI.revision(saved, "no") }.exceptionOrNull())
        assertTrue(runCatching { ExternalAI.revision(saved, reply.replace("cups += 1", "cups =+ 1")) }.exceptionOrNull() is ExternalAI.ImportError.Invalid)
    }
}
