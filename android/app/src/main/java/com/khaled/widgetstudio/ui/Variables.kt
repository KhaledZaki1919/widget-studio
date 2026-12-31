package com.khaled.widgetstudio.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.khaled.widgetstudio.ai.AIError
import com.khaled.widgetstudio.ai.DesignRevision
import com.khaled.widgetstudio.ai.ExternalAI
import com.khaled.widgetstudio.ai.GeminiSettings
import com.khaled.widgetstudio.ai.GenerationMode
import com.khaled.widgetstudio.ai.WidgetGenerator
import com.khaled.widgetstudio.ai.WidgetPrompt
import com.khaled.widgetstudio.design.SavedDesign
import com.khaled.widgetstudio.design.StateEditing
import com.khaled.widgetstudio.spec.LText
import com.khaled.widgetstudio.spec.LayerContent
import com.khaled.widgetstudio.spec.StateMath
import com.khaled.widgetstudio.spec.StateProgram
import com.khaled.widgetstudio.spec.StateVariable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * What the widget remembers (ADR-062, VariablesView.swift): its variables with their goals and when they start over, adding one
 * more, putting back one that was taken out, its buttons, and trying them on the preview without touching the saved days.
 */
@Composable
fun VariablesCards(state: EditorState, nameField: @Composable (String) -> Unit) {
    val language = appLanguage()
    val design = state.design
    val variables = design.spec.state
    val list = StateEditing.list(design.spec).orEmpty()
    var opened by remember { mutableStateOf<String?>(null) }
    var adding by remember { mutableStateOf(false) }
    var copying by remember { mutableStateOf<String?>(null) }
    var noRoom by remember { mutableStateOf(false) }
    SectionTitle(tr("What it remembers", "ما يتذكره الويدجت"))
    SectionCard {
        variables.forEachIndexed { index, variable ->
            if (index > 0) HorizontalDivider()
            Row(Modifier.fillMaxWidth().clickable { opened = if (opened == variable.key) null else variable.key }.padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(StateEditing.name(variable.key, design, language))
                    Text(kindTitle(variable), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                variable.goal?.let { Text(plain(it), color = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
            if (opened == variable.key) VariableDetail(state, index, variable, list, nameField) { opened = null }
        }
        TextButton(onClick = { adding = true }) { Text("+ " + tr("Add", "إضافة")) }
        DropdownMenu(expanded = adding, onDismissRequest = { adding = false }) {
            list.lastOrNull()?.let { key ->
                val name = StateEditing.name(key, design, language)
                DropdownMenuItem(text = { Text(tr("Another like “$name”", "واحدة أخرى مثل «$name»")) }, onClick = { adding = false; copying = key })
            }
            StateVariable.kinds.forEach { kind ->
                DropdownMenuItem(text = { Text(kindTitle(kind)) }, onClick = {
                    adding = false
                    state.update { it.copy(spec = it.spec.copy(state = it.spec.state + StateEditing.make(kind, it.spec))) }
                })
            }
        }
        if (variables.isNotEmpty()) {
            if (state.trial == null) OutlinedButton(onClick = state::startTrial, modifier = Modifier.fillMaxWidth()) { Text(tr("Try the buttons on the preview", "جرّب الأزرار على المعاينة")) }
            else Row(Modifier.fillMaxWidth()) {
                TextButton(onClick = state::tryNextDay) { Text(tr("Go to the next day", "انتقل إلى اليوم التالي")) }
                TextButton(onClick = state::endTrial) { Text(tr("Stop trying", "إنهاء التجربة")) }
            }
        }
    }
    Footnote(if (state.trial != null) tr("Tap the preview above. This is a copy to try; your saved days don't change.", "اضغط على المعاينة بالأعلى. هذه نسخة للتجربة ولا تغيّر أيامك المسجلة.")
        else tr("Counters, habits and timers the widget keeps by itself. Changing a name, a goal or the order never touches the saved days.", "عدّادات وعادات ومؤقتات يحفظها الويدجت بنفسه. تغيير الاسم أو الهدف أو الترتيب لا يمس الأيام المسجلة."))
    if (design.shelf.isNotEmpty()) {
        SectionTitle(tr("Taken out", "أُزيل"))
        SectionCard {
            design.shelf.forEach { item ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(item.name.resolved(language), modifier = Modifier.weight(1f))
                    TextButton(onClick = {
                        val restored = StateEditing.restoring(item.variable.key, state.design)
                        if (restored == null) noRoom = true else state.update { restored }
                    }) { Text(tr("Put back", "إرجاع")) }
                }
            }
        }
        Footnote(tr("Putting one back brings its saved days back.", "إرجاع أي منها يعيد أيامه المسجلة."))
    }
    StateTaps(state)
    copying?.let { key ->
        var name by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { copying = null },
            title = { Text(tr("Add to the list", "إضافة إلى القائمة")) },
            text = { OutlinedTextField(name, { name = it.take(40) }, label = { Text(tr("Its name", "اسمها")) }, singleLine = true) },
            confirmButton = {
                TextButton(enabled = name.isNotBlank(), onClick = {
                    val addition = StateEditing.adding(key, LText.Plain(name.trim()), state.design.spec)
                    if (addition == null) noRoom = true else state.update { it.copy(spec = addition.spec) }
                    copying = null
                }) { Text(tr("Add", "إضافة")) }
            },
            dismissButton = { TextButton(onClick = { copying = null }) { Text(tr("Cancel", "إلغاء")) } },
        )
    }
    if (noRoom) AlertDialog(
        onDismissRequest = { noRoom = false },
        title = { Text(tr("There's no room", "لا توجد مساحة")) },
        text = { Text(tr("No size has room for another row that is easy to tap. Take one out, or change the widget by words so it is laid out again.", "لا يتسع أي مقاس لصف جديد يسهل الضغط عليه. احذف واحدًا، أو اطلب التغيير بالكلام ليُعاد ترتيب التصميم.")) },
        confirmButton = { TextButton(onClick = { noRoom = false }) { Text(tr("OK", "حسنًا")) } },
    )
}

@Composable
private fun kindTitle(kind: String): String = when (kind) {
    "flag" -> tr("Habit (done or not)", "عادة (تمت أو لا)")
    "choice" -> tr("Choice from a list", "اختيار من قائمة")
    "timer" -> tr("Timer", "مؤقت")
    "date" -> tr("Last time", "آخر مرة")
    else -> tr("Counter", "عدّاد")
}

@Composable
private fun kindTitle(variable: StateVariable): String = if (variable.formula == null) kindTitle(variable.kind) else tr("Calculated", "حساب تلقائي")

private fun plain(value: Double): String = value.toString().removeSuffix(".0")

/** A number that is written freely and applied while it reads as one; empty clears an [optional] one. */
@Composable
private fun NumberField(label: String, value: Double?, optional: Boolean = true, onChange: (Double?) -> Unit) {
    var text by remember(label) { mutableStateOf(value?.let(::plain).orEmpty()) }
    // An undo changes the value from outside.
    if (text.toDoubleOrNull() != value && !(text.isEmpty() && value == null) && text.toDoubleOrNull() != null) text = value?.let(::plain).orEmpty()
    OutlinedTextField(text, { typed ->
        text = typed
        val number = typed.trim().toDoubleOrNull()?.takeIf { it.isFinite() }
        if (number != null || (optional && typed.isBlank())) onChange(number)
    }, label = { Text(label) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), modifier = Modifier.fillMaxWidth())
}

@Composable
private fun VariableDetail(state: EditorState, index: Int, variable: StateVariable, list: List<String>, nameField: @Composable (String) -> Unit, onGone: () -> Unit) {
    val language = appLanguage()
    val key = variable.key
    var removing by remember { mutableStateOf(false) }
    fun edit(part: String, change: (StateVariable) -> StateVariable) = state.update("state.$key.$part") { design ->
        design.copy(spec = design.spec.copy(state = design.spec.state.mapIndexed { i, item -> if (i == index) change(item) else item }))
    }
    Column(Modifier.padding(start = 8.dp, bottom = 12.dp)) {
        nameField(key)
        if (variable.formula != null) {
            OutlinedTextField(variable.formula, { text -> edit("formula") { it.copy(formula = text) } }, label = { Text(tr("Formula", "المعادلة")) }, modifier = Modifier.fillMaxWidth())
            StateMath.problems(state.design.spec.state).filter { it.first == index }.forEach { Text("⚠ ${it.second}", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
            Footnote(tr("The operation first, then its values: left water walk is how many aren't done, sub cups.goal cups is what is left.", "العملية أولًا ثم قيمها، مثل left water walk لعدد ما لم يتم، أو sub cups.goal cups للباقي."))
        }
        if (variable.formula == null) when (variable.kind) {
            "number" -> {
                NumberField(tr("Goal", "الهدف"), variable.goal) { value -> edit("goal") { it.copy(goal = value?.takeIf { goal -> goal > 0 }) } }
                NumberField(tr("Minimum", "الحد الأدنى"), variable.min) { value -> edit("min") { it.copy(min = value) } }
                NumberField(tr("Maximum", "الحد الأعلى"), variable.max) { value -> edit("max") { it.copy(max = value) } }
                NumberField(tr("Starts at", "يبدأ من"), variable.initial, optional = false) { value -> edit("initial") { it.copy(initial = value ?: 0.0) } }
                Footnote(tr("The goal fills the ring. The maximum is the highest number the counter reaches; leave it above the goal.", "الهدف يملأ الحلقة. الحد الأعلى هو أكبر رقم يصل إليه العدّاد، واتركه أكبر من الهدف."))
            }
            "timer" -> NumberField(tr("Length in minutes", "المدة بالدقائق"), variable.goal?.let { it / 60 }, optional = false) { value -> value?.takeIf { it >= 1 }?.let { minutes -> edit("goal") { it.copy(goal = minutes * 60) } } }
            "choice" -> {
                val options = variable.options.orEmpty()
                options.forEachIndexed { position, option ->
                    fun set(en: String, ar: String) = edit("option.$position") { it.copy(options = it.options?.mapIndexed { i, old -> if (i == position) LText.Localized(en, ar) else old }) }
                    OutlinedTextField(option.resolved("ar"), { set(option.resolved("en"), it) }, label = { Text("${position + 1} · " + tr("Arabic", "العربية")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(option.resolved("en"), { set(it, option.resolved("ar")) }, label = { Text("${position + 1} · English") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    if (options.size > 2) TextButton(onClick = { edit("options") { it.copy(options = it.options?.filterIndexed { i, _ -> i != position }) } }) { Text(tr("Remove the option", "حذف الاختيار")) }
                }
                if (options.size < 12) TextButton(onClick = { edit("options") { it.copy(options = options + LText.Localized("New", "جديد")) } }) { Text("+ " + tr("Add an option", "إضافة اختيار")) }
            }
        }
        if (variable.formula == null && variable.kind in listOf("number", "flag")) {
            Dropdown(tr("Starts over", "يبدأ من جديد"), listOf("never" to tr("Never", "أبدًا"), "daily" to tr("Every day", "كل يوم"), "weekly" to tr("Every week", "كل أسبوع"),
                "monthly" to tr("Every month", "كل شهر"), "custom" to tr("Every few days", "كل عدة أيام")), variable.reset) { reset -> edit("reset") { it.copy(reset = reset, every = if (reset == "custom") it.every ?: 2 else null) } }
            if (variable.reset == "custom") NumberField(tr("Days", "عدد الأيام"), (variable.every ?: 2).toDouble(), optional = false) { value -> value?.toInt()?.takeIf { it in 1..366 }?.let { days -> edit("every") { it.copy(every = days) } } }
            if (variable.reset == "daily" || variable.reset == "weekly") Dropdown(tr("The week starts on", "أول الأسبوع"), listOf("saturday" to tr("Saturday", "السبت"), "sunday" to tr("Sunday", "الأحد"), "monday" to tr("Monday", "الاثنين")),
                variable.weekStart ?: "monday") { start -> edit("weekStart") { it.copy(weekStart = start.takeIf { day -> day != "monday" }) } }
            if (key in state.lostHistory) Text("⚠ " + tr("After saving, its saved days won't show any more.", "بعد الحفظ لن تظهر الأيام المسجلة لهذا المتغير."), color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            else Footnote(tr("Streaks and the history work only with Every day.", "سلسلة الأيام والسجل يعملان فقط مع «كل يوم»."))
        }
        val uses = StateEditing.uses(key, state.design.spec)
        val formulas = uses.filterIsInstance<StateEditing.Use.Formula>().joinToString("، ") { StateEditing.name(it.key, state.design, language) }
        val layers = uses.count { it is StateEditing.Use.InLayer && it.family == state.design.spec.family }
        Footnote(tr("Used by $layers layers here", "تستخدمه $layers طبقة هنا") + if (formulas.isEmpty()) "" else tr(" and by: $formulas", "، ويدخل في: $formulas"))
        Row {
            val place = list.indexOf(key)
            if (place >= 0) {
                TextButton(enabled = place > 0, onClick = { state.update { it.copy(spec = StateEditing.swapping(key, list[place - 1], it.spec)) } }) { Text("↑ " + tr("Up", "أعلى")) }
                TextButton(enabled = place < list.size - 1, onClick = { state.update { it.copy(spec = StateEditing.swapping(key, list[place + 1], it.spec)) } }) { Text("↓ " + tr("Down", "أسفل")) }
            }
            TextButton(onClick = { removing = true }) { Text(tr("Take out", "إزالة"), color = MaterialTheme.colorScheme.error) }
        }
    }
    if (removing) AlertDialog(
        onDismissRequest = { removing = false },
        title = { Text(tr("Take it out of the widget?", "إزالته من الويدجت؟")) },
        text = { Text(tr("It goes with its buttons and leaves the totals. Its days are kept, and you can put it back with them from Taken out.", "يختفي مع أزراره ومن المجموع. أيامه تبقى محفوظة، ويمكنك إرجاعه بها من «أُزيل».")) },
        confirmButton = { TextButton(onClick = { removing = false; onGone(); state.update { StateEditing.shelving(key, it) } }) { Text(tr("Take out", "إزالة"), color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton(onClick = { removing = false }) { Text(tr("Cancel", "إلغاء")) } },
    )
}

/** The widget's buttons that change its variables: what each does, when it shows and what TalkBack says. */
@Composable
private fun StateTaps(state: EditorState) {
    val language = appLanguage()
    val spec = state.design.spec
    val buttons = spec.layers.indices.filter { (spec.layers[it].content as? LayerContent.Button)?.action == "state.run" }
    if (buttons.isEmpty()) return
    var opened by remember { mutableStateOf<Int?>(null) }
    SectionTitle(tr("Buttons", "الأزرار"))
    SectionCard {
        buttons.forEach { index ->
            val layer = spec.layers[index]
            val button = layer.content as LayerContent.Button
            fun edit(part: String, change: (LayerContent.Button) -> LayerContent.Button) = state.update("button.$index.$part") { design ->
                design.copy(spec = design.spec.copy(layers = design.spec.layers.mapIndexed { i, item -> if (i == index) item.copy(content = change(item.content as LayerContent.Button)) else item }))
            }
            Row(Modifier.fillMaxWidth().clickable { opened = if (opened == index) null else index }.padding(vertical = 10.dp)) {
                Text(button.label?.resolved(language)?.takeIf { "{{" !in it } ?: button.arg.orEmpty(), modifier = Modifier.weight(1f))
                Text(button.arg.orEmpty(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (opened == index) Column(Modifier.padding(start = 8.dp, bottom = 12.dp)) {
                var picking by remember { mutableStateOf(false) }
                TextButton(onClick = { picking = true }) { Text(tr("Pick what it does", "اختر ما يفعله الزر")) }
                DropdownMenu(expanded = picking, onDismissRequest = { picking = false }) {
                    (spec.state.flatMap(StateEditing::commands) + "undo").forEach { command -> DropdownMenuItem(text = { Text(command) }, onClick = { edit("command") { it.copy(arg = command) }; picking = false }) }
                }
                OutlinedTextField(button.arg.orEmpty(), { text -> edit("command") { it.copy(arg = text) } }, label = { Text(tr("Command", "الأمر")) }, modifier = Modifier.fillMaxWidth())
                val problems = StateProgram.parse(button.arg.orEmpty())?.problems(spec.state) ?: listOf(tr("This command isn't understood.", "هذا الأمر غير مفهوم."))
                problems.forEach { Text("⚠ $it", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                OutlinedTextField(layer.condition.orEmpty(), { text ->
                    state.update("button.$index.when") { design -> design.copy(spec = design.spec.copy(layers = design.spec.layers.mapIndexed { i, item -> if (i == index) item.copy(condition = text.ifEmpty { null }) else item })) }
                }, label = { Text(tr("Shows when (empty: always)", "يظهر عندما (فارغ: دائمًا)")) }, modifier = Modifier.fillMaxWidth())
                fun label(en: String, ar: String) = edit("label") { it.copy(label = if (en.isEmpty() && ar.isEmpty()) null else LText.Localized(en, ar)) }
                val en = button.label?.resolved("en").orEmpty()
                val ar = button.label?.resolved("ar").orEmpty()
                OutlinedTextField(ar, { label(en, it) }, label = { Text(tr("What TalkBack says (Arabic)", "ما يقرؤه TalkBack (العربية)")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
                OutlinedTextField(en, { label(it, ar) }, label = { Text(tr("What TalkBack says (English)", "ما يقرؤه TalkBack (الإنجليزية)")) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

/**
 * "Change it by words" (ADR-061, EditByWordsView.swift): the design comes back as a proposal beside the one the user has, with
 * what changed and what would be lost. Accepting is one step the editor can undo; nothing is saved here. Without a key, the
 * same request is copied to another AI and its answer pasted.
 */
@Composable
fun EditByWords(state: EditorState, language: String, photo: Bitmap?, onDone: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val gemini = remember { GeminiSettings(context) }
    val prompt = remember { WidgetPrompt(context.assets) }
    val clipboard = remember { context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager }
    val design = state.design
    val app = appLanguage()
    var wish by remember { mutableStateOf("") }
    var job by remember { mutableStateOf<Job?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var fix by remember { mutableStateOf<String?>(null) }
    var proposal by remember { mutableStateOf<DesignRevision?>(null) }
    var askConsent by remember { mutableStateOf(false) }
    BackHandler { job?.cancel(); onDone() }

    fun run() {
        failure = null
        job = scope.launch {
            try {
                proposal = WidgetGenerator(prompt, gemini).revise(design, wish)
            } catch (error: AIError) {
                failure = error.message(app, gemini.model)
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (error: Exception) {
                failure = AIError.Network.message(app, gemini.model)
            } finally {
                job = null
            }
        }
    }

    val shown = proposal
    if (shown != null) {
        Before(tr("Now", "الآن"), design, language, photo)
        Before(tr("After the change", "بعد التغيير"), shown.design, language, photo)
        if (shown.lost.isNotEmpty()) Text("⚠ " + tr("After saving, the saved days of these won't show: ", "لن تظهر بعد الحفظ الأيام المسجلة لـ: ") + shown.lost.joinToString("، ") { StateEditing.name(it, design, app) }, color = MaterialTheme.colorScheme.error)
        SectionTitle(tr("What changed", "ما الذي تغيّر"))
        SectionCard {
            if (shown.changes.isEmpty()) Text(tr("No changes were listed. Compare the two above.", "لم تُذكر تغييرات. قارن الشكلين بالأعلى."))
            shown.changes.forEach { Text("✓ $it") }
        }
        Spacer(Modifier.height(12.dp))
        Button(onClick = { state.endTrial(); state.update { shown.design }; onDone() }, modifier = Modifier.fillMaxWidth()) { Text(tr("Accept the change", "اقبل التغيير")) }
        Footnote(tr("You can undo it in the editor, and nothing is saved until you tap Save.", "يمكنك التراجع عنه من المحرر، ولا يُحفظ قبل أن تضغط «حفظ»."))
        TextButton(onClick = { proposal = null }) { Text(tr("Ask for something else", "اكتب طلبًا آخر")) }
        return
    }
    SectionTitle(tr("Change it by words", "غيّره بالكلام"))
    OutlinedTextField(wish, { wish = it.take(GenerationMode.EDIT.maxInstructions) }, minLines = 3, enabled = job == null, modifier = Modifier.fillMaxWidth(),
        placeholder = { Text(tr("e.g. add a stretching habit and make the water goal 10", "مثال: أضف عادة الصلاة، واجعل هدف المياه ١٠")) })
    Footnote(tr("Only the design's layout and texts are sent. Your saved days, links and photos never leave this phone.", "نرسل شكل التصميم ونصوصه فقط. أيامك المسجلة والروابط والصور لا تغادر جهازك."))
    Spacer(Modifier.height(10.dp))
    if (job != null) {
        LinearProgressIndicator(Modifier.fillMaxWidth())
        TextButton(onClick = { job?.cancel(); job = null }) { Text(tr("Cancel", "إلغاء")) }
    } else Button(enabled = wish.isNotBlank(), onClick = {
        if (!gemini.hasKey()) failure = AIError.NoKey.message(app, gemini.model) else if (gemini.consented) run() else askConsent = true
    }, modifier = Modifier.fillMaxWidth()) { Text(tr("Suggest the change", "اقترح التغيير")) }
    failure?.let { Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.padding(top = 8.dp)) }
    fix?.let { text -> TextButton(onClick = { clipboard.setPrimaryClip(ClipData.newPlainText("fix", text)) }) { Text(tr("Copy the fix request", "انسخ طلب التصحيح")) } }
    SectionTitle(tr("Or with another AI", "أو بذكاء اصطناعي آخر"))
    OutlinedButton(enabled = wish.isNotBlank(), onClick = { clipboard.setPrimaryClip(ClipData.newPlainText("widget", ExternalAI.revisionRequest(prompt, design, wish))) }, modifier = Modifier.fillMaxWidth()) { Text(tr("Copy the request", "انسخ الطلب")) }
    OutlinedButton(onClick = {
        try {
            fix = null
            failure = null
            proposal = ExternalAI.revision(design, clipboard.primaryClip?.getItemAt(0)?.coerceToText(context)?.toString().orEmpty())
        } catch (error: ExternalAI.ImportError) {
            failure = error.message
            fix = ExternalAI.fixRequest(error)
        }
    }, modifier = Modifier.fillMaxWidth()) { Text(tr("Paste the answer", "الصق الرد")) }
    TextButton(onClick = onDone) { Text(tr("Back", "رجوع")) }
    if (askConsent) AlertDialog(
        onDismissRequest = { askConsent = false },
        title = { Text(tr("Send the text to Google?", "إرسال النص إلى Google؟")) },
        text = { Text(tr("What you wrote goes to Google Gemini with your own key, with the design's layout and texts. Your saved days, links and photos are never sent.", "يُرسل ما كتبته إلى Google Gemini بمفتاحك، ومعه شكل التصميم ونصوصه. لا تُرسل أيامك المسجلة ولا الروابط ولا الصور.")) },
        confirmButton = { TextButton(onClick = { gemini.consented = true; askConsent = false; run() }) { Text(tr("Allow", "اسمح")) } },
        dismissButton = { TextButton(onClick = { askConsent = false }) { Text(tr("Cancel", "إلغاء")) } },
    )
}

@Composable
private fun Before(title: String, design: SavedDesign, language: String, photo: Bitmap?) {
    Text(title, style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(top = 10.dp, bottom = 4.dp))
    DesignPreview(design, language, photo, Modifier.fillMaxWidth())
}
