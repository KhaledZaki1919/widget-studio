package com.khaled.widgetstudio.render

import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

/** ADR-035: preset outlines in a unit square (ShapePresets.swift; the tests compare a few points). */
object ShapePresets {
    fun points(kind: String, direction: String? = null): List<Pair<Double, Double>> = when (kind) {
        "heart" -> fitted((0 until 72).map { step ->
            val t = step / 72.0 * 2 * Math.PI
            16 * sin(t).pow(3) to -(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t))
        })
        "drop" -> fitted((0 until 72).map { step ->
            val t = step / 72.0 * 2 * Math.PI
            sin(t) * sin(t / 2).pow(1.5) to -cos(t)
        })
        "cross" -> {
            val a = 1.0 / 3; val b = 2.0 / 3
            listOf(a to 0.0, b to 0.0, b to a, 1.0 to a, 1.0 to b, b to b, b to 1.0, a to 1.0, a to b, 0.0 to b, 0.0 to a, a to a)
        }
        "arrow" -> listOf(0.0 to 0.3, 0.6 to 0.3, 0.6 to 0.0, 1.0 to 0.5, 0.6 to 1.0, 0.6 to 0.7, 0.0 to 0.7).map { (x, y) ->
            when (direction) {
                "left" -> 1 - x to y
                "up" -> y to 1 - x
                "down" -> y to x
                else -> x to y
            }
        }
        "semicircle" -> arc(180) { t -> (1 - cos(t)) / 2 to 1 - sin(t) }.map { turned(it, direction) }
        "quarter" -> (arc(90) { t -> sin(t) to 1 - cos(t) } + (0.0 to 1.0)).map { turned(it, direction) }
        else -> emptyList()
    }

    private fun arc(degrees: Int, at: (Double) -> Pair<Double, Double>) = (0..degrees step 5).map { at(it * Math.PI / 180) }

    /** `up` as drawn; the others turn it clockwise in the unit square. */
    private fun turned(p: Pair<Double, Double>, direction: String?): Pair<Double, Double> = when (direction) {
        "right", "bottomRight" -> 1 - p.second to p.first
        "down", "bottomLeft" -> 1 - p.first to 1 - p.second
        "left", "topLeft" -> p.second to 1 - p.first
        else -> p
    }

    private fun fitted(raw: List<Pair<Double, Double>>): List<Pair<Double, Double>> {
        val minX = raw.minOf { it.first }; val maxX = raw.maxOf { it.first }
        val minY = raw.minOf { it.second }; val maxY = raw.maxOf { it.second }
        return raw.map { (x, y) -> (x - minX) / maxOf(maxX - minX, 1e-9) to (y - minY) / maxOf(maxY - minY, 1e-9) }
    }
}
