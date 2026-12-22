package com.khaled.widgetstudio

import com.khaled.widgetstudio.data.Feeds
import com.khaled.widgetstudio.spec.MoonPhase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.Instant

/** ADR-034: the same cases as FeedDataTests.swift and MoonPhaseTests.swift. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class FeedsTest {
    @Test fun jsonPath() {
        val json = """{"items":[{"price":42.5,"name":"A"},{"price":7}],"ok":true}"""
        assertEquals("42.5", Feeds.parse(json, "items.0.price")?.value)
        assertEquals("7", Feeds.parse(json, "items.1.price")?.value)
        assertEquals("A", Feeds.parse(json, "items.0.name")?.value)
        assertEquals("true", Feeds.parse(json, "ok")?.value)
        assertNull(Feeds.parse(json, "items.9.price")?.value)
        assertEquals("12", Feeds.parse("12", null)?.value)
    }

    @Test fun csvCell() {
        val csv = "name,value\n\"Gold\",2350.1\nSilver,28\n"
        assertEquals("2350.1", Feeds.parse(csv, "2,2")?.value)
        assertEquals("Silver", Feeds.parse(csv, "3,1")?.value)
        assertEquals("name", Feeds.parse(csv, null)?.value)
    }

    @Test fun rssAndAtomTitles() {
        val rss = "<rss><channel><title>Site</title><item><title><![CDATA[First &amp; best]]></title></item><item><title>Second</title></item></channel></rss>"
        assertEquals(listOf("First & best", "Second"), Feeds.parse(rss, null)?.titles)
        val atom = """<feed xmlns="http://www.w3.org/2005/Atom"><entry><title type="text">A</title></entry><entry><title>B</title></entry><entry><title>C</title></entry><entry><title>D</title></entry></feed>"""
        assertEquals(listOf("A", "B", "C"), Feeds.parse(atom, null)?.titles)
    }

    @Test fun moonPhases() {
        assertEquals(4, MoonPhase(Instant.parse("2024-01-25T18:00:00Z")).index)
        assertTrue(MoonPhase(Instant.parse("2024-01-25T18:00:00Z")).illumination > 0.97)
        assertEquals(0, MoonPhase(Instant.parse("2024-02-09T23:00:00Z")).index)
        assertEquals("moonphase.first.quarter", MoonPhase(Instant.parse("2024-02-16T15:00:00Z")).symbol)
        assertTrue(MoonPhase(Instant.ofEpochSecond(MoonPhase.REFERENCE - 86_400)).age > 28)
    }
}

/** ADR-035: the same cases as ShapePresetsTests.swift, plus the gauge and timeline fields round trip. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class ShapePresetsTest {
    @Test fun presetsFillTheUnitSquare() {
        for (kind in listOf("heart", "drop", "arrow", "cross")) {
            val points = com.khaled.widgetstudio.render.ShapePresets.points(kind)
            assertTrue(kind, points.size >= 7)
            assertEquals(kind, 0.0, points.minOf { it.first }, 1e-6)
            assertEquals(kind, 1.0, points.maxOf { it.first }, 1e-6)
            assertEquals(kind, 1.0, points.maxOf { it.second }, 1e-6)
        }
        assertEquals(0.5 to 0.0, com.khaled.widgetstudio.render.ShapePresets.points("arrow", "up")[3])
        assertEquals(0.0 to 0.5, com.khaled.widgetstudio.render.ShapePresets.points("arrow", "left")[3])
    }

    @Test fun partsOfACircle() {
        val presets = com.khaled.widgetstudio.render.ShapePresets
        for (kind in listOf("semicircle", "quarter")) for (direction in listOf("up", "right", "down", "left")) {
            val points = presets.points(kind, direction)
            assertEquals(0.0, points.minOf { it.first }, 1e-6); assertEquals(1.0, points.maxOf { it.first }, 1e-6)
            assertEquals(0.0, points.minOf { it.second }, 1e-6); assertEquals(1.0, points.maxOf { it.second }, 1e-6)
        }
        assertEquals(listOf(0.0 to 1.0, 0.0 to 0.0, 1.0 to 0.0, 1.0 to 1.0), listOf("up", "right", "down", "left").map { presets.points("quarter", it).last() })
    }

    /** ADR-042 repairs; same cases as ExternalAITests.swift. */
    @Test fun repliesAreRepaired() {
        fun parse(text: String) = kotlinx.serialization.json.Json.parseToJsonElement(text)
        val fixed = com.khaled.widgetstudio.ai.AIWidgetParser.cleanedLayers(parse("""[
            {"type":"text","value":"{{weather.temp}}°","case":"none","path":{"arc":null,"start":null}},
            {"type":"text","value":"{{time.words}}","case":"lower","live":{"kind":"time"}},
            {"type":"text","value":"{{time.hh}}:{{time.mm}}","live":{"kind":"time"},"path":{"arc":40}},
            {"type":"dotGrid","rows":9,"cols":10,"mask":"weather","values":"1"},
            {"type":"stack","axis":"vertical","columns":1,"children":[{"type":"text","value":"Mo","frame":{"w":20,"h":12}}]},
            {"type":"stack","axis":"grid","columns":3,"children":[]}]"""))
        assertEquals(parse("""[
            {"type":"text","value":"{{weather.temp}}°"},
            {"type":"text","value":"{{time.words}}","case":"lower"},
            {"type":"text","value":"{{time.hh}}:{{time.mm}}","live":{"kind":"time"},"path":{"arc":40}},
            {"type":"dotGrid","rows":9,"cols":10,"mask":"weather","values":"${"1".repeat(90)}"},
            {"type":"stack","axis":"vertical","children":[{"type":"text","value":"Mo","width":20,"height":12}]},
            {"type":"stack","axis":"grid","columns":3,"children":[]}]"""), fixed)
        assertEquals("{{week.d1.EEE}} {{week.d7.EEE}}", com.khaled.widgetstudio.ai.AIWidgetParser.dayNames("{{week.d1.EE}} {{week.d7.EEE}}"))
    }

    @Test fun volumeIsLitFromTheTopLeft() {
        val layout = com.khaled.widgetstudio.render.DotGridLayout
        assertTrue(layout.volume("circle", 0.35f, 0.3f, 1f) > 0.95f)
        assertTrue(layout.volume("circle", 0.7f, 0.8f, 1f) in 0.28f..0.6f)
        assertEquals(0.9534f, layout.volume("cloud", 0.55f, 0.3f, 1.5f), 0.005f)
    }

    @Test fun gaugeAndMarkersRoundTrip() {
        val json = """{"schemaVersion":1,"id":"t","name":{"en":"T","ar":"ت"},"family":"small","background":{"type":"solid","color":"#000000"},"layers":[
            {"type":"ring","progress":0.5,"color":"#FFFFFF","lineWidth":8,"sweep":240,"needle":"#FF0000","ticks":5,"frame":{"x":10,"y":10,"w":100,"h":100}},
            {"type":"progressBar","progress":"0.3","color":"#FFFFFF","markers":"0.25,0.5","markerColor":"#000000","frame":{"x":10,"y":120,"w":100,"h":8}},
            {"type":"shape","kind":"heart","fill":"#FF0000","frame":{"x":120,"y":10,"w":40,"h":40}}]}"""
        val spec = com.khaled.widgetstudio.spec.SpecParser.parse(json)
        val again = com.khaled.widgetstudio.spec.SpecParser.parse(com.khaled.widgetstudio.spec.SpecWriter.write(spec).toString())
        assertEquals(spec, again)
        val ring = spec.layers[0].content as com.khaled.widgetstudio.spec.LayerContent.Ring
        assertEquals(240.0, ring.sweep!!, 0.0)
        assertEquals(5, ring.ticks)
        assertEquals("0.25,0.5", (spec.layers[1].content as com.khaled.widgetstudio.spec.LayerContent.ProgressBar).markers)
        assertEquals(emptyList<String>(), com.khaled.widgetstudio.design.SpecValidator(ai = false).validate(spec))
    }
}
