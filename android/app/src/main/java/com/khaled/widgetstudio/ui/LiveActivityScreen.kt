package com.khaled.widgetstudio.ui

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import com.khaled.widgetstudio.data.LiveActivity
import com.khaled.widgetstudio.widget.WidgetEnvironment
import java.time.Instant

/** ADR-031: Settings → Live Activity on Android, an ongoing notification that counts on its own. */
@Composable
fun LiveActivitySection() {
    val context = LocalContext.current
    val language = appLanguage()
    var kind by remember { mutableStateOf(LiveActivity.Kind.TIMER) }
    var minutes by remember { mutableStateOf("25") }
    var hours by remember { mutableStateOf("24") }
    var title by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    val prayer = remember { WidgetEnvironment.live(context).snapshot(Instant.now(), language).prayer }
    SectionTitle(tr("Live Activity", "نشاط مباشر"))
    SectionCard {
        Segmented(
            listOf(
                LiveActivity.Kind.TIMER to tr("Timer", "مؤقت"), LiveActivity.Kind.COUNTDOWN to tr("Countdown", "عد تنازلي"),
                LiveActivity.Kind.STOPWATCH to tr("Stopwatch", "إيقاف"), LiveActivity.Kind.PRAYER to tr("Prayer", "الصلاة"),
            ),
            kind, { kind = it },
        )
        when (kind) {
            LiveActivity.Kind.TIMER -> OutlinedTextField(minutes, { minutes = it.filter(Char::isDigit).take(3) }, label = { Text(tr("Minutes", "الدقائق")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            LiveActivity.Kind.COUNTDOWN -> OutlinedTextField(hours, { hours = it.filter(Char::isDigit).take(4) }, label = { Text(tr("Hours from now", "بعد كم ساعة")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            LiveActivity.Kind.STOPWATCH -> Unit
            LiveActivity.Kind.PRAYER -> Text(prayer?.nextName?.resolved(language) ?: tr("No prayer times yet: allow location first.", "لا توجد مواقيت بعد: اسمح بالموقع أولًا."))
        }
        OutlinedTextField(title, { title = it.take(40) }, label = { Text(tr("Title (optional)", "العنوان (اختياري)")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
        Row {
            TextButton(onClick = {
                val now = System.currentTimeMillis()
                fun name(fallback: String) = title.trim().ifEmpty { fallback }
                val state = when (kind) {
                    LiveActivity.Kind.TIMER -> LiveActivity.State.timer(minutes.toIntOrNull() ?: 25, name(if (language == "ar") "مؤقت" else "Timer"), now)
                    LiveActivity.Kind.COUNTDOWN -> LiveActivity.State(kind, name(if (language == "ar") "عد تنازلي" else "Countdown"), now, now + (hours.toLongOrNull() ?: 24).coerceAtLeast(1) * 3_600_000L)
                    LiveActivity.Kind.STOPWATCH -> LiveActivity.State(kind, name(if (language == "ar") "ساعة إيقاف" else "Stopwatch"), now, null)
                    LiveActivity.Kind.PRAYER -> prayer?.let { LiveActivity.State(kind, name(it.nextName.resolved(language)), now, it.nextTime.toEpochMilli()) }
                }
                message = when {
                    state == null -> null
                    LiveActivity.start(context, state) -> null
                    else -> if (language == "ar") "اسمح بالإشعارات للتطبيق أولًا." else "Allow notifications for the app first."
                }
            }) { Text(tr("Start", "ابدأ")) }
            TextButton(onClick = { LiveActivity.stop(context) }) { Text(tr("Stop", "أوقف")) }
        }
        message?.let { Footnote(it) }
        Footnote(tr("Shows as an ongoing notification that counts on its own.", "يظهر كإشعار دائم يعدّ الوقت وحده."))
    }
}
