package com.khaled.widgetstudio

import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.render.edgeScale
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** ADR-051, the twin of EdgeToEdgeTests.swift: imported designs reach the widget's edges. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class EdgeToEdgeTest {
    private fun rect(x: Int, y: Int, w: Int, h: Int) = """{"type":"shape","kind":"rect","fill":"#FFFFFF","frame":{"x":$x,"y":$y,"w":$w,"h":$h}}"""

    private fun spec(card: String, vararg layers: String) = ExternalAI.importWidget(
        """{"specVersion":2,"name":{"en":"Hills","ar":"تلال"},"family":"large","theme":"dark",$card
        "palette":{"bg":"#101418","fg":"#F5F5F5","accent":"#FF5A36"},"background":{"type":"solid","color":"@bg"},"fields":[],
        "layers":[${layers.joinToString(",")}]}""",
    ).spec

    @Test
    fun aSquareCardFillsTheLargeCanvas() {
        val spec = spec(""""card":{"shape":"roundedRect","aspect":1},""", rect(0, 0, 364, 200), rect(0, 200, 364, 164))
        val (top, bottom) = spec.layers.map { it.frame }
        assertEquals(382.0, bottom.y + bottom.h, 0.01)
        assertEquals(top.h, bottom.y, 0.01)
        assertNotNull(edgeScale(spec, 372f, 372f))
        assertNull(edgeScale(spec, 372f, 580f))
    }

    @Test
    fun aSmallGapIsClosedAndAMarginIsKept() {
        val gap = spec("", rect(0, 0, 364, 150), rect(1, 150, 362, 215)).layers[1].frame
        assertEquals(382.0, gap.y + gap.h, 0.01)
        assertEquals(340.0, spec("", rect(12, 12, 340, 358)).layers[0].frame.w, 0.01)
        assertEquals(300.0, spec("", rect(0, 0, 364, 300)).layers[0].frame.h, 0.01)
        assertEquals(366.0, spec("", rect(0, 0, 364, 366), rect(0, 366, 364, 16)).layers[0].frame.h, 0.01)
    }
}
