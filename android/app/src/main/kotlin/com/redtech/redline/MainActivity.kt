package com.redtech.redline

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.os.Build

class MainActivity : FlutterFragmentActivity() {
    private var notifications: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notifications = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "redline/notifications")
        notifications?.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                    val channel = "redline_updates_v2"
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val notificationChannel = NotificationChannel(channel, "إشعارات RedLine", NotificationManager.IMPORTANCE_HIGH)
                        notificationChannel.enableVibration(true)
                        notificationChannel.vibrationPattern = longArrayOf(0, 300, 180, 300)
                        notificationChannel.setSound(
                            android.provider.Settings.System.DEFAULT_NOTIFICATION_URI,
                            android.media.AudioAttributes.Builder()
                                .setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION)
                                .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .build()
                        )
                        manager.createNotificationChannel(notificationChannel)
                    }
                    val payload = call.argument<String>("payload") ?: "{}"
                    val id = (call.argument<String>("eventId") ?: payload).hashCode()
                    val tap = Intent(this, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                        putExtra("redline_notification", payload)
                    }
                    val pending = PendingIntent.getActivity(this, id, tap, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, channel) else Notification.Builder(this)
                    val appIcon = packageManager.getApplicationIcon(applicationInfo)
                    val appBitmap = android.graphics.Bitmap.createBitmap(
                        appIcon.intrinsicWidth.coerceAtLeast(1),
                        appIcon.intrinsicHeight.coerceAtLeast(1),
                        android.graphics.Bitmap.Config.ARGB_8888
                    )
                    appIcon.setBounds(0, 0, appBitmap.width, appBitmap.height)
                    appIcon.draw(android.graphics.Canvas(appBitmap))
                    val notification = builder.setSmallIcon(R.drawable.ic_notification)
                        .setLargeIcon(appBitmap)
                        .setContentTitle(call.argument<String>("title"))
                        .setContentText(call.argument<String>("body"))
                        .setStyle(Notification.BigTextStyle().bigText(call.argument<String>("body")))
                        .setDefaults(Notification.DEFAULT_SOUND or Notification.DEFAULT_VIBRATE)
                        .setAutoCancel(true).setContentIntent(pending).build()
                    try { manager.notify(id, notification); result.success(null) }
                    catch (e: SecurityException) { result.error("permission_denied", "Notification permission denied", null) }
                }
                "initialPayload" -> {
                    result.success(intent.getStringExtra("redline_notification"))
                    intent.removeExtra("redline_notification")
                }
                "clear" -> { (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancelAll(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.getStringExtra("redline_notification")?.let {
            notifications?.invokeMethod("tap", it)
            intent.removeExtra("redline_notification")
        }
    }
}
