package com.khaled.widgetstudio.data

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.khaled.widgetstudio.ui.MainActivity
import com.khaled.widgetstudio.R

/**
 * ADR-031: Android's equivalent of the iPhone Live Activity: one ongoing notification whose
 * chronometer counts down to an end (timer, countdown, next prayer) or up from the start
 * (stopwatch). Fixed at start, like on iOS; it removes itself a minute after its end.
 */
object LiveActivity {
    enum class Kind { TIMER, COUNTDOWN, STOPWATCH, PRAYER }

    data class State(val kind: Kind, val title: String, val start: Long, val end: Long?) {
        val countsDown: Boolean get() = kind != Kind.STOPWATCH

        /** The share that has passed at [now], 0…1 (0 for the stopwatch). */
        fun progress(now: Long): Double {
            val end = end ?: return 0.0
            if (!countsDown || end <= start) return 0.0
            return ((now - start).toDouble() / (end - start)).coerceIn(0.0, 1.0)
        }

        companion object {
            fun timer(minutes: Int, title: String, now: Long) = State(Kind.TIMER, title, now, now + minutes.coerceAtLeast(1) * 60_000L)
        }
    }

    private const val CHANNEL = "live-activity"
    private const val ID = 0x11A7

    fun start(context: Context, state: State): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        val arabic = context.resources.configuration.locales[0].language != "en"
        manager.createNotificationChannel(NotificationChannel(CHANNEL, if (arabic) "نشاط مباشر" else "Live Activity", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(context, 1, MainActivity.intent(context, null), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(state.title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setUsesChronometer(true)
            .setShowWhen(true)
            .setCategory(NotificationCompat.CATEGORY_STOPWATCH)
            .setContentIntent(open)
        if (state.countsDown && state.end != null) {
            builder.setWhen(state.end).setChronometerCountDown(true)
            builder.setTimeoutAfter((state.end - System.currentTimeMillis() + 60_000L).coerceAtLeast(1_000L))
        } else {
            builder.setWhen(state.start)
        }
        manager.notify(ID, builder.build())
        return true
    }

    fun stop(context: Context) {
        context.getSystemService(NotificationManager::class.java)?.cancel(ID)
    }
}
