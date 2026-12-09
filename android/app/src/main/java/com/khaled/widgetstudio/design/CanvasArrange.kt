package com.khaled.widgetstudio.design

import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.Layer
import kotlin.math.abs

/** ADR-032: move, align, distribute and snap top-level layers (CanvasArrange.swift, same cases in the tests). */
object CanvasArrange {
    enum class Edge { LEFT, CENTER_X, RIGHT, TOP, CENTER_Y, BOTTOM }
    enum class Axis { HORIZONTAL, VERTICAL }

    data class Snap(val frame: Frame, val guidesX: List<Double>, val guidesY: List<Double>)

    fun align(indexes: List<Int>, edge: Edge, layers: List<Layer>, width: Double, height: Double): List<Layer> {
        val valid = indexes.filter { it in layers.indices }
        if (valid.isEmpty()) return layers
        val bounds = if (valid.size == 1) Frame(0.0, 0.0, width, height) else union(valid.map { layers[it].frame })
        return layers.mapIndexed { index, layer ->
            if (index !in valid) return@mapIndexed layer
            val f = layer.frame
            val moved = when (edge) {
                Edge.LEFT -> f.copy(x = bounds.x)
                Edge.CENTER_X -> f.copy(x = bounds.x + (bounds.w - f.w) / 2)
                Edge.RIGHT -> f.copy(x = bounds.x + bounds.w - f.w)
                Edge.TOP -> f.copy(y = bounds.y)
                Edge.CENTER_Y -> f.copy(y = bounds.y + (bounds.h - f.h) / 2)
                Edge.BOTTOM -> f.copy(y = bounds.y + bounds.h - f.h)
            }
            layer.copy(frame = clamped(rounded(moved), width, height))
        }
    }

    fun distribute(indexes: List<Int>, axis: Axis, layers: List<Layer>): List<Layer> {
        val valid = indexes.filter { it in layers.indices }
        if (valid.size < 3) return layers
        val horizontal = axis == Axis.HORIZONTAL
        val sorted = valid.sortedBy { if (horizontal) layers[it].frame.x else layers[it].frame.y }
        val frames = sorted.map { layers[it].frame }
        fun size(f: Frame) = if (horizontal) f.w else f.h
        fun start(f: Frame) = if (horizontal) f.x else f.y
        val span = start(frames.last()) + size(frames.last()) - start(frames.first())
        val gap = (span - frames.sumOf(::size)) / (frames.size - 1)
        val result = layers.toMutableList()
        var position = start(frames.first())
        sorted.zip(frames).forEach { (index, frame) ->
            val value = Math.round(position * 2) / 2.0
            result[index] = result[index].copy(frame = if (horizontal) frame.copy(x = value) else frame.copy(y = value))
            position += size(frame) + gap
        }
        return result
    }

    fun snap(frame: Frame, others: List<Frame>, width: Double, height: Double, threshold: Double = 4.0): Snap {
        val xs = listOf(0.0, width / 2, width) + others.flatMap { listOf(it.x, it.x + it.w / 2, it.x + it.w) }
        val ys = listOf(0.0, height / 2, height) + others.flatMap { listOf(it.y, it.y + it.h / 2, it.y + it.h) }
        var result = clamped(frame, width, height)
        val (dx, gx) = best(listOf(result.x, result.x + result.w / 2, result.x + result.w), xs, threshold)
        val (dy, gy) = best(listOf(result.y, result.y + result.h / 2, result.y + result.h), ys, threshold)
        result = clamped(rounded(result.copy(x = result.x + dx, y = result.y + dy)), width, height)
        return Snap(result, listOfNotNull(gx), listOfNotNull(gy))
    }

    private fun best(points: List<Double>, lines: List<Double>, threshold: Double): Pair<Double, Double?> {
        var shift = 0.0
        var line: Double? = null
        var distance = threshold + 0.0001
        for (point in points) for (candidate in lines) {
            if (abs(candidate - point) < distance) {
                distance = abs(candidate - point); shift = candidate - point; line = candidate
            }
        }
        return shift to line
    }

    fun moved(frame: Frame, dx: Double, dy: Double, width: Double, height: Double) = clamped(frame.copy(x = frame.x + dx, y = frame.y + dy), width, height)

    fun resized(frame: Frame, dw: Double, dh: Double, width: Double, height: Double): Frame =
        rounded(frame.copy(w = (frame.w + dw).coerceAtLeast(4.0).coerceAtMost(width - frame.x), h = (frame.h + dh).coerceAtLeast(4.0).coerceAtMost(height - frame.y)))

    fun clamped(frame: Frame, width: Double, height: Double): Frame {
        val w = frame.w.coerceIn(0.0, width)
        val h = frame.h.coerceIn(0.0, height)
        return Frame(frame.x.coerceIn(0.0, width - w), frame.y.coerceIn(0.0, height - h), w, h)
    }

    private fun rounded(f: Frame): Frame {
        fun half(v: Double) = Math.round(v * 2) / 2.0
        return Frame(half(f.x), half(f.y), half(f.w), half(f.h))
    }

    private fun union(frames: List<Frame>): Frame {
        val minX = frames.minOf { it.x }
        val minY = frames.minOf { it.y }
        return Frame(minX, minY, frames.maxOf { it.x + it.w } - minX, frames.maxOf { it.y + it.h } - minY)
    }
}

/** ADR-032: undo and redo as whole values (EditHistory in Swift). */
class EditHistory<T>(private val limit: Int = 50) {
    val past = ArrayDeque<T>()
    val future = ArrayDeque<T>()
    val canUndo get() = past.isNotEmpty()
    val canRedo get() = future.isNotEmpty()

    fun record(before: T) {
        if (past.lastOrNull() == before) return
        past.addLast(before)
        while (past.size > limit) past.removeFirst()
        future.clear()
    }

    fun undo(current: T): T? = past.removeLastOrNull()?.also { future.addLast(current) }
    fun redo(current: T): T? = future.removeLastOrNull()?.also { past.addLast(current) }
}
