package com.khaled.widgetstudio.design

import com.khaled.widgetstudio.spec.RefreshMode
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.SpecParser
import com.khaled.widgetstudio.spec.SpecWriter
import com.khaled.widgetstudio.spec.Theme
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.Base64
import java.util.UUID
import java.util.zip.Deflater
import java.util.zip.Inflater

/**
 * ADR-036: the portable design format shared with iOS (DesignSharing.swift): a design file
 * (`widgetstudio.design`), a backup (`widgetstudio.backup`) and a QR text (`WS1:` + base64url of
 * the raw-DEFLATE design JSON without the photo). Imports get a new id and are validated.
 */
object DesignSharing {
    const val DESIGN_FORMAT = "widgetstudio.design"
    const val BACKUP_FORMAT = "widgetstudio.backup"
    const val QR_PREFIX = "WS1:"
    const val QR_LIMIT = 2_200
    /** iOS codes this app can't rebuild a design from (ADR-048, ADR-050): a template or file reference, and one part of several. */
    private val FILE_QR_PREFIXES = listOf("WS2:", "WSF1:", "WSP1:")

    class ImportException(val reason: Reason, detail: String = reason.name) : Exception(detail)
    enum class Reason { NOT_WIDGET_STUDIO, NEWER_VERSION, INVALID, TOO_BIG_FOR_QR }

    private val json = Json { ignoreUnknownKeys = true }

    /** Whether these bytes are a design file or a backup, whatever a chat app renamed them to (ADR-047). */
    fun recognizes(bytes: ByteArray): Boolean = runCatching {
        json.parseToJsonElement(bytes.decodeToString()).jsonObject["format"]?.jsonPrimitive?.contentOrNull
    }.getOrNull() in listOf(DESIGN_FORMAT, BACKUP_FORMAT)

    /** The same for two copies of one design: everything but the id and the dates, so restoring twice adds nothing. */
    fun identity(design: SavedDesign, image: ByteArray?): String =
        packageJson(design, null).toString() + MessageDigest.getInstance("SHA-256").digest(image ?: ByteArray(0)).joinToString("") { "%02x".format(it) }

    fun packageJson(design: SavedDesign, image: ByteArray?): JsonObject = buildJsonObject {
        put("format", DESIGN_FORMAT)
        put("version", 1)
        put("name", design.name)
        put("templateID", design.templateId)
        put("spec", SpecWriter.write(design.spec))
        if (design.fieldValues.isNotEmpty()) put("fieldValues", JsonObject(design.fieldValues.mapValues { SpecWriter.ltext(it.value) }))
        design.theme?.let { put("theme", it.name.lowercase()) }
        if (design.colors.isNotEmpty()) put("colors", JsonObject(design.colors.mapValues { JsonPrimitive(it.value) }))
        design.clockFormat?.let { put("clockFormat", it.name.lowercase()) }
        design.refresh?.let { put("refresh", it.id) }
        image?.let { put("image", Base64.getEncoder().encodeToString(it)) }
    }

    fun encode(design: SavedDesign, image: ByteArray?): ByteArray = packageJson(design, image).toString().toByteArray()

    /** A design (new id) and its photo bytes from a design file. */
    fun decode(bytes: ByteArray, now: Long = System.currentTimeMillis()): Pair<SavedDesign, ByteArray?> {
        val o = runCatching { json.parseToJsonElement(bytes.decodeToString()).jsonObject }.getOrNull()
            ?: throw ImportException(Reason.NOT_WIDGET_STUDIO)
        return design(o, now)
    }

    private fun design(o: JsonObject, now: Long): Pair<SavedDesign, ByteArray?> {
        if (o["format"]?.jsonPrimitive?.contentOrNull != DESIGN_FORMAT) throw ImportException(Reason.NOT_WIDGET_STUDIO)
        if ((o["version"]?.jsonPrimitive?.intOrNull ?: 1) > 1) throw ImportException(Reason.NEWER_VERSION)
        val spec = runCatching { SpecParser.spec(o["spec"]!!.jsonObject) }.getOrElse { throw ImportException(Reason.INVALID, it.message ?: "spec") }
        SpecValidator(ai = false).validate(spec).firstOrNull()?.let { throw ImportException(Reason.INVALID, it) }
        val fields = (o["fieldValues"] as? JsonObject)?.mapNotNull { (key, value) ->
            when (value) {
                is JsonPrimitive -> key to LText.Plain(value.content)
                is JsonObject -> key to LText.Localized(value["en"]?.jsonPrimitive?.content ?: "", value["ar"]?.jsonPrimitive?.content ?: "")
                else -> null
            }
        }?.toMap() ?: emptyMap()
        val design = SavedDesign(
            id = UUID.randomUUID().toString(),
            name = (o["name"]?.jsonPrimitive?.contentOrNull ?: "").take(SavedDesign.MAX_NAME_LENGTH),
            templateId = o["templateID"]?.jsonPrimitive?.contentOrNull ?: spec.id,
            spec = spec,
            fieldValues = fields,
            theme = when (o["theme"]?.jsonPrimitive?.contentOrNull) { "light" -> Theme.LIGHT; "dark" -> Theme.DARK; else -> null },
            colors = (o["colors"] as? JsonObject)?.mapValues { it.value.jsonPrimitive.content } ?: emptyMap(),
            clockFormat = ClockFormat.of(o["clockFormat"]?.jsonPrimitive?.contentOrNull),
            refresh = RefreshMode.of(o["refresh"]?.jsonPrimitive?.contentOrNull),
            created = now, updated = now,
        )
        val image = o["image"]?.jsonPrimitive?.contentOrNull?.let { runCatching { Base64.getDecoder().decode(it) }.getOrNull() }
        return design to image
    }

    // QR

    fun qrText(design: SavedDesign): String {
        val deflater = Deflater(Deflater.BEST_COMPRESSION, true)
        deflater.setInput(encode(design, null))
        deflater.finish()
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        while (!deflater.finished()) out.write(buffer, 0, deflater.deflate(buffer))
        deflater.end()
        val text = QR_PREFIX + Base64.getUrlEncoder().withoutPadding().encodeToString(out.toByteArray())
        if (text.length > QR_LIMIT) throw ImportException(Reason.TOO_BIG_FOR_QR)
        return text
    }

    /** An iPhone code whose design comes only with the file sent beside it. */
    fun needsFile(text: String): Boolean = FILE_QR_PREFIXES.any { text.trim().startsWith(it) }

    fun decodeQR(text: String, now: Long = System.currentTimeMillis()): Pair<SavedDesign, ByteArray?> {
        val trimmed = text.trim()
        if (!trimmed.startsWith(QR_PREFIX)) throw ImportException(Reason.NOT_WIDGET_STUDIO)
        val compressed = runCatching { Base64.getUrlDecoder().decode(trimmed.removePrefix(QR_PREFIX)) }.getOrNull()
            ?: throw ImportException(Reason.NOT_WIDGET_STUDIO)
        val inflater = Inflater(true)
        inflater.setInput(compressed)
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(4096)
        runCatching {
            while (!inflater.finished()) {
                val count = inflater.inflate(buffer)
                if (count == 0 && (inflater.needsInput() || inflater.needsDictionary())) break
                out.write(buffer, 0, count)
            }
        }.getOrElse { throw ImportException(Reason.NOT_WIDGET_STUDIO) }
        inflater.end()
        return decode(out.toByteArray(), now)
    }

    // Backup

    fun backup(designs: List<SavedDesign>, image: (SavedDesign) -> ByteArray?): ByteArray = buildJsonObject {
        put("format", BACKUP_FORMAT)
        put("version", 1)
        put("designs", JsonArray(designs.map { packageJson(it, image(it)) }))
    }.toString().toByteArray()

    data class Restored(val designs: List<Pair<SavedDesign, ByteArray?>>, val skipped: Int)

    /** Every design of a backup (or the one design of a design file), each with a new id. */
    fun restore(bytes: ByteArray, now: Long = System.currentTimeMillis()): Restored {
        val o = runCatching { json.parseToJsonElement(bytes.decodeToString()).jsonObject }.getOrNull()
            ?: throw ImportException(Reason.NOT_WIDGET_STUDIO)
        if (o["format"]?.jsonPrimitive?.contentOrNull == BACKUP_FORMAT) {
            if ((o["version"]?.jsonPrimitive?.intOrNull ?: 1) > 1) throw ImportException(Reason.NEWER_VERSION)
            var skipped = 0
            val designs = (o["designs"] as? JsonArray).orEmpty().mapIndexedNotNull { index, element ->
                runCatching { design(element.jsonObject, now - index * 1000L) }.getOrNull() ?: run { skipped++; null }
            }
            return Restored(designs, skipped)
        }
        return Restored(listOf(design(o, now)), 0)
    }
}
