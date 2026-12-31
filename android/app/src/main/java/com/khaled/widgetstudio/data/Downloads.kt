package com.khaled.widgetstudio.data

import android.content.Context
import android.content.SharedPreferences
import com.khaled.widgetstudio.spec.DownloadPause
import com.khaled.widgetstudio.spec.SourcePolicy
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/**
 * Every download of live data (ADR-068, Downloads.swift): one request for the same address at a time, all addresses at once,
 * the last answer kept with its time while a new one can't be had, and an address that doesn't answer left alone for a while
 * unless the user asks. The ages come from the catalog.
 */
object Downloads {
    private val running = ConcurrentHashMap<String, Mutex>()

    private fun pauses(context: Context) = context.getSharedPreferences("download-pauses", Context.MODE_PRIVATE)

    fun isPaused(context: Context, key: String, now: Long): Boolean = pause(context, key)?.isPaused(now) == true

    private fun pause(context: Context, key: String): DownloadPause? =
        pauses(context).getString(key, null)?.split(" ")?.let { parts -> DownloadPause(parts[0].toIntOrNull() ?: return null, parts.getOrNull(1)?.toLongOrNull() ?: return null) }

    fun finished(context: Context, key: String, ok: Boolean, now: Long) {
        val prefs = pauses(context)
        if (ok) {
            if (prefs.contains(key)) prefs.edit().remove(key).apply()
        } else {
            val next = DownloadPause.after(pause(context, key), now)
            prefs.edit().putString(key, "${next.failures} ${next.untilMillis}").apply()
        }
    }

    private fun parsed(raw: Any?): JSONObject? = (raw as? String)?.let { runCatching { JSONObject(it) }.getOrNull() }

    /** Asks for the `keys` that are missing or old; `fetch` gives the value without its time, or null. True when all are fresh now. */
    suspend fun refresh(context: Context, prefs: SharedPreferences, keys: Set<String>, asked: Boolean, fetch: (String) -> JSONObject?): Boolean = coroutineScope {
        val limit = SourcePolicy.fresh("market", 900) * 1000L
        keys.map { key ->
            async(Dispatchers.IO) {
                running.getOrPut(key) { Mutex() }.withLock {
                    // Read inside the lock: whoever waited finds the answer of the one before.
                    val now = System.currentTimeMillis()
                    val age = parsed(prefs.getString(key, null))?.let { now - it.optLong("fetched") }
                    if (age != null && age in 0 until (if (asked) 60_000L else limit)) return@withLock true
                    if (!asked && isPaused(context, key, now)) return@withLock false
                    val value = runCatching { fetch(key) }.getOrNull()
                    finished(context, key, value != null, now)
                    if (value != null) prefs.edit().putString(key, value.put("fetched", now).toString()).apply()
                    value != null
                }
            }
        }.awaitAll().all { it }
    }

    /** What is stored and not too old to stand in, by key. */
    fun stored(prefs: SharedPreferences, now: Long): Map<String, JSONObject> {
        val keep = SourcePolicy.keep("market", 86_400) * 1000L
        return prefs.all.mapNotNull { (key, raw) -> parsed(raw)?.takeIf { now - it.optLong("fetched") in 0 until keep }?.let { key to it } }.toMap()
    }

    /** When the oldest of `keys` was fetched; null when none is stored. */
    fun oldest(prefs: SharedPreferences, keys: Set<String>, now: Long): Long? = stored(prefs, now).filterKeys { it in keys }.values.minOfOrNull { it.optLong("fetched") }
}
