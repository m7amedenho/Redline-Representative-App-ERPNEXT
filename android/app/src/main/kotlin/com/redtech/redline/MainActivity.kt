package com.redtech.redline

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.app.NotificationManager
import android.content.Intent

class MainActivity : FlutterFragmentActivity() {
    private var notifications: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notifications = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "redline/notifications")
        notifications?.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    try {
                        Notices.show(
                            this,
                            call.argument<String>("eventId"),
                            call.argument<String>("title").orEmpty(),
                            call.argument<String>("body").orEmpty(),
                            call.argument<String>("payload") ?: "{}"
                        )
                        result.success(null)
                    } catch (e: SecurityException) {
                        result.error("permission_denied", "Notification permission denied", null)
                    }
                }
                "swiped" -> result.success(Notices.swiped(this))
                "forgetSwiped" -> {
                    Notices.forgetSwiped(this, (call.arguments as Number).toLong())
                    result.success(null)
                }
                "initialPayload" -> {
                    result.success(intent.getStringExtra("redline_notification"))
                    intent.removeExtra("redline_notification")
                }
                "clear" -> {
                    (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancelAll()
                    Notices.forgetSwiped(this, Long.MAX_VALUE)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onStart() {
        super.onStart()
        Notices.appVisible = true
    }

    override fun onStop() {
        Notices.appVisible = false
        super.onStop()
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
