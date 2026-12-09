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
