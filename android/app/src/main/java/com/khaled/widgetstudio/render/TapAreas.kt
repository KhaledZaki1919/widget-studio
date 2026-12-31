package com.khaled.widgetstudio.render

import com.khaled.widgetstudio.spec.Frame

/**
 * Where a tap counts (TapAreas.swift, ADR-068). A tap area is invisible, so a small one feels like a slow button: the tap lands
 * beside it. Small areas grow to Android's 48 dp into the free room around them, up to half way to the next one; what is drawn
 * stays the same. Twin of the Swift one; both run `Fixtures/Refresh/tap-areas.json`.
 */
object TapAreas {
    /** Android: touch targets of at least 48 × 48 dp. */
    const val LEAST_DP = 48.0

    /** [frames] in one coordinate space with the widget's [width] and [height]; [least] in the same units. */
    fun grown(frames: List<Frame>, width: Double, height: Double, least: Double): List<Frame> {
        val wide = frames.map { widened(it, width, height, least) }
        return frames.mapIndexed { index, own ->
            var left = wide[index].x
            var right = left + wide[index].w
            var top = wide[index].y
            var bottom = top + wide[index].h
            frames.forEachIndexed other@{ other, next ->
                if (other == index) return@other
                val across = maxOf(next.x - (own.x + own.w), own.x - (next.x + next.w))
                val down = maxOf(next.y - (own.y + own.h), own.y - (next.y + next.h))
                // One on top of the other: a whole-widget tap under small buttons. The later one is on top, and stays whole.
                if (maxOf(across, down) < 0) return@other
                if (across >= down) {
                    if (next.x >= own.x + own.w) right = minOf(right, own.x + own.w + across / 2) else left = maxOf(left, own.x - across / 2)
                } else if (next.y >= own.y + own.h) {
                    bottom = minOf(bottom, own.y + own.h + down / 2)
                } else {
                    top = maxOf(top, own.y - down / 2)
                }
            }
            Frame(left, top, right - left, bottom - top)
        }
    }

    private fun widened(frame: Frame, width: Double, height: Double, least: Double): Frame {
        fun side(start: Double, length: Double, limit: Double): Pair<Double, Double> {
            if (length >= least) return start to length
            val size = minOf(least, maxOf(limit, length))
            val from = minOf(maxOf(start - (size - length) / 2, 0.0), limit - size)
            // Never less than what the design has, also when it hangs over the edge.
            val low = minOf(from, start)
            return low to maxOf(from + size, start + length) - low
        }
        val (x, w) = side(frame.x, frame.w, width)
        val (y, h) = side(frame.y, frame.h, height)
        return Frame(x, y, w, h)
    }
}
