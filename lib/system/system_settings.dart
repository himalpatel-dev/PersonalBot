import 'package:flutter/services.dart';

/// Android settings that keep TaskBot running in the background.
/// The Android side is in android/.../MainActivity.kt.
class SystemSettings {
  static const _channel = MethodChannel('taskbot/system');

  /// true = Android won't put TaskBot to sleep to save battery.
  static Future<bool> isIgnoringBatteryOptimizations() async =>
      await _channel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ??
      false;

  /// Shows Android's "Let TaskBot always run in the background?" popup.
  static Future<void> requestIgnoreBatteryOptimizations() =>
      _channel.invokeMethod('requestIgnoreBatteryOptimizations');

  /// Opens vivo's background power screen (or App info if it's missing).
  static Future<void> openVivoBackgroundSettings() =>
      _channel.invokeMethod('openVivoBackgroundSettings');

  /// Opens TaskBot's App info page in Android settings.
  static Future<void> openAppInfo() => _channel.invokeMethod('openAppInfo');

  /// Opens a web page in the phone's browser.
  static Future<void> openUrl(String url) =>
      _channel.invokeMethod('openUrl', {'url': url});
}
