package com.khaled.widgetstudio.ui

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.EncodeHintType
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import com.khaled.widgetstudio.design.DesignSharing
import com.khaled.widgetstudio.design.DesignStore
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.widget.WidgetEnvironment
import com.khaled.widgetstudio.widget.Widgets
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** ADR-036: QR codes with ZXing (core only: no camera; codes are read from a photo or screenshot). */
object QrCodes {
    fun encode(text: String, size: Int = 720): Bitmap {
        val hints = mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 2, EncodeHintType.CHARACTER_SET to "UTF-8")
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size, hints)
        val pixels = IntArray(size * size) { if (matrix[it % size, it / size]) Color.BLACK else Color.WHITE }
        return Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888)
    }

    fun decode(bitmap: Bitmap): String? {
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        val source = RGBLuminanceSource(bitmap.width, bitmap.height, pixels)
        val hints = mapOf(DecodeHintType.TRY_HARDER to true)
        return runCatching { QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source)), hints).text }.getOrNull()
    }
}

private fun safeName(name: String) = name.filterNot { it in "/\\:?%*|\"<>" }.trim().take(40).ifEmpty { "widget" }

/** Shares a file from the cache's `shared` folder (file_paths.xml). */
private fun shareFile(context: Context, name: String, mime: String, write: (File) -> Unit) {
    val folder = File(context.cacheDir, "shared").apply { mkdirs() }
    val file = File(folder, name)
    write(file)
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    val send = Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

/** One file to send: a design file for one design, a backup for several (ADR-036, ADR-047). */
fun shareDesigns(context: Context, designs: List<SavedDesign>) {
    val store = DesignStore.get(context)
    val one = designs.singleOrNull()
    val name = if (one != null) safeName(one.name) + ".widgetstudio" else "WidgetStudio-${designs.size}.wsbackup"
    shareFile(context, name, "application/json") { file ->
        file.writeBytes(if (one != null) DesignSharing.encode(one, store.imageBytes(one)) else DesignSharing.backup(designs, store::imageBytes))
    }
}

/** One design: the file (with its photo), a picture of the widget, or a QR code (ADR-036). */
@Composable
fun ShareDesignDialog(design: SavedDesign, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val store = remember { DesignStore.get(context) }
    val language = appLanguage()
    val qr = remember(design) { runCatching { QrCodes.encode(DesignSharing.qrText(design)) }.getOrNull() }
    AlertDialog(onDismissRequest = onDismiss, confirmButton = { TextButton(onClick = onDismiss) { Text(tr("Done", "تم")) } }, title = { Text(design.name) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = {
                shareDesigns(context, listOf(design))
            }, modifier = Modifier.fillMaxWidth()) { Text(tr("Send the design file", "إرسال ملف التصميم")) }
            OutlinedButton(onClick = {
                shareFile(context, safeName(design.name) + ".png", "image/png") { file ->
                    val live = WidgetEnvironment.live(context)
                    val renderContext = design.renderContext(context, java.time.Instant.now(), language, live.previewSnapshot(), store.image(design), live.settings.clockFormat)
                    val bitmap = WidgetEnvironment.renderer(context).render(design.spec, renderContext, (design.spec.family.width * 3).toInt(), (design.spec.family.height * 3).toInt(), cornerRadius = 66f).bitmap
                    file.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
                }
            }, modifier = Modifier.fillMaxWidth()) { Text(tr("Send a picture of the widget", "إرسال صورة الويدجت")) }
            Footnote(tr("The design file opens in Widget Studio on Android or iPhone with its photo and the text you typed.", "يفتح ملف التصميم في Widget Studio على أندرويد أو آيفون، بصورته والنصوص التي كتبتها."))
            if (qr != null) {
                Image(qr.asImageBitmap(), contentDescription = tr("QR code", "رمز QR"), modifier = Modifier.size(220.dp).align(Alignment.CenterHorizontally))
                OutlinedButton(onClick = { shareFile(context, safeName(design.name) + "-qr.png", "image/png") { f -> f.outputStream().use { qr.compress(Bitmap.CompressFormat.PNG, 100, it) } } }, modifier = Modifier.fillMaxWidth()) {
                    Text(tr("Send the QR code", "إرسال رمز QR"))
                }
                Footnote(tr("On the other phone: Settings → Backup and sharing → Scan a QR code from a photo. The code doesn't carry your photo.", "على الهاتف الآخر: الإعدادات ← النسخ الاحتياطي والمشاركة ← مسح رمز QR من صورة. الرمز لا يحمل الصورة الشخصية."))
            } else {
                Footnote(tr("This design is too big for a QR code. Send the design file instead.", "هذا التصميم أكبر من أن يتسع في رمز QR. أرسل ملف التصميم بدلًا منه."))
            }
        }
    })
}

/** Settings → Backup and sharing (ADR-036): backup, import, QR from a photo and the bin. */
@Composable
fun BackupSection() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val store = remember { DesignStore.get(context) }
    var message by remember { mutableStateOf<String?>(null) }
    var showingBin by remember { mutableStateOf(false) }
    val added = tr("Added to My widgets: %d", "أُضيف إلى ويدجتاتي: %d")
    val skippedText = tr("Added %1\$d; skipped %2\$d that weren't valid.", "أُضيف: %1\$d، وتُخطّي %2\$d لأنه غير صالح.")
    val failed = tr("This file isn't a Widget Studio backup or design.", "هذا الملف ليس نسخة احتياطية أو تصميمًا من Widget Studio.")
    val newer = tr("This file comes from a newer version of the app. Update the app and try again.", "هذا الملف من إصدار أحدث من التطبيق. حدّث التطبيق ثم أعد المحاولة.")
    val noCode = tr("No design QR code found in this photo.", "لم يُعثر على رمز QR لتصميم في هذه الصورة.")
    val needsFile = tr("This code goes with a design file. Ask the sender for the .widgetstudio file and import that.", "هذا الرمز مرتبط بملف تصميم. اطلب من المرسل ملف ‎.widgetstudio واستورده.")
    val already = tr("Added %1\$d; %2\$d were already in My widgets.", "أُضيف: %1\$d، و%2\$d موجود بالفعل في ودجاتي.")
    fun report(error: Throwable) {
        message = if ((error as? DesignSharing.ImportException)?.reason == DesignSharing.Reason.NEWER_VERSION) newer else failed
    }
    val open = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            val bytes = withContext(Dispatchers.IO) { runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull() }
            runCatching { DesignSharing.restore(bytes ?: ByteArray(0)) }.onSuccess { restored ->
                val result = store.restoreShared(restored.designs)
                message = when {
                    restored.skipped > 0 -> String.format(skippedText, result.added.size, restored.skipped)
                    result.duplicates > 0 -> String.format(already, result.added.size, result.duplicates)
                    else -> String.format(added, result.added.size)
                }
                Widgets.updateAll(context)
            }.onFailure(::report)
        }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            val text = withContext(Dispatchers.Default) {
                context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) }?.let(QrCodes::decode)
            }
            if (text != null && DesignSharing.needsFile(text)) {
                message = needsFile
            } else if (text == null || !text.startsWith(DesignSharing.QR_PREFIX)) {
                message = noCode
            } else {
                runCatching { DesignSharing.decodeQR(text) }.onSuccess { (design, image) ->
                    val result = store.restoreShared(listOf(design to image))
                    message = if (result.duplicates > 0) String.format(already, 0, 1) else String.format(added, 1)
                    Widgets.updateAll(context)
                }.onFailure(::report)
            }
        }
    }
    SectionTitle(tr("Backup and sharing", "النسخ الاحتياطي والمشاركة"))
    SectionCard {
        Button(onClick = {
            val stamp = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
            shareFile(context, "WidgetStudio-$stamp.wsbackup", "application/json") { it.writeBytes(DesignSharing.backup(store.designs.value) { d -> store.imageBytes(d) }) }
        }, enabled = store.designs.value.isNotEmpty(), modifier = Modifier.fillMaxWidth()) { Text(tr("Export a backup of all designs", "تصدير نسخة احتياطية لكل التصاميم")) }
        OutlinedButton(onClick = { open.launch(arrayOf("*/*")) }, modifier = Modifier.fillMaxWidth()) { Text(tr("Import a backup or a design file", "استيراد نسخة احتياطية أو ملف تصميم")) }
        OutlinedButton(onClick = { pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, modifier = Modifier.fillMaxWidth()) {
            Text(tr("Scan a QR code from a photo", "مسح رمز QR من صورة"))
        }
        OutlinedButton(onClick = { showingBin = true }, modifier = Modifier.fillMaxWidth()) { Text(tr("Recently deleted", "سلة المحذوفات")) }
        message?.let { Text(it, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(top = 4.dp)) }
        Footnote(tr("A backup is one file with every design and its photo; nothing is uploaded. Imported designs are added and never replace anything.", "النسخة الاحتياطية ملف واحد فيه كل التصاميم وصورها، ولا شيء يُرفع. التصاميم المستوردة تُضاف ولا تستبدل شيئًا."))
    }
    if (showingBin) BinDialog(store) { showingBin = false }
}

@Composable
private fun BinDialog(store: DesignStore, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var entries by remember { mutableStateOf(store.bin()) }
    AlertDialog(onDismissRequest = onDismiss, confirmButton = { TextButton(onClick = onDismiss) { Text(tr("Done", "تم")) } }, title = { Text(tr("Recently deleted", "سلة المحذوفات")) }, text = {
        Column(Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState())) {
            if (entries.isEmpty()) Text(tr("No deleted designs.", "لا توجد تصاميم محذوفة."))
            entries.forEach { entry ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(entry.design.name, modifier = Modifier.weight(1f))
                    TextButton(onClick = {
                        store.restoreFromBin(entry.design.id); entries = store.bin()
                        kotlinx.coroutines.MainScope().launch { Widgets.updateAll(context) }
                    }) { Text(tr("Restore", "استعادة")) }
                    TextButton(onClick = { store.removeFromBin(entry.design.id); entries = store.bin() }) { Text(tr("Delete", "حذف"), color = MaterialTheme.colorScheme.error) }
                }
            }
            if (entries.isNotEmpty()) TextButton(onClick = { store.removeFromBin(null); entries = store.bin() }) {
                Text(tr("Delete all for good", "حذف الكل نهائيًا"), color = MaterialTheme.colorScheme.error)
            }
            Footnote(tr("Deleted designs stay here for 30 days with their photos, then go.", "تبقى التصاميم المحذوفة هنا 30 يومًا مع صورها، ثم تُحذف."))
        }
    })
}
