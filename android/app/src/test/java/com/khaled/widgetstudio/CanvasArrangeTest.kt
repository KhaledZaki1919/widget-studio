package com.khaled.widgetstudio

import com.khaled.widgetstudio.design.CanvasArrange
import com.khaled.widgetstudio.design.EditHistory
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.LayerEffects
import com.khaled.widgetstudio.spec.LayerShadow
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.SpecWriter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** ADR-032: the same cases as CanvasArrangeTests.swift, and effects round trips. */
class CanvasArrangeTest {
    private fun box(x: Double, y: Double, w: Double, h: Double) = Layer(Frame(x, y, w, h), null, null, null, null, LayerContent.Spacer(null))

    @Test fun oneLayerAlignsToTheCanvas() {
        var layers = listOf(box(10.0, 10.0, 50.0, 20.0))
        layers = CanvasArrange.align(listOf(0), CanvasArrange.Edge.CENTER_X, layers, 170.0, 170.0)
        assertEquals(Frame(60.0, 10.0, 50.0, 20.0), layers[0].frame)
        layers = CanvasArrange.align(listOf(0), CanvasArrange.Edge.BOTTOM, layers, 170.0, 170.0)
        assertEquals(150.0, layers[0].frame.y, 0.0)
    }

    @Test fun severalLayersAlignToTheirBounds() {
        val layers = CanvasArrange.align(listOf(0, 1), CanvasArrange.Edge.RIGHT, listOf(box(10.0, 10.0, 50.0, 20.0), box(40.0, 60.0, 100.0, 20.0)), 170.0, 170.0)
        assertEquals(90.0, layers[0].frame.x, 0.0)
        assertEquals(40.0, layers[1].frame.x, 0.0)
    }

    @Test fun distributeMakesEqualGaps() {
        val layers = CanvasArrange.distribute(listOf(2, 0, 1), CanvasArrange.Axis.HORIZONTAL, listOf(box(0.0, 0.0, 20.0, 10.0), box(30.0, 0.0, 20.0, 10.0), box(130.0, 0.0, 20.0, 10.0)))
        assertEquals(listOf(0.0, 65.0, 130.0), layers.map { it.frame.x })
    }

    @Test fun snapsToCenterAndOtherEdges() {
        val snap = CanvasArrange.snap(Frame(58.0, 101.0, 50.0, 20.0), listOf(Frame(0.0, 122.0, 30.0, 10.0)), 170.0, 170.0)
        assertEquals(60.0, snap.frame.x, 0.0)
        assertEquals(listOf(85.0), snap.guidesX)
        assertEquals(102.0, snap.frame.y, 0.0)
        assertEquals(listOf(122.0), snap.guidesY)
    }

    @Test fun movesStayInsideTheCanvas() {
        assertEquals(Frame(130.0, 0.0, 40.0, 10.0), CanvasArrange.moved(Frame(150.0, 0.0, 40.0, 10.0), 30.0, -5.0, 170.0, 170.0))
        assertEquals(Frame(150.0, 0.0, 20.0, 4.0), CanvasArrange.resized(Frame(150.0, 0.0, 10.0, 10.0), 50.0, -20.0, 170.0, 170.0))
    }

    @Test fun historyUndoesAndRedoes() {
        val history = EditHistory<Int>(limit = 2)
        history.record(1); history.record(2); history.record(3)
        assertEquals(listOf(2, 3), history.past.toList())
        assertEquals(3, history.undo(4))
        assertEquals(4, history.redo(3))
        history.record(4)
        assertFalse(history.canRedo)
    }

    @Test fun effectsRoundTrip() {
        val json = """{"schemaVersion":1,"id":"t","name":{"en":"T","ar":"ت"},"family":"small","background":{"type":"solid","color":"#000000"},
            "layers":[{"type":"text","value":"Hi","font":{"family":"system","size":14},"color":"#FFFFFF","frame":{"x":0,"y":0,"w":100,"h":20},
            "shadow":{"color":"#00000080","radius":6,"y":3},"blur":2,"blend":"screen"}]}"""
        val spec = SpecParser.parse(json)
        assertEquals(LayerEffects(LayerShadow("#00000080", 6.0, null, 3.0), 2.0, "screen"), spec.layers[0].effects)
        val again = SpecParser.parse(SpecWriter.write(spec).toString())
        assertEquals(spec.layers[0].effects, again.layers[0].effects)
        assertEquals(emptyList<String>(), com.khaled.widgetstudio.design.SpecValidator(ai = false).validate(spec))
    }
}

class WallpaperCropTest {
    @Test fun backgroundLayerIsAddedOnceAndRemoved() {
        val json = """{"schemaVersion":1,"id":"t","name":{"en":"T","ar":"ت"},"family":"small","background":{"type":"solid","color":"#000000"},
            "layers":[{"type":"text","value":"Hi","font":{"family":"system","size":14},"color":"#FFFFFF","frame":{"x":0,"y":0,"w":100,"h":20}}]}"""
        val design = com.khaled.widgetstudio.design.SavedDesign(name = "x", templateId = "t", spec = SpecParser.parse(json))
        val added = com.khaled.widgetstudio.design.WallpaperCrop.addingBackgroundLayer(design)!!
        assertEquals(2, added.spec.layers.size)
        assertTrue(com.khaled.widgetstudio.design.WallpaperCrop.hasBackground(added))
        assertEquals(2, com.khaled.widgetstudio.design.WallpaperCrop.addingBackgroundLayer(added)!!.spec.layers.size)
        assertEquals(1, com.khaled.widgetstudio.design.WallpaperCrop.removingBackground(added).spec.layers.size)
    }
}
