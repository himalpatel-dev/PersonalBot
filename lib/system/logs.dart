import 'package:flutter/foundation.dart';

/// Release builds write no app log lines to `adb logcat`, because some
/// lines name senders, tasks or Gemini's answers. Debug builds still log.
/// Each entry point runs in its own Dart isolate with its own [debugPrint],
/// so every entry point calls this first.
void quietLogsInRelease() {
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
}
