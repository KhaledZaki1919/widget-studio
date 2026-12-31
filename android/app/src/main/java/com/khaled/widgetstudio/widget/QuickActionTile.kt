package com.khaled.widgetstudio.widget

import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.khaled.widgetstudio.R
import com.khaled.widgetstudio.design.DesignStore
import com.khaled.widgetstudio.design.QuickAction
import com.khaled.widgetstudio.design.QuickActions
import com.khaled.widgetstudio.ui.MainActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * The Quick Settings tile (ADR-063), Android's counterpart of the iPhone control: one button of a saved widget, picked in
 * Settings, run on the same store. Nothing picked yet: it opens the app.
 */
class QuickActionTile : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        show()
    }

    override fun onClick() {
        super.onClick()
        val tap = chosen(this)?.let { QuickActions.tap(it, DesignStore.get(this).designs.value) }
        if (tap == null) {
            val open = MainActivity.intent(this, MainActivity.OPEN_SETTINGS)
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(android.app.PendingIntent.getActivity(this, 0, open, android.app.PendingIntent.FLAG_IMMUTABLE))
            else @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated") startActivityAndCollapse(open)
            return
        }
        WidgetEnvironment.live(this).runState(tap)
        show()
        val app = applicationContext
        CoroutineScope(Dispatchers.Default).launch { Widgets.afterTap(app, 0, "state.run", tap.scope) }
    }

    private fun show() {
        val tile = qsTile ?: return
        val status = chosen(this)?.let { QuickActions.status(it, DesignStore.get(this).designs.value, WidgetEnvironment.live(this).stateStore.load(DesignStore.get(this).designs.value.filter { d -> d.id == it.designId }.map { d -> d.stateScope }), WidgetEnvironment.language(this)) }
        tile.label = status?.title ?: getString(R.string.tile_name)
        if (Build.VERSION.SDK_INT >= 29) tile.subtitle = status?.value?.ifEmpty { null } ?: if (status == null) getString(R.string.tile_empty) else null
        tile.contentDescription = listOfNotNull(tile.label, status?.value).joinToString(", ")
        tile.state = if (status?.isOn == true) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.updateTile()
    }

    companion object {
        private fun prefs(context: Context) = context.applicationContext.getSharedPreferences("widgets", Context.MODE_PRIVATE)
        fun chosen(context: Context): QuickAction? = QuickAction.parse(prefs(context).getString("quick-action", null))

        fun choose(context: Context, action: QuickAction?) {
            prefs(context).edit().putString("quick-action", action?.toJson()).apply()
            refresh(context)
        }

        /** After a tap in a widget or a change in the app: an open panel shows the new number. */
        fun refresh(context: Context) {
            runCatching { requestListeningState(context, ComponentName(context, QuickActionTile::class.java)) }
        }
    }
}
