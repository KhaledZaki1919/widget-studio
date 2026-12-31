package com.khaled.widgetstudio.data

import android.content.Context
import com.khaled.widgetstudio.design.DesignStore
import com.khaled.widgetstudio.spec.BindingResolver.Value
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.time.Instant

/**
 * ADR-034: custom data from the links in url fields (FeedData.swift, same cases in the tests):
 * JSON with a path after `#`, CSV with `#row,column`, or the newest three RSS/Atom titles.
 * Fetched by the refresh worker every 15 minutes at most; only the typed URL is contacted.
 */
object Feeds {
    data class Feed(val value: String?, val titles: List<String>)

    private val bindingPattern = Regex("""\{\{\s*feed\.([A-Za-z][A-Za-z0-9_]*)\.(value|title|title2|title3)\s*\}\}""")

    /** Every feed URL in the saved designs. */
    fun urls(context: Context): Set<String> = DesignStore.get(context).designs.value.flatMap { design ->
        val json = com.khaled.widgetstudio.spec.SpecWriter.write(design.spec).toString()
        val keys = bindingPattern.findAll(json).map { it.groupValues[1] }.toSet()
        design.spec.fields.filter { it.key in keys && it.type == "url" }.mapNotNull { field ->
            (design.fieldValues[field.key] ?: field.default)?.resolved("en")?.trim()?.takeIf { it.startsWith("https://", true) || it.startsWith("http://", true) }
        }
    }.toSet()

    /** True when nothing is missing or old afterwards. */
    suspend fun refresh(context: Context, asked: Boolean = false): Boolean =
        Downloads.refresh(context, context.getSharedPreferences("feeds", Context.MODE_PRIVATE), urls(context), asked) { url ->
            val parts = url.split("#", limit = 2)
            Extras.get(parts[0])?.let { body -> parse(body, parts.getOrNull(1)) }?.let { feed -> JSONObject().put("value", feed.value).put("titles", JSONArray(feed.titles)) }
        }

    fun values(context: Context, now: Instant = Instant.now()): Map<String, Value> =
        values(Downloads.stored(context.getSharedPreferences("feeds", Context.MODE_PRIVATE), now.toEpochMilli()).mapValues { (_, o) ->
            val titles = o.optJSONArray("titles")?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList()
            Feed(o.optString("value").takeIf { o.has("value") && !o.isNull("value") }, titles)
        })

    fun values(feeds: Map<String, Feed>): Map<String, Value> {
        val live = mutableMapOf<String, Value>()
        for ((url, feed) in feeds) {
            feed.value?.let { v -> live["feed.$url.value"] = v.toDoubleOrNull()?.let { Value.Number(it, v) } ?: Value.Text(v) }
            feed.titles.take(3).forEachIndexed { i, title -> live["feed.$url.title" + (if (i == 0) "" else "${i + 1}")] = Value.Text(title) }
        }
        return live
    }

    /** One response → a feed. Pure, for the tests. */
    fun parse(body: String, fragment: String?): Feed? {
        val text = body.take(512 * 1024).trim()
        if (text.startsWith("<")) {
            val titles = xmlTitles(text)
            return Feed(titles.firstOrNull(), titles)
        }
        val json = runCatching { JSONTokener(text).nextValue() }.getOrNull()
        if (json != null && text.isNotEmpty() && (json is JSONObject || json is JSONArray || json is Number || json is Boolean || (json is String && text.startsWith("\"")))) {
            return Feed(jsonValue(json, fragment ?: ""), emptyList())
        }
        return Feed(csvCell(text, fragment), emptyList())
    }

    private fun jsonValue(root: Any, path: String): String? {
        var node: Any? = root
        for (key in path.split(".").filter { it.isNotEmpty() }) {
            node = when (val n = node) {
                is JSONObject -> n.opt(key)
                is JSONArray -> key.toIntOrNull()?.let { if (it in 0 until n.length()) n.opt(it) else null }
                else -> null
            }
        }
        return when (val n = node) {
            is String -> n
            is Int, is Long -> n.toString()
            is Double -> if (n == Math.floor(n) && Math.abs(n) < 1e15) n.toLong().toString() else n.toString()
            is Number -> n.toString()
            is Boolean -> n.toString()
            else -> null
        }
    }

    private fun csvCell(text: String, fragment: String?): String? {
        val numbers = (fragment ?: "1,1").split(",").mapNotNull { it.trim().toIntOrNull() }
        val row = ((numbers.getOrNull(0) ?: 1) - 1).coerceAtLeast(0)
        val column = ((numbers.getOrNull(1) ?: 1) - 1).coerceAtLeast(0)
        val lines = text.lines().filter { it.isNotEmpty() }
        val cells = lines.getOrNull(row)?.split(",")?.map { it.trim().trim('"') } ?: return null
        return cells.getOrNull(column)
    }

    private fun xmlTitles(xml: String): List<String> {
        val titles = mutableListOf<String>()
        var rest = xml
        while (titles.size < 3) {
            val item = listOf(rest.indexOf("<item"), rest.indexOf("<entry")).filter { it >= 0 }.minOrNull() ?: break
            rest = rest.substring(item + 5)
            val open = rest.indexOf("<title").takeIf { it >= 0 } ?: break
            val start = rest.indexOf(">", open).takeIf { it >= 0 } ?: break
            val close = rest.indexOf("</title>", start).takeIf { it >= 0 } ?: break
            var title = rest.substring(start + 1, close).replace("<![CDATA[", "").replace("]]>", "")
            for ((entity, character) in listOf("&amp;" to "&", "&lt;" to "<", "&gt;" to ">", "&quot;" to "\"", "&#39;" to "'", "&apos;" to "'")) title = title.replace(entity, character)
            titles += title.trim()
            rest = rest.substring(close + 8)
        }
        return titles
    }
}
