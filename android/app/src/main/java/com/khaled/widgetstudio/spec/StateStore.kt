package com.khaled.widgetstudio.spec

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.io.File
import java.io.FileOutputStream
import java.time.Instant
import java.time.ZoneId
import java.util.concurrent.ConcurrentHashMap

/**
 * Where the widgets' variables are kept (ADR-068, StateStore.swift): one small file for each record, so a tap reads and
 * writes its own widget only. Before, all of them stood in the preferences beside the weather and the health data, and every
 * tap wrote all of that again. [older] is that text: read for records not written since, never changed here.
 */
class StateStore(private val folder: File, private val older: () -> String?) {
    data class Result(val revision: Int, val changed: Boolean)

    private class Record(val states: WidgetStates, val revision: Int)

    /** One for each folder in the whole process: two stores on the same files would lose each other's taps. */
    private class Shared {
        /** What is on disk, so a redraw reads nothing. Only [locked] code of the record's own lock changes it. */
        val known = ConcurrentHashMap<String, Record>()
        val locks = ConcurrentHashMap<String, Any>()
    }

    private val shared = open.computeIfAbsent(folder.absolutePath) { Shared() }
    private val known get() = shared.known
    private val locks get() = shared.locks

    private fun <T> locked(scope: String, body: () -> T): T = synchronized(locks.computeIfAbsent(scope) { Any() }) { body() }

    /** One tap: read, change and written before this returns, one after the other for the same record. */
    fun run(tap: StateTap, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): Result = locked(tap.scope) {
        val before = record(tap.scope)
        val after = before.states.run(tap, now, zone)
        if (after == before.states) return@locked Result(before.revision, false)
        val next = Record(after, before.revision + 1)
        write(tap.scope, next)
        known[tap.scope] = next
        Result(next.revision, true)
    }

    fun load(scopes: Collection<String>): WidgetStates = scopes.fold(WidgetStates()) { all, scope ->
        val states = locked(scope) { record(scope) }.states
        WidgetStates(all.scopes + states.scopes, all.journal + states.journal)
    }

    /** Every record (the app's lists and previews). */
    fun load(): WidgetStates {
        val saved = folder.listFiles { file -> file.name.endsWith(SUFFIX) }.orEmpty().mapNotNull { read(it)?.states }
        val old = WidgetStates.parse(older())
        return saved.fold(old) { all, states -> WidgetStates(all.scopes + states.scopes, all.journal + states.journal) }
    }

    fun revision(scope: String): Int = locked(scope) { record(scope) }.revision

    /** The records of a removed widget that counted on its own. */
    fun forget(prefix: String) {
        for (file in folder.listFiles { file -> file.name.endsWith(SUFFIX) }.orEmpty()) {
            val scope = read(file)?.states?.scopes?.keys?.singleOrNull() ?: continue
            if (scope.startsWith(prefix)) locked(scope) {
                file.delete()
                known.remove(scope)
            }
        }
        known.keys.filter { it.startsWith(prefix) }.forEach { known.remove(it) }
    }

    private fun record(scope: String): Record = known.getOrPut(scope) {
        read(file(scope)) ?: run {
            // Counted before ADR-068, not since.
            val old = WidgetStates.parse(older())
            Record(WidgetStates(old.scopes.filterKeys { it == scope }, old.journal.filterKeys { it == scope }), 0)
        }
    }

    private fun file(scope: String) = File(folder, name(scope) + SUFFIX)

    private fun read(file: File): Record? {
        if (!file.exists()) return null
        return runCatching {
            val root = Json.parseToJsonElement(file.readText()).jsonObject
            Record(WidgetStates.parseOrNull(root.getValue("states").toString()) ?: error("states"), root.getValue("revision").jsonPrimitive.int)
        }.getOrElse {
            // Cut short, or written by a newer version: set aside once, never written over.
            val copy = File(folder, file.name + ".unreadable")
            if (!copy.exists()) runCatching { file.copyTo(copy) }
            null
        }
    }

    private fun write(scope: String, record: Record) {
        folder.mkdirs()
        val file = file(scope)
        val next = File(folder, file.name + ".new")
        val text = buildJsonObject {
            put("revision", record.revision)
            put("states", Json.parseToJsonElement(record.states.toJson()))
        }.toString()
        FileOutputStream(next).use {
            it.write(text.toByteArray())
            it.fd.sync()
        }
        // The whole new file or the whole old one, whatever happens in between.
        if (!next.renameTo(file)) {
            next.copyTo(file, overwrite = true)
            next.delete()
        }
    }

    companion object {
        private const val SUFFIX = ".state.json"
        private val open = ConcurrentHashMap<String, Shared>()

        /** For tests: the next store reads everything from its files, as a new process does. */
        internal fun endProcess() = open.clear()

        /** Ids stay readable; anything a file name can't have is escaped, and a long one is shortened with its hash. */
        fun name(scope: String): String {
            val safe = scope.map { c -> if (c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9' || c == '-' || c == '.') c.toString() else "_" + c.code.toString(16) + "_" }.joinToString("")
            if (safe.length <= 100) return safe
            var hash = -3750763034362895579L
            for (byte in scope.toByteArray()) hash = (hash xor (byte.toLong() and 0xff)) * 1099511628211L
            return safe.take(80) + "-" + java.lang.Long.toHexString(hash)
        }
    }
}
