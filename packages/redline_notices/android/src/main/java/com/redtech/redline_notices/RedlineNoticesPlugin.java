package com.redtech.redline_notices;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Build;
import android.os.PowerManager;
import android.provider.Settings;

import androidx.annotation.NonNull;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Uses the channel and the icon of the app, and its launcher screen. */
public class RedlineNoticesPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler {
    private static final int ID = 4201;
    private static final String CHANNEL = "redline_updates_v2";

    private Context context;
    private MethodChannel channel;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "redline/background_notices");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "show":
                show(call, result);
                break;
            case "batteryUnrestricted":
                result.success(context.getSystemService(PowerManager.class)
                        .isIgnoringBatteryOptimizations(context.getPackageName()));
                break;
            case "openAppSettings":
                Intent page = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", context.getPackageName(), null));
                page.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                try {
                    context.startActivity(page);
                    result.success(null);
                } catch (ActivityNotFoundException e) {
                    result.error("no_settings", "The phone has no such page", null);
                }
                break;
            default:
                result.notImplemented();
        }
    }

    private void show(MethodCall call, MethodChannel.Result result) {
        String body = call.argument("body");
        Intent open = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (open == null) {
            result.error("no_screen", "The app has no launcher screen", null);
            return;
        }
        open.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        open.putExtra("redline_notification", (String) call.argument("payload"));
        PendingIntent tap = PendingIntent.getActivity(
                context, ID, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        int icon = context.getResources().getIdentifier("ic_notification", "drawable", context.getPackageName());
        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(context, CHANNEL)
                : new Notification.Builder(context);
        Notification notice = builder
                .setSmallIcon(icon != 0 ? icon : context.getApplicationInfo().icon)
                .setContentTitle(call.argument("title"))
                .setContentText(body)
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(tap)
                .build();
        try {
            context.getSystemService(NotificationManager.class).notify(ID, notice);
            result.success(null);
        } catch (SecurityException e) {
            result.error("permission_denied", "Notification permission denied", null);
        }
    }
}
