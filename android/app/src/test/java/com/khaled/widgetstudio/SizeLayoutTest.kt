package com.khaled.widgetstudio

import com.khaled.widgetstudio.design.SpecValidator
import com.khaled.widgetstudio.spec.Family
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.WidgetSpec
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** ADR-037: one spec with its own layout per home screen size (SizeLayoutTests.swift). */
class SizeLayoutTest {
    private val json = """
    {
      "schemaVersion": 2, "id": "test.sizes", "name": { "en": "Sizes", "ar": "مقاسات" },
      "family": "small", "theme": "dark",
      "background": { "type": "solid", "color": "#101010" },
      "layers": [
        { "type": "text", "value": "S", "font": { "family": "system", "size": 20 }, "color": "#FFFFFF", "frame": { "x": 10, "y": 10, "w": 100, "h": 30 } }
      ],
      "sizes": {
        "medium": {
          "background": { "type": "solid", "color": "#202020" },
          "layers": [
            { "type": "text", "value": "M", "font": { "family": "system", "size": 20 }, "color": "#FFFFFF", "frame": { "x": 200, "y": 10, "w": 100, "h": 30 } }
          ]
        },
        "large": {
          "layers": [
            { "type": "text", "value": "L", "font": { "family": "system", "size": 20 }, "color": "#FFFFFF", "frame": { "x": 10, "y": 300, "w": 100, "h": 30 } }
          ]
        }
      }
    }
    """

    private fun text(spec: WidgetSpec): String? = ((spec.layers.first().content as? LayerContent.Text)?.value as? LText.Plain)?.text

    @Test
    fun eachSizeHasItsOwnLayout() {
        val spec = SpecParser.parse(json)
        assertEquals(listOf(Family.SMALL, Family.MEDIUM, Family.LARGE), spec.layoutFamilies)
        assertEquals("S", text(spec.layout(Family.SMALL)))
        assertEquals("M", text(spec.layout(Family.MEDIUM)))
        assertEquals("L", text(spec.layout(Family.LARGE)))
        assertEquals("#202020", spec.layout(Family.MEDIUM).background.color)
        assertEquals("#101010", spec.layout(Family.LARGE).background.color)
        assertEquals(Family.LARGE, spec.layout(Family.XLARGE).family)
        assertTrue(spec.fits(Family.XLARGE))
        assertFalse(spec.fits(Family.CIRCULAR))
    }

    @Test
    fun roundTripsAndValidates() {
        val spec = SpecParser.parse(json)
        val again = SpecParser.spec(SpecWriter.write(spec))
        assertEquals(spec, again)
        assertEquals(emptyList<String>(), SpecValidator(ai = false).validate(spec))
        val broken = spec.copy(sizes = spec.sizes + (Family.CIRCULAR to spec.sizes.getValue(Family.LARGE)))
        assertTrue(SpecValidator(ai = false).validate(broken).any { it.startsWith("sizes.circular") })
    }

    @Test
    fun withAndWithoutLayouts() {
        val spec = SpecParser.parse(json)
        val noMedium = spec.withoutLayout(Family.MEDIUM)
        assertEquals(listOf(Family.SMALL, Family.LARGE), noMedium.layoutFamilies)
        val back = noMedium.withLayout(spec.layout(Family.MEDIUM), Family.MEDIUM)
        assertEquals("M", text(back.layout(Family.MEDIUM)))
    }
}
