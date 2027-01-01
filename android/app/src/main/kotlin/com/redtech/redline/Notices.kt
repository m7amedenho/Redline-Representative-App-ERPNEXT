package com.redtech.redline

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Build
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService
import org.json.JSONArray
import org.json.JSONObject

/** Every notice the app puts in the phone's shade, whether it is open or not. */
object Notices {
    private const val STORE = "redline_notices"
    private const val SWIPED = "swiped"

    /** True while the app is in front of the user: Dart shows the notice then. */
    @Volatile
    var appVisible = false

    fun show(context: Context, eventId: String?, title: String, body: String, payload: String) {
        val manager = context.getSystemService(NotificationManager::class.java)
        val channel = when {
            title.startsWith("عليك الدور") || title.startsWith("مطلوب تعديل منك") -> "redline_action"
            title.contains(" • ") -> "redline_info"
            else -> "redline_updates_v2"
        }
        val id = (eventId ?: payload).hashCode()
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val tap = Intent(context, MainActivity::class.java).apply {
            this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("redline_notification", payload)
        }
        val swipe = Intent(context, NoticeSwiped::class.java).putExtra("redline_notification", payload)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setDefaults(Notification.DEFAULT_SOUND or Notification.DEFAULT_VIBRATE)
        }
        builder.setSmallIcon(R.drawable.ic_notification)
            .setLargeIcon(appPicture(context))
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            // A group of its own: Android folds loose notices into one that has to be opened.
            .setGroup("redline_$id")
            .setContentIntent(PendingIntent.getActivity(context, id, tap, flags))
            .setDeleteIntent(PendingIntent.getBroadcast(context, id, swipe, flags))
        manager.notify(id, builder.build())
    }

    private fun appPicture(context: Context): Bitmap {
        val icon = context.packageManager.getApplicationIcon(context.applicationInfo)
        val bitmap = Bitmap.createBitmap(
            icon.intrinsicWidth.coerceAtLeast(1), icon.intrinsicHeight.coerceAtLeast(1), Bitmap.Config.ARGB_8888
        )
        icon.setBounds(0, 0, bitmap.width, bitmap.height)
        icon.draw(Canvas(bitmap))
        return bitmap
    }

    /** What was swiped away and when; the app decides later which of it was read. */
    @Synchronized
    fun swiped(context: Context): String =
        context.getSharedPreferences(STORE, Context.MODE_PRIVATE).getString(SWIPED, null) ?: "[]"

    @Synchronized
    fun addSwiped(context: Context, payload: String) {
        val data = JSONObject(payload)
        val notice = data.optString("notification_log")
        if (notice.isEmpty()) return
        val old = JSONArray(swiped(context))
        val kept = JSONArray()
        for (i in maxOf(0, old.length() - 99) until old.length()) kept.put(old.get(i))
        kept.put(
            JSONObject().put("name", notice).put("user", data.optString("user"))
                .put("at", System.currentTimeMillis())
        )
        // Written before the process may be closed again.
        context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit().putString(SWIPED, kept.toString()).commit()
    }

    /** Forgets what was swiped up to [at]. */
    @Synchronized
    fun forgetSwiped(context: Context, at: Long) {
        val old = JSONArray(swiped(context))
        val kept = JSONArray()
        for (i in 0 until old.length()) {
            val row = old.getJSONObject(i)
            if (row.getLong("at") > at) kept.put(row)
        }
        context.getSharedPreferences(STORE, Context.MODE_PRIVATE).edit().putString(SWIPED, kept.toString()).apply()
    }
}

class NoticeSwiped : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        try {
            Notices.addSwiped(context, intent.getStringExtra("redline_notification") ?: return)
        } catch (_: Exception) {
            // Only the read mark of one notice.
        }
    }
}

/**
 * While the app is closed Firebase draws the notices itself, and nothing can be said about how.
 * Here they are drawn like the others; whatever goes wrong is left to Firebase.
 */
class RedlineMessagingService : FlutterFirebaseMessagingService() {
    override fun handleIntent(intent: Intent) {
        if (!draw(intent)) super.handleIntent(intent)
    }

    private fun draw(intent: Intent): Boolean {
        try {
            val extras = intent.extras ?: return false
            if (Notices.appVisible || intent.action != "com.google.android.c2dm.intent.RECEIVE") return false
            val message = RemoteMessage(extras)
            val notice = message.notification ?: return false
            val title = notice.title ?: return false
            val payload = JSONObject()
            for ((key, value) in message.data) payload.put(key, value)
            message.messageId?.let { payload.put("_message_id", it) }
            payload.put("_display_title", title)
            Notices.show(
                this, message.data["event_id"] ?: message.messageId, title, notice.body.orEmpty(), payload.toString()
            )
            return true
        } catch (_: Exception) {
            return false
        }
    }
}
