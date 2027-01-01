import 'package:flutter/services.dart';

/// A plugin and not a channel of `MainActivity`, which does not exist while
/// the app is closed; the engine of a background task loads plugins only.
abstract final class RedlineNotices {
  static const _channel = MethodChannel('redline/background_notices');

  /// Replaces the notice shown before. A tap opens the app, which receives
  /// [payload] as it does that of its own notices.
  static Future<void> show({
    required String title,
    required String body,
    required String payload,
  }) => _channel.invokeMethod<void>('show', {
    'title': title,
    'body': body,
    'payload': payload,
  });

  /// Whether the user took the app out of the phone's battery saving.
  static Future<bool> batteryUnrestricted() async =>
      await _channel.invokeMethod<bool>('batteryUnrestricted') ?? true;

  /// Opens the app's own page in the phone's settings.
  static Future<void> openAppSettings() =>
      _channel.invokeMethod<void>('openAppSettings');
}
