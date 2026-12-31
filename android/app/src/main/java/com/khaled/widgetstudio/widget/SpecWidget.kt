package com.khaled.widgetstudio.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.graphics.RectF
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableIntState
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.unit.dp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalSize
import androidx.glance.LocalState
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.appWidgetBackground
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.absolutePadding
import androidx.glance.layout.ContentScale
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.padding
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import com.khaled.widgetstudio.R
import com.khaled.widgetstudio.data.DataGap
import com.khaled.widgetstudio.data.DataRequirements
import com.khaled.widgetstudio.data.LiveRepository
import com.khaled.widgetstudio.data.MediaHub
import com.khaled.widgetstudio.design.DesignStore
import com.khaled.widgetstudio.render.HitArea
import com.khaled.widgetstudio.render.SpecRenderer
import com.khaled.widgetstudio.render.TapAreas
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.RefreshMode
import com.khaled.widgetstudio.spec.RenderContext
import com.khaled.widgetstudio.spec.TemplateLibrary
import com.khaled.widgetstudio.spec.Theme
import com.khaled.widgetstudio.spec.WidgetReads
import com.khaled.widgetstudio.ui.MainActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.time.Instant
import com.khaled.widgetstudio.spec.BindingNames
import java.time.ZoneId
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/** The app-wide renderer, template library and live data (created once per process). */
object WidgetEnvironment {
    @Volatile private var renderer: SpecRenderer? = null
    @Volatile private var library: TemplateLibrary? = null
    @Volatile private var live: LiveRepository? = null

    fun renderer(context: Context) = renderer ?: synchronized(this) { renderer ?: SpecRenderer(context.applicationContext).also { renderer = it } }
    fun library(context: Context) = library ?: synchronized(this) { library ?: TemplateLibrary(context.applicationContext.assets).also { library = it } }
    fun live(context: Context) = live ?: synchronized(this) { live ?: LiveRepository(context.applicationContext).also { live = it } }

    /** "en" when the app runs in English, else Arabic (the default). */
    fun language(context: Context): String =
        if (context.resources.configuration.locales[0].language == "en") "en" else "ar"
}

/** What each placed widget shows: `design:<id>` or `template:<id>`, plus a theme for templates. */
class WidgetStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("widgets", Context.MODE_PRIVATE)

    fun choice(appWidgetId: Int): String? = prefs.getString("choice.$appWidgetId", null)
        ?: prefs.getString("template.$appWidgetId", null)?.let { "template:$it" }   // A1 widgets
    fun theme(appWidgetId: Int): Theme? = prefs.getString("theme.$appWidgetId", null)?.let { if (it == "light") Theme.LIGHT else Theme.DARK }

    /** Counts on its own instead of with the other widgets of its design (ADR-063). Off for widgets placed before. */
    fun ownRecord(appWidgetId: Int): Boolean = prefs.getBoolean("own.$appWidgetId", false)

    /** Whose values the widget shows and changes: its design's, or its own; null for the design's. Its size doesn't matter. */
    fun scope(appWidgetId: Int): String? = if (ownRecord(appWidgetId)) recordPrefix(appWidgetId) + choice(appWidgetId) else null

    fun set(appWidgetId: Int, choice: String, theme: Theme?, own: Boolean = false) = prefs.edit()
        .putString("choice.$appWidgetId", choice).remove("template.$appWidgetId").putBoolean("own.$appWidgetId", own)
        .putString("theme.$appWidgetId", theme?.name?.lowercase()).apply()

    fun remove(appWidgetId: Int) = prefs.edit().remove("own.$appWidgetId").remove("choice.$appWidgetId").remove("theme.$appWidgetId").remove("template.$appWidgetId").apply()

    companion object {
        /** Starts every record a widget keeps for itself; the design follows, so changing the design and back keeps both. */
        fun recordPrefix(appWidgetId: Int) = "widget.$appWidgetId."
    }
}

object Widgets {
    /**
     * Read while composing. A Glance session stays alive for 45 s after each update, and updating a
     * live session only recomposes what reads state; without this a tap (or the minute tick) inside
     * that window changed the value and left the old picture on screen (ADR-028). One for each widget
     * (ADR-068): one number for all of them redrew every widget of a live session with each tap.
     */
    private val revisions = ConcurrentHashMap<Int, MutableIntState>()
    internal fun revision(appWidgetId: Int): MutableIntState = revisions.getOrPut(appWidgetId) { mutableIntStateOf(0) }

    /** Redraws every placed widget (after saving a design or a change of the settings). */
    suspend fun updateAll(context: Context) = updateEach(context, placedIds(context))

    fun updateAllAsync(context: Context) {
        CoroutineScope(Dispatchers.Default).launch { updateAll(context.applicationContext) }
    }

    /** Redraws the widgets that read one of the catalog's `groups`. */
    suspend fun updateReading(context: Context, groups: Set<String>) =
        updateEach(context, placedIds(context).filter { id -> reads(context, id)?.groups?.any { it in groups } ?: true })

    private suspend fun updateEach(context: Context, ids: List<Int>) = ids.forEach { runCatching { update(context, it) } }

    /**
     * After a tap in the widget `tapped` (0: Quick Settings or the app): that one first and at once, then the others that show
     * what changed. Every tap is already on disk here; only redraws are put together.
     */
    suspend fun afterTap(context: Context, tapped: Int, action: String, scope: String?) {
        if (tapped != 0) update(context, tapped)
        for (id in placedIds(context)) if (id != tapped && reads(context, id)?.isChangedBy(action, scope) != false) LiveUpdates.schedule(context, id)
    }

    /** What the placed widgets read is refreshed, by the worker or on request, and then they are redrawn. */
    suspend fun refreshPlaced(context: Context) {
        val now = System.currentTimeMillis()
        val prefs = context.applicationContext.getSharedPreferences("refresh-times", Context.MODE_PRIVATE)
        val due = placedIds(context).filter { id -> mode(context, id).isDue(prefs.getLong("$id", 0).takeIf { it > 0 }?.let { now - it }) }
        val groups = due.mapNotNull { reads(context, it)?.groups }.flatten().toSet()
        if (groups.isEmpty()) return
        WidgetEnvironment.live(context).refresh(groups)
        prefs.edit().apply { due.forEach { putLong("$it", now) } }.apply()
        UpdateLatency.changed(context, LiveUpdates.Source.WORKER)
        val shown = groups - setOf("field", "open", "refresh", "app")
        updateEach(context, due.filter { id -> reads(context, id)?.groups?.any { it in shown } ?: true })
    }

    /** The design's own choice of how often to ask (ADR-068); templates are smart. */
    private fun mode(context: Context, appWidgetId: Int): RefreshMode =
        WidgetStore(context).choice(appWidgetId)?.takeIf { it.startsWith("design:") }?.let { DesignStore.get(context).design(it.removePrefix("design:")) }?.refresh ?: RefreshMode.SMART

    private val receivers = listOf(SpecWidgetReceiver::class.java, SmallWidgetReceiver::class.java, MediumWidgetReceiver::class.java, LargeWidgetReceiver::class.java,
        ExtraLargeWidgetReceiver::class.java)

    private class Redraw {
        val lock = Mutex()
        val wanted = AtomicInteger()
        var drawn = 0
    }

    private val redraws = ConcurrentHashMap<Int, Redraw>()

    /**
     * Redraws one placed widget. Requests that come while one is waiting are answered together by the next drawing, which
     * reads the newest values: ten fast taps are ten changes and a few pictures.
     */
    suspend fun update(context: Context, appWidgetId: Int) {
        val redraw = redraws.getOrPut(appWidgetId) { Redraw() }
        val ticket = redraw.wanted.incrementAndGet()
        redraw.lock.withLock {
            if (redraw.drawn >= ticket) return
            val upTo = redraw.wanted.get()
            Snapshot.withMutableSnapshot { revision(appWidgetId).intValue += 1 }
            val id = runCatching { GlanceAppWidgetManager(context).getGlanceIdBy(appWidgetId) }.getOrNull() ?: return
            SpecGlanceWidget().update(context, id)
            redraw.drawn = upTo
        }
    }

    private val known = ConcurrentHashMap<Int, Pair<Any, WidgetReads>>()

    /** What a placed widget reads, or null when unknown (then every change redraws it). Kept until its choice or its design changes. */
    fun reads(context: Context, appWidgetId: Int): WidgetReads? {
        val store = WidgetStore(context)
        val choice = store.choice(appWidgetId) ?: return null
        val design = if (choice.startsWith("design:")) DesignStore.get(context).design(choice.removePrefix("design:")) ?: return null else null
        val spec = design?.spec ?: WidgetEnvironment.library(context).template(choice.removePrefix("template:")) ?: return null
        val scope = store.scope(appWidgetId) ?: design?.stateScope ?: spec.id
        val key = listOf(choice, scope, design?.updated)
        known[appWidgetId]?.let { (saved, reads) -> if (saved == key) return reads }
        return WidgetReads.of(spec, scope).also { known[appWidgetId] = key to it }
    }

    fun forget(appWidgetId: Int) {
        known.remove(appWidgetId)
        redraws.remove(appWidgetId)
        revisions.remove(appWidgetId)
    }

    /** The binding and action ids a placed widget's spec uses, or null when unknown (then every change redraws it). */
    fun names(context: Context, appWidgetId: Int): Set<String>? = reads(context, appWidgetId)?.names

    /** Every placed widget, of any size. */
    fun placedIds(context: Context): List<Int> {
        val manager = AppWidgetManager.getInstance(context)
        return receivers.flatMap { manager.getAppWidgetIds(ComponentName(context, it)).toList() }
    }

    /** The size a placed widget was added as: small, medium, large, or null for the original resizable widget. */
    fun family(context: Context, appWidgetId: Int): String? =
        when (AppWidgetManager.getInstance(context).getAppWidgetInfo(appWidgetId)?.provider?.className?.substringAfterLast('.')) {
            "SmallWidgetReceiver" -> "small"
            "MediumWidgetReceiver" -> "medium"
            "LargeWidgetReceiver" -> "large"
            "ExtraLargeWidgetReceiver" -> "xlarge"
            else -> null
        }

    /** The spec size drawn in a placed widget (ADR-037): its receiver's size, else by its shape in dp. */
    fun layoutSize(context: Context, appWidgetId: Int, widthDp: Float, heightDp: Float): com.khaled.widgetstudio.spec.Family {
        family(context, appWidgetId)?.let { return com.khaled.widgetstudio.spec.Family.of(it) }
        val wide = widthDp >= 220f
        return when {
            wide && heightDp >= 360f -> com.khaled.widgetstudio.spec.Family.XLARGE
            wide && heightDp >= 220f -> com.khaled.widgetstudio.spec.Family.LARGE
            wide -> com.khaled.widgetstudio.spec.Family.MEDIUM
            else -> com.khaled.widgetstudio.spec.Family.SMALL
        }
    }

    fun showsCompass(context: Context): Boolean = placedIds(context).any { id -> names(context, id)?.any { it.startsWith("compass.") } ?: false }
}

/**
 * The home-screen widget (ADR-025): the chosen design or template drawn into a bitmap at the
 * widget's exact size (re-rendered on resize) with live data, shown with Glance, with a tap area
 * over each button. Missing data shows a message (DataGap), never sample numbers.
 */
class SpecGlanceWidget : GlanceAppWidget() {
    override val sizeMode: SizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val appWidgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)
        provideContent { Content(context, appWidgetId) }
    }

    @Composable
    private fun Content(context: Context, appWidgetId: Int) {
        // Both make a running session redraw on update (see Widgets.revision).
        Widgets.revision(appWidgetId).intValue
        LocalState.current
        val store = WidgetStore(context)
        val choice = store.choice(appWidgetId)
        val live = WidgetEnvironment.live(context)
        val language = WidgetEnvironment.language(context)
        val now = Instant.now()
        val design = choice?.takeIf { it.startsWith("design:") }?.let { DesignStore.get(context).design(it.removePrefix("design:")) }
        val template = choice?.takeIf { it.startsWith("template:") }?.let { WidgetEnvironment.library(context).template(it.removePrefix("template:")) }
        // ADR-037: the layout for this widget's size (its receiver, else its shape on the home screen).
        val spec = (design?.spec ?: template)?.let { it.layout(Widgets.layoutSize(context, appWidgetId, LocalSize.current.width.value, LocalSize.current.height.value)) }
        if (spec == null) {
            Message(context, appWidgetId, context.getString(if (choice == null) R.string.widget_choose else R.string.widget_missing))
            return
        }
        if (MediaHub.needsAccess(context, spec)) {
            Message(context, appWidgetId, if (language == "ar") "اسمح بالوصول إلى الإشعارات لعرض الموسيقى والتحكم بها" else "Allow access to show and control music", Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            return
        }
        val reads = WidgetReads.of(spec, store.scope(appWidgetId) ?: design?.stateScope ?: spec.id)
        val data = live.snapshot(now, language, reads)
        val gap = DataRequirements.gap(spec, live, data)
        if (gap != null) {
            Message(context, appWidgetId, gapText(language, gap), MainActivity.intent(context, MainActivity.OPEN_SETTINGS))
            return
        }
        val renderContext = (design?.renderContext(context, now, language, data, DesignStore.get(context).image(design), live.settings.clockFormat)
            ?: RenderContext(now = now, language = language, zone = ZoneId.systemDefault(), data = data, uses24Hour = live.settings.clockFormat.uses24Hour(context), theme = store.theme(appWidgetId)))
            .let { drawn -> store.scope(appWidgetId)?.let { drawn.copy(stateScope = it) } ?: drawn }
        val artwork = if ("media" in DataRequirements.bindingGroups(spec)) MediaHub.artwork(context) else null
        val size = LocalSize.current
        val density = context.resources.displayMetrics.density
        val radius = if (Build.VERSION.SDK_INT < 31) 16 * density else 0f
        // ADR-029: the playing app's icon and the icons of the design's app fields.
        val images = com.khaled.widgetstudio.data.Extras.images(context, spec) { key -> (design?.fieldValues?.get(key) ?: spec.field(key)?.default)?.resolved(language) }
        val result = WidgetEnvironment.renderer(context).render(spec, renderContext.copy(mediaArtwork = artwork, images = images), (size.width.value * density).toInt(), (size.height.value * density).toInt(), cornerRadius = radius)
        // ADR-030: how long the change this render shows took to arrive.
        UpdateLatency.drawn(context, BindingNames.names(spec).toSet())
        var modifier = GlanceModifier.fillMaxSize().appWidgetBackground()
        if (Build.VERSION.SDK_INT >= 31) modifier = modifier.cornerRadius(android.R.dimen.system_app_widget_background_radius)
        Box(modifier = modifier) {
            Image(ImageProvider(result.bitmap), contentDescription = spec.name.resolved(language), modifier = GlanceModifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
            // Glance keeps only the first 10 children of a Box, so tap areas go in groups.
            for (group in TapZones.groups(TapZones.grown(result.buttons, result.bitmap.width, result.bitmap.height, density))) {
                Box(modifier = GlanceModifier.fillMaxSize()) {
                    for (button in group) TapZone(context, button, size.width.value, size.height.value, density)
                }
            }
        }
    }

    /**
     * Fills the widget and pads in from all four sides with absolute (left/right) padding. Start
     * padding and start alignment follow the launcher's direction, which landed every tap area on
     * the mirrored side on an Arabic phone; this lands on the same spot in either direction (ADR-028).
     */
    @Composable
    private fun TapZone(context: Context, button: com.khaled.widgetstudio.render.HitArea, widthDp: Float, heightDp: Float, density: Float) {
        val inset = TapZones.insets(button.rect.left, button.rect.top, button.rect.right, button.rect.bottom, widthDp, heightDp, density)
        Box(modifier = GlanceModifier.fillMaxSize().absolutePadding(left = inset.left.dp, top = inset.top.dp, right = inset.right.dp, bottom = inset.bottom.dp)) {
            Box(modifier = GlanceModifier.fillMaxSize().semantics { contentDescription = button.label }.clickable(ActionRouter.glance(context, button.action, button.arg))) {}
        }
    }

    @Composable
    private fun Message(context: Context, appWidgetId: Int, text: String, intent: Intent? = null) {
        Box(
            modifier = GlanceModifier.fillMaxSize().appWidgetBackground().background(ColorProvider(R.color.widget_empty))
                .clickable(actionStartActivity(intent ?: ConfigureActivity.intent(context, appWidgetId))),
            contentAlignment = Alignment.Center,
        ) {
            Text(text, modifier = GlanceModifier.padding(12.dp), style = TextStyle(color = ColorProvider(R.color.widget_empty_text), textAlign = TextAlign.Center))
        }
    }

    private fun gapText(language: String, gap: DataGap): String {
        val ar = language == "ar"
        return when (gap) {
            DataGap.NO_LOCATION -> if (ar) "اسمح بالموقع في ستوديو الويدجت لعرض الطقس والصلاة" else "Allow location in Widget Studio for weather and prayer times"
            DataGap.NO_WEATHER -> if (ar) "لا توجد بيانات طقس بعد. افتح التطبيق مع الاتصال بالإنترنت" else "No weather yet. Open the app while online"
            DataGap.NO_HEALTH -> if (ar) "اسمح بالوصول إلى Health Connect لعرض الخطوات والنوم" else "Allow Health Connect to show steps and sleep"
            DataGap.NO_BATTERY -> if (ar) "تعذّرت قراءة البطارية" else "Battery level unavailable"
        }
    }
}

/** Where a tap area sits, in dp from each edge of the widget; pure, so the tests pin it. */
object TapZones {
    data class Insets(val left: Float, val top: Float, val right: Float, val bottom: Float)

    /** Children of one Box that Glance keeps. */
    const val perBox = 10

    fun <T> groups(buttons: List<T>): List<List<T>> = buttons.chunked(perBox)

    /** Small areas reach 48 dp where there is room (ADR-068). */
    fun grown(buttons: List<HitArea>, widthPx: Int, heightPx: Int, density: Float): List<HitArea> {
        val frames = buttons.map { Frame(it.rect.left.toDouble(), it.rect.top.toDouble(), it.rect.width().toDouble(), it.rect.height().toDouble()) }
        return TapAreas.grown(frames, widthPx.toDouble(), heightPx.toDouble(), TapAreas.LEAST_DP * density).mapIndexed { index, frame ->
            buttons[index].copy(rect = RectF(frame.x.toFloat(), frame.y.toFloat(), (frame.x + frame.w).toFloat(), (frame.y + frame.h).toFloat()))
        }
    }

    fun insets(leftPx: Float, topPx: Float, rightPx: Float, bottomPx: Float, widthDp: Float, heightDp: Float, density: Float) = Insets(
        left = (leftPx / density).coerceAtLeast(0f),
        top = (topPx / density).coerceAtLeast(0f),
        right = (widthDp - rightPx / density).coerceAtLeast(0f),
        bottom = (heightDp - bottomPx / density).coerceAtLeast(0f),
    )
}

/** Old tile designs name an iOS Shortcut; these map the name to Android (TileSetup.forName). Taps go through ActionRouter. */
object WidgetActions {
    /** What a tile named like the iOS Shortcut does on Android (TileSetup.forName). */
    enum class Tile { WIFI, TORCH, APPEARANCE, BLUETOOTH, AIRPLANE, LOW_POWER, CELLULAR, ORIENTATION, SILENT, QR, CAMERA, CUSTOM }

    fun tileKind(name: String): Tile {
        val key = name.lowercase().filter { it.isLetterOrDigit() }
        fun has(vararg words: String) = words.any { key.contains(it) }
        return when {
            has("wifi", "wlan", "واي") -> Tile.WIFI
            has("torch", "flash", "كشاف", "فلاش") -> Tile.TORCH
            has("dark", "appearance", "داكن", "ليلي", "مظهر") -> Tile.APPEARANCE
            has("bluetooth", "بلوتوث") -> Tile.BLUETOOTH
            has("airplane", "aeroplane", "flight", "طيران") -> Tile.AIRPLANE
            has("lowpower", "battery", "توفير", "طاقة") -> Tile.LOW_POWER
            has("cellular", "mobiledata", "data", "بيانات") -> Tile.CELLULAR
            has("rotation", "orientation", "rotate", "تدوير") -> Tile.ORIENTATION
            has("mute", "silent", "silence", "صامت", "كتم") -> Tile.SILENT
            has("qr", "barcode", "باركود") -> Tile.QR
            has("camera", "كاميرا") -> Tile.CAMERA
            else -> Tile.CUSTOM
        }
    }

    /** Android doesn't let apps toggle Wi-Fi, Bluetooth, dark mode and the like: they open the matching panel or settings page. */
    fun tileIntent(context: Context, kind: Tile): Intent {
        val panel = Build.VERSION.SDK_INT >= 29
        val intent = when (kind) {
            Tile.WIFI -> Intent(if (panel) Settings.Panel.ACTION_WIFI else Settings.ACTION_WIFI_SETTINGS)
            Tile.BLUETOOTH -> Intent(Settings.ACTION_BLUETOOTH_SETTINGS)
            Tile.APPEARANCE, Tile.ORIENTATION -> Intent(Settings.ACTION_DISPLAY_SETTINGS)
            Tile.AIRPLANE -> Intent(Settings.ACTION_AIRPLANE_MODE_SETTINGS)
            Tile.LOW_POWER -> Intent(Settings.ACTION_BATTERY_SAVER_SETTINGS)
            Tile.CELLULAR -> Intent(if (panel) Settings.Panel.ACTION_INTERNET_CONNECTIVITY else Settings.ACTION_DATA_ROAMING_SETTINGS)
            Tile.SILENT -> Intent(if (panel) Settings.Panel.ACTION_VOLUME else Settings.ACTION_SOUND_SETTINGS)
            Tile.QR, Tile.CAMERA -> Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)
            Tile.TORCH, Tile.CUSTOM -> MainActivity.intent(context, null)
        }
        return intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

}

/**
 * The widget receivers. [SpecWidgetReceiver] is the original resizable one: hidden from the picker,
 * it keeps widgets placed before ADR-027 working. The three sizes each have a picker entry.
 */
open class SpecWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = SpecGlanceWidget()

    override fun onEnabled(context: Context) {
        super.onEnabled(context)
        MinuteTicker.schedule(context)
        com.khaled.widgetstudio.data.RefreshWorker.schedule(context)
        LiveWidgetsService.sync(context)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        MinuteTicker.cancel(context)
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        super.onUpdate(context, appWidgetManager, appWidgetIds)
        MinuteTicker.schedule(context)
        LiveUpdates.listenWhileRunning(context)
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        val store = WidgetStore(context)
        for (id in appWidgetIds) {
            store.remove(id)
            Widgets.forget(id)
            WidgetEnvironment.live(context).forgetStates(WidgetStore.recordPrefix(id))
        }
    }
}

class SmallWidgetReceiver : SpecWidgetReceiver()
class MediumWidgetReceiver : SpecWidgetReceiver()
class LargeWidgetReceiver : SpecWidgetReceiver()
/** ADR-030: the 4 × 6 size (xlarge designs; any smaller design scales in). */
class ExtraLargeWidgetReceiver : SpecWidgetReceiver()

/**
 * Clocks, dates, countdowns and the stopwatch re-render once a minute (ADR-025): a windowed alarm
 * at the start of each minute. TextClock/Chronometer would format digits with the phone's locale
 * (Arabic-Indic on ar-EG), which the dot font can't draw.
 */
object MinuteTicker {
    private const val ACTION = "com.khaled.widgetstudio.TICK"

    fun schedule(context: Context) {
        val alarms = context.getSystemService(AlarmManager::class.java) ?: return
        val next = (System.currentTimeMillis() / 60_000 + 1) * 60_000
        alarms.setWindow(AlarmManager.RTC, next, 5_000, pending(context))
    }

    fun cancel(context: Context) {
        context.getSystemService(AlarmManager::class.java)?.cancel(pending(context))
    }

    private fun pending(context: Context): PendingIntent = PendingIntent.getBroadcast(
        context, 0, Intent(context, TickReceiver::class.java).setAction(ACTION), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun hasWidgets(context: Context): Boolean = Widgets.placedIds(context).isNotEmpty()
}

class TickReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!MinuteTicker.hasWidgets(context)) return
        val pending = goAsync()
        CoroutineScope(Dispatchers.Default).launch {
            try {
                Ticks.run(context.applicationContext)
            } finally {
                MinuteTicker.schedule(context)
                pending.finish()
            }
        }
    }
}

/**
 * The minute (ADR-068): redraws the widgets that move by themselves, all of them when the day changed, and the battery widgets
 * when the battery changed since the last look, because nothing else tells a phone's sleeping app that the charger was pulled out.
 */
object Ticks {
    @Volatile private var day: java.time.LocalDate? = null
    @Volatile private var battery: Pair<Double, com.khaled.widgetstudio.spec.BatteryReading.State?>? = null
    @Volatile private var minute = 0L

    suspend fun run(context: Context) {
        // The alarm and Android's own tick can both come.
        val now = System.currentTimeMillis() / 60_000
        synchronized(this) {
            if (minute == now) return
            minute = now
        }
        if (Widgets.showsCompass(context)) com.khaled.widgetstudio.data.DeviceState.sampleCompass(context)
        val today = java.time.LocalDate.now()
        val isNewDay = day != today
        day = today
        val changed = batteryChanged(context)
        for (id in Widgets.placedIds(context)) {
            val reads = Widgets.reads(context, id)
            if (isNewDay || reads == null || reads.moves || changed && "device" in reads.groups) Widgets.update(context, id)
        }
    }

    /** Whether level or charger differ from the last look, by anyone. */
    fun batteryChanged(context: Context): Boolean {
        val reading = com.khaled.widgetstudio.data.DeviceState.battery(context)?.let { it.level to it.state }
        return synchronized(this) { (reading != battery).also { battery = reading } }
    }
}

/**
 * What Android still tells an app that isn't running (ADR-068): the clock, the time zone or the language was changed, the phone
 * started, the app was updated. Every picture may be wrong then, and the alarms are gone after a start.
 */
class SystemReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in ACTIONS || !MinuteTicker.hasWidgets(context)) return
        val pending = goAsync()
        CoroutineScope(Dispatchers.Default).launch {
            try {
                MinuteTicker.schedule(context)
                com.khaled.widgetstudio.data.RefreshWorker.schedule(context)
                LiveWidgetsService.sync(context)
                Widgets.updateAll(context.applicationContext)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        val ACTIONS = setOf(Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED, Intent.ACTION_LOCALE_CHANGED)
    }
}
