package com.khaled.widgetstudio

import com.khaled.widgetstudio.data.LiveActivity
import com.khaled.widgetstudio.spec.Family
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** ADR-031: the Live Activity values and the Lock Screen sizes (StudioActivityTests.swift). */
class LiveActivityTest {
    @Test fun timerEndsAfterItsMinutes() {
        val now = 1_000_000_000L
        val state = LiveActivity.State.timer(25, "Focus", now)
        assertEquals(now + 1_500_000L, state.end)
        assertEquals(0.0, state.progress(now), 1e-9)
        assertEquals(0.5, state.progress(now + 750_000L), 1e-9)
        assertEquals(1.0, state.progress(now + 9_999_999L), 1e-9)
    }

    @Test fun stopwatchHasNoProgress() {
        val state = LiveActivity.State(LiveActivity.Kind.STOPWATCH, "", 0L, null)
        assertEquals(0.0, state.progress(60_000L), 1e-9)
        assertFalse(state.countsDown)
    }

    @Test fun lockScreenSizesParse() {
        assertEquals(Family.CIRCULAR, Family.of("circular"))
        assertEquals(Family.RECTANGULAR, Family.of("rectangular"))
        assertEquals(Family.INLINE, Family.of("inline"))
        assertTrue(Family.INLINE.isLockScreen)
        assertFalse(Family.XLARGE.isLockScreen)
    }
}
