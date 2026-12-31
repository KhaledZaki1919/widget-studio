package com.khaled.widgetstudio

import android.app.Application
import androidx.test.core.app.ApplicationProvider
import com.khaled.widgetstudio.design.DesignSharing
import com.khaled.widgetstudio.design.RefreshPiece
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.render.TapAreas
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.RefreshMode
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.TemplateLibrary
import com.khaled.widgetstudio.spec.WidgetSpec
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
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

/** The refresh pieces and the tap areas (ADR-068), on the cases iOS's `RefreshPiecesTests` and `TapAreasTests` run. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class RefreshPiecesTest {
    private val fixtures = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/Refresh")
    private val context = ApplicationProvider.getApplicationContext<Application>()

    @Before fun load() = Capabilities.load(context.assets)

    private fun json(name: String) = Json.parseToJsonElement(File(fixtures, name).readText()).jsonObject
    private fun numbers(frame: Frame) = listOf(frame.x, frame.y, frame.w, frame.h)
    private fun numbers(array: JsonArray) = array.map { it.jsonPrimitive.double }

    private fun spec(family: String, layers: JsonArray, background: JsonElement? = null): WidgetSpec = SpecParser.spec(Json.parseToJsonElement(
        """{"schemaVersion": 1, "id": "test.pieces", "name": {"en": "P", "ar": "ق"}, "family": "$family", "theme": "dark",
            "background": {"type": "solid", "color": "@bg"}, "layers": []}""").jsonObject.let { JsonObject(it + ("layers" to layers) + listOfNotNull(background?.let { b -> "background" to b })) })

    @Test fun piecesGoWhereTheyCoverLeast() {
        val cases = json("pieces.json").getValue("cases").jsonArray
        assertEquals(6, cases.size)
        for (item in cases.map { it.jsonObject }) {
            val id = item.getValue("id").jsonPrimitive.content
            val spec = spec(item.getValue("family").jsonPrimitive.content, item.getValue("layers").jsonArray, item["background"])
            for (piece in RefreshPiece.entries) {
                val expected = (item.getValue(piece.name.lowercase()) as? JsonArray)?.let(::numbers)
                val added = piece.added(spec)
                assertEquals("$id: $piece", expected, added?.layers?.last()?.frame?.let(::numbers))
                if (added != null) {
                    assertTrue(piece.isOn(added) && !piece.isOn(spec))
                    assertEquals("$id: $piece comes off whole", spec, piece.removed(added))
                    assertEquals(added, piece.added(added))
                }
            }
        }
    }

    @Test fun piecesFitEveryTemplate() {
        var placed = 0
        for (template in TemplateLibrary(context.assets).all.filterNot { it.family.isLockScreen }) {
            for (size in listOf(Family.SMALL, Family.MEDIUM, Family.LARGE)) {
                val layout = template.layout(size)
                for (piece in RefreshPiece.entries.filterNot { it.isOn(layout) }) {
                    val added = piece.added(layout) ?: continue
                    placed++
                    assertEquals(layout.layers, added.layers.take(layout.layers.size))
                    val before = SpecValidator(ai = false).validate(layout)
                    assertEquals("${template.id} $size $piece", emptyList<String>(), SpecValidator(ai = false).validate(added) - before.toSet())
                    assertEquals(layout, piece.removed(added))
                }
            }
        }
        // The same number as on iOS: the two place them alike.
        assertEquals(337, placed)
    }

    @Test fun lockScreenDesignsTakeNone() {
        for (piece in RefreshPiece.entries) assertNull(piece.added(spec("rectangular", JsonArray(emptyList()))))
    }

    @Test fun tapAreasGrowWithoutCrossing() {
        val file = json("tap-areas.json")
        val (width, height) = numbers(file.getValue("canvas").jsonArray)
        for (item in file.getValue("cases").jsonArray.map { it.jsonObject }) {
            val frames = item.getValue("frames").jsonArray.map { f -> numbers(f.jsonArray).let { Frame(it[0], it[1], it[2], it[3]) } }
            val expected = item.getValue("expected").jsonArray.map { numbers(it.jsonArray) }
            assertEquals(item.getValue("id").jsonPrimitive.content, expected, TapAreas.grown(frames, width, height, 44.0).map(::numbers))
        }
    }

    @Test fun theRefreshModeTravelsWithTheDesign() {
        val template = TemplateLibrary(context.assets).all.first()
        val design = SavedDesign.new(template, "en").copy(refresh = RefreshMode.SAVER)
        assertEquals(RefreshMode.SAVER, SavedDesign.fromJson(design.toJson()).refresh)
        assertEquals(RefreshMode.SAVER, DesignSharing.decode(DesignSharing.encode(design, null)).first.refresh)
        assertEquals(JsonPrimitive("saver"), DesignSharing.packageJson(design, null)["refresh"])
        // A design from before, or a value from a later version, is smart.
        assertNull(SavedDesign.fromJson(JsonObject(design.toJson() - "refresh")).refresh)
        assertNull(SavedDesign.fromJson(JsonObject(design.toJson() + ("refresh" to JsonPrimitive("hourly")))).refresh)
    }

    @Test fun whenTheBackgroundMayAsk() {
        val hour = 3_600_000L
        assertTrue(RefreshMode.SMART.isDue(0) && RefreshMode.SMART.isDue(null))
        assertTrue(RefreshMode.SAVER.isDue(null) && RefreshMode.SAVER.isDue(hour))
        assertFalse(RefreshMode.SAVER.isDue(15 * 60_000L))
        assertTrue("a clock set back never stops the updates", RefreshMode.SAVER.isDue(-hour))
        assertFalse(RefreshMode.MANUAL.isDue(null) || RefreshMode.MANUAL.isDue(100 * hour))
    }
}
