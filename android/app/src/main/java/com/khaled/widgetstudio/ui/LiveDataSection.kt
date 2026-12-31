package com.khaled.widgetstudio.ui

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import com.khaled.widgetstudio.design.RefreshPiece
import com.khaled.widgetstudio.spec.Capabilities
import com.khaled.widgetstudio.spec.RefreshMode
import com.khaled.widgetstudio.spec.SourcePolicy
import com.khaled.widgetstudio.spec.WidgetReads

/** Editor: how often the design asks for new data, the refresh button and marks it can carry, and what each source allows (LiveDataSection.swift, ADR-068). */
@Composable
fun LiveDataSection(state: EditorState) {
    val design = state.design
    val sources = remember(design.spec) {
        val ids = WidgetReads.of(design.spec, "").groups - setOf("field", "open", "refresh")
        Capabilities.groups.filter { it.id in ids }
    }
    if (sources.isEmpty()) return
    var noRoom by remember { mutableStateOf(false) }
    var showsSources by remember { mutableStateOf(false) }
    SectionTitle(tr("Live Data & Refresh", "البيانات المباشرة والتحديث"))
    SectionCard {
        Dropdown(tr("Updates", "التحديث"), listOf(
            RefreshMode.SMART to tr("Smart (recommended)", "ذكي (مقترح)"), RefreshMode.SAVER to tr("Energy saving", "توفير الطاقة"), RefreshMode.MANUAL to tr("Manual", "يدوي"),
        ), design.refresh ?: RefreshMode.SMART) { mode -> state.update { it.copy(refresh = mode.takeIf { chosen -> chosen != RefreshMode.SMART }) } }
        Footnote(when (design.refresh) {
            RefreshMode.SAVER -> tr("Asks at most once an hour. Clocks and taps stay as fast.", "يطلب مرة كل ساعة على الأكثر. الساعات والضغطات تظل بنفس السرعة.")
            RefreshMode.MANUAL -> tr("New data only when you tap refresh or open the app. Clocks and taps go on as usual.", "بيانات جديدة فقط عندما تضغط تحديث أو تفتح التطبيق. الساعات والضغطات تعمل كالمعتاد.")
            else -> tr("Asks for new data as often as each source can have some, about every 15 minutes in the background. Android may delay it to save battery.", "يطلب بيانات جديدة بقدر ما يتغير كل مصدر، كل 15 دقيقة تقريبًا في الخلفية. وقد يؤخره Android لتوفير البطارية.")
        })
        if (!design.spec.family.isLockScreen) {
            listOf(
                RefreshPiece.BUTTON to tr("Refresh button", "زر تحديث"), RefreshPiece.UPDATED to tr("Time of the last update", "وقت آخر تحديث"),
                RefreshPiece.STALE to tr("Sign when data is old", "علامة عندما تكون البيانات قديمة"),
            ).forEach { (piece, title) ->
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                    Text(title, modifier = Modifier.weight(1f))
                    Switch(checked = piece.isOn(design.spec), onCheckedChange = { on ->
                        val next = if (on) piece.added(design.spec) else piece.removed(design.spec)
                        noRoom = next == null
                        if (next != null) state.update { it.copy(spec = next) }
                    })
                }
            }
            if (noRoom) Text(tr("No free corner on this size for a button. Move or remove one first.", "لا يوجد ركن فاضي في هذا المقاس لزر. انقل زرًا أو احذفه أولًا."), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
        }
        TextButton(onClick = { showsSources = true }) { Text(tr("Data sources", "مصادر البيانات")) }
    }
    if (showsSources) AlertDialog(
        onDismissRequest = { showsSources = false },
        confirmButton = { TextButton(onClick = { showsSources = false }) { Text(tr("Close", "إغلاق")) } },
        title = { Text(tr("Data sources", "مصادر البيانات")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                sources.forEach { source ->
                    Text(source.title.resolved(appLanguage()), style = MaterialTheme.typography.titleSmall)
                    Footnote(how(SourcePolicy.of(source.id)?.strategy))
                }
                val language = appLanguage()
                val permissions = Capabilities.permissions(design.spec).joinToString(tr(", ", "، ")) { it.title.resolved(language) }
                if (permissions.isNotEmpty()) Footnote(tr("Permissions it needs: ", "الأذونات المطلوبة: ") + permissions)
                Footnote(tr("Offline, the last value stays with its own time, and shows as old after a while. Nothing is made up.", "من غير إنترنت تبقى آخر قيمة بوقتها، وتظهر كقديمة بعد فترة. لا نخترع أي قيمة."))
            }
        },
    )
}

@Composable
private fun how(strategy: String?): String = when (strategy) {
    "system", "calculated" -> tr("Worked out on the phone, right on time.", "تُحسب على الهاتف في وقتها.")
    "event" -> tr("At once while live updates run (Settings), else about every 15 minutes.", "فورًا عندما يعمل التحديث الحي (من الإعدادات)، وإلا كل 15 دقيقة تقريبًا.")
    "poll" -> tr("Read from the phone at each update.", "تُقرأ من الهاتف عند كل تحديث.")
    "network" -> tr("Downloaded when the last one is old enough, and when you tap refresh.", "تُنزَّل عندما تصبح الأخيرة قديمة، وعندما تضغط تحديث.")
    "user" -> tr("Changes with your tap, at once.", "تتغير بضغطتك فورًا.")
    else -> tr("Your own text; changes in the editor.", "نصك أنت، يتغير من المحرر.")
}
