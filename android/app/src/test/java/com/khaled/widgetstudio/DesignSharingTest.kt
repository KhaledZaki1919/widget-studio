package com.khaled.widgetstudio

import com.khaled.widgetstudio.design.ClockFormat
import com.khaled.widgetstudio.design.DesignSharing
import com.khaled.widgetstudio.design.DesignStore
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.Theme
import com.khaled.widgetstudio.ui.QrCodes
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.nio.file.Files

/** ADR-036: the same cases as DesignSharingTests.swift, the shared fixture, the bin and the stash. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class DesignSharingTest {
    private fun design(): SavedDesign {
        val spec = com.khaled.widgetstudio.spec.SpecParser.parse(File("../../ios/WidgetKitCore/Sources/WidgetKitCore/Resources/Templates/mono.countdown.trip.json").readText())
        return SavedDesign(name = "Trip", templateId = spec.id, spec = spec, fieldValues = mapOf("line1" to LText.Localized("ROME", "روما")),
            theme = Theme.LIGHT, colors = mapOf("accent" to "#FF0000"), clockFormat = ClockFormat.H24)
    }

    @Test fun designFileRoundTrip() {
        val original = design()
        val (copy, image) = DesignSharing.decode(DesignSharing.encode(original, byteArrayOf(1, 2, 3)))
        assertNotEquals(original.id, copy.id)
        assertEquals(original.spec, copy.spec)
        assertEquals(original.fieldValues, copy.fieldValues)
        assertEquals(Theme.LIGHT, copy.theme)
        assertEquals(ClockFormat.H24, copy.clockFormat)
        assertArrayEquals(byteArrayOf(1, 2, 3), image)
    }

    @Test fun qrRoundTripThroughAnImage() {
        val original = design()
        val text = DesignSharing.qrText(original)
        assertTrue(text.startsWith("WS1:") && text.length <= DesignSharing.QR_LIMIT)
        assertEquals(text, QrCodes.decode(QrCodes.encode(text)))
        val (copy, image) = DesignSharing.decodeQR(text)
        assertEquals(original.spec, copy.spec)
        assertNull(image)
    }

    @Test fun iPhoneCodesThatNeedTheirFileAreRecognized() {
        assertTrue(DesignSharing.needsFile("WS2:abc") && DesignSharing.needsFile(" WSF1:abc"))
        assertTrue(!DesignSharing.needsFile("WS1:abc") && !DesignSharing.needsFile("https://example.com"))
    }

    @Test fun backupRoundTrip() {
        val one = design()
        val two = design().copy(name = "Two")
        val restored = DesignSharing.restore(DesignSharing.backup(listOf(one, two)) { if (it.name == "Two") byteArrayOf(9) else null })
        assertEquals(listOf("Trip", "Two"), restored.designs.map { it.first.name })
        assertArrayEquals(byteArrayOf(9), restored.designs[1].second)
        assertEquals(0, restored.skipped)
    }

    @Test fun readsTheSharedFixture() {
        val bytes = File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/Sharing/design.json").readBytes()
        val (design, _) = DesignSharing.decode(bytes)
        assertEquals("Fixture", design.name)
        assertEquals(LText.Localized("Hello", "مرحبا"), design.fieldValues["title"])
    }

    @Test fun binAndStash() {
        val store = DesignStore.at(Files.createTempDirectory("store").toFile())
        val t = System.currentTimeMillis()
        val saved = store.save(design())
        store.delete(saved.id, now = t)
        assertTrue(store.designs.value.isEmpty())
        assertEquals(1, store.bin(now = t + 29 * 86_400_000L).size)
        store.restoreFromBin(saved.id)
        assertEquals(1, store.designs.value.size)
        store.delete(saved.id, now = t)
        assertTrue(store.bin(now = t + 31 * 86_400_000L).isEmpty())
        for (index in 0 until DesignStore.STASH_LIMIT + 3) store.stash(byteArrayOf(index.toByte()), now = 1_000L + index)
        val names = store.stashed()
        assertEquals(DesignStore.STASH_LIMIT, names.size)
        assertArrayEquals(byteArrayOf((DesignStore.STASH_LIMIT + 2).toByte()), store.stashedPhoto(names[0]))
    }

    /** ADR-047: a file is recognized by its content, and a design keeps its identity through it. */
    @Test
    fun sharedFilesAreRecognizedOnce() {
        val file = java.io.File("../../ios/WidgetKitCore/Tests/WidgetKitCoreTests/Fixtures/Sharing/design.json").readBytes()
        assertTrue(DesignSharing.recognizes(file) && !DesignSharing.recognizes("{\"layers\":[]}".toByteArray()) && !DesignSharing.recognizes("nope".toByteArray()))
        val first = DesignSharing.decode(file).first
        val second = DesignSharing.decode(DesignSharing.encode(first, null)).first
        assertTrue(first.id != second.id)
        assertEquals(DesignSharing.identity(first, null), DesignSharing.identity(second, null))
        assertTrue(DesignSharing.identity(first, null) != DesignSharing.identity(first, byteArrayOf(1)))
    }
}
