package com.khaled.widgetstudio.spec

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

/**
 * Calculated variables (ADR-059, StateMath.swift): prefix operations over other variables, their readings and plain numbers,
 * such as `max 0 (sub cups.goal cups)` or `left water walk read`. Data only; every edge is checked before anything runs,
 * and an `if` then calculates only the branch it takes.
 */
object StateMath {
    sealed class Node {
        data class Number(val value: Double) : Node()
        /** A variable, or one reading of it (`cups.goal`). */
        data class Reference(val key: String, val reading: String) : Node()
        data class Call(val name: String, val arguments: List<Node>) : Node()
    }

    private const val MAX_BYTES = 256
    private const val MAX_NODES = 48
    private const val MAX_DEPTH = 8

    /** How many operands each operation takes. */
    val operations: Map<String, IntRange> = buildMap {
        for (name in listOf("add", "sub", "mul", "div", "mod", "gt", "gte", "lt", "lte", "eq", "neq")) put(name, 2..2)
        for (name in listOf("and", "or")) put(name, 2..24)
        for (name in listOf("not", "round", "floor", "ceil", "abs")) put(name, 1..1)
        for (name in listOf("sum", "avg", "min", "max", "left", "count")) put(name, 1..24)
        put("if", 3..3)
    }

    private val decimal = Regex("-?[0-9]+(\\.[0-9]+)?")

    /** Plain decimals only, so both platforms read the same numbers. */
    fun number(text: String): Double? = text.takeIf(decimal::matches)?.toDouble()?.takeIf { abs(it) <= StateProgram.LIMIT }

    fun parse(formula: String): Node? {
        if (formula.toByteArray().size > MAX_BYTES) return null
        val tokens = mutableListOf<String>()
        for (word in formula.split(" ").filter { it.isNotEmpty() }) {
            var rest = word
            while (rest.startsWith("(")) { tokens += "("; rest = rest.drop(1) }
            var closing = 0
            while (rest.endsWith(")")) { closing += 1; rest = rest.dropLast(1) }
            if (rest.isNotEmpty()) tokens += rest
            repeat(closing) { tokens += ")" }
        }
        if (tokens.size > MAX_NODES * 2) return null
        var position = 0
        var nodes = 0
        /** The operands up to the end of this operation. */
        fun call(depth: Int): Node? {
            val name = tokens.getOrNull(position) ?: return null
            val allowed = operations[name] ?: return null
            if (depth > MAX_DEPTH) return null
            position += 1
            val arguments = mutableListOf<Node>()
            while (position < tokens.size && tokens[position] != ")") {
                nodes += 1
                if (nodes > MAX_NODES) return null
                val token = tokens[position]
                if (token == "(") {
                    position += 1
                    arguments += call(depth + 1) ?: return null
                    if (tokens.getOrNull(position) != ")") return null
                } else {
                    arguments += number(token)?.let { Node.Number(it) } ?: reference(token) ?: return null
                }
                position += 1
            }
            return if (arguments.size in allowed) Node.Call(name, arguments) else null
        }
        return call(1).takeIf { position == tokens.size }
    }

    private fun reference(text: String): Node? {
        val parts = text.split(".")
        if (parts.size !in 1..2 || !StateProgram.isKey(parts[0])) return null
        if (parts.size == 2 && StateReading.kind(parts[1]) != StateReading.Kind.NUMBER) return null
        return Node.Reference(parts[0], parts.getOrNull(1).orEmpty())
    }

    /** Every (variable, reading) a formula names, in every branch. */
    fun references(node: Node): List<Node.Reference> = when (node) {
        is Node.Number -> emptyList()
        is Node.Reference -> listOf(node)
        is Node.Call -> node.arguments.flatMap(::references)
    }

    /** What is wrong with a widget's formulas before anything runs: variable index to message. */
    fun problems(variables: List<StateVariable>): List<Pair<Int, String>> {
        val problems = mutableListOf<Pair<Int, String>>()
        val edges = mutableMapOf<String, List<String>>()
        variables.forEachIndexed { index, variable ->
            val formula = variable.formula ?: return@forEachIndexed
            val node = parse(formula)
            if (node == null) {
                problems += index to "write one operation and its values, like \"sub cups.goal cups\" or \"max 0 (sub 8 cups)\"; operations: ${operations.keys.sorted().joinToString(" ")}"
                return@forEachIndexed
            }
            val references = references(node)
            for (reference in references) {
                val target = variables.firstOrNull { it.key == reference.key }
                if (target == null) problems += index to "\"${reference.key}\" is missing from \"state\""
                else StateReading.problem(reference.reading, target)?.let { problems += index to it }
            }
            edges[variable.key] = references.map { it.key }
        }
        val done = mutableSetOf<String>()
        fun cycles(key: String, path: Set<String>): Boolean {
            if (key in path) return true
            val next = edges[key]
            if (key in done || next == null) return false
            if (next.any { cycles(it, path + key) }) return true
            done += key
            return false
        }
        variables.forEachIndexed { index, variable ->
            if (variable.key in edges && cycles(variable.key, emptySet())) problems += index to "\"${variable.key}\" depends on itself"
        }
        return problems
    }

    /** The value of [node]; [read] answers a reference. null when an operand is missing or a result is out of range. */
    fun value(node: Node, read: (String, String) -> Double?): Double? = when (node) {
        is Node.Number -> node.value
        is Node.Reference -> read(node.key, node.reading)?.let(::bounded)
        is Node.Call -> if (node.name == "if") {
            value(node.arguments[0], read)?.let { test -> value(node.arguments[if (test != 0.0) 1 else 2], read) }
        } else {
            val values = node.arguments.map { argument ->
                val value = value(argument, read)
                // Something with a goal is done at its goal: 2 cups of 8 are still left.
                val goal = if (node.name == "left" || node.name == "count") (argument as? Node.Reference)?.takeIf { it.reading.isEmpty() }?.let { read(it.key, "goal") } else null
                if (value != null && goal != null && goal > 0) flag(value >= goal) else value
            }
            if (values.any { it == null }) null else calculate(node.name, values.filterNotNull())?.let(::bounded)
        }
    }

    private fun bounded(value: Double): Double? = value.takeIf { it.isFinite() && abs(it) <= StateVariable.DATE_LIMIT }

    private fun flag(value: Boolean) = if (value) 1.0 else 0.0

    /** Dividing by zero gives zero: a widget shows "0", never a broken value. */
    private fun calculate(name: String, values: List<Double>): Double? {
        val a = values[0]
        val b = values.getOrElse(1) { 0.0 }
        return when (name) {
            "add", "sum" -> values.sum()
            "avg" -> values.sum() / values.size
            "min" -> values.min()
            "max" -> values.max()
            "left" -> values.count { it == 0.0 }.toDouble()
            "count" -> values.count { it != 0.0 }.toDouble()
            "round" -> floor(a + 0.5)
            "floor" -> floor(a)
            "ceil" -> ceil(a)
            "abs" -> abs(a)
            "not" -> flag(a == 0.0)
            "and" -> flag(values.all { it != 0.0 })
            "or" -> flag(values.any { it != 0.0 })
            "sub" -> a - b
            "mul" -> a * b
            "div" -> if (b == 0.0) 0.0 else a / b
            "mod" -> if (b == 0.0) 0.0 else a - b * floor(a / b)
            "gt" -> flag(a > b)
            "gte" -> flag(a >= b)
            "lt" -> flag(a < b)
            "lte" -> flag(a <= b)
            "eq" -> flag(a == b)
            "neq" -> flag(a != b)
            else -> null
        }
    }
}
