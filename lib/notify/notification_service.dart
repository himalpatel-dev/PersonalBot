import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../pipeline/review_actions.dart';

/// Shows on-device local notifications for created calendar events and reviews.
class NotificationService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static const _channelId = 'taskbot_events';
  static const _channelName = 'TaskBot Events';
  static const _channelDescription =
      'Notifications when TaskBot finds or adds calendar events.';

  static AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  /// Whether TaskBot may show notifications.
  static Future<bool> enabled() async {
    try {
      return await _android?.areNotificationsEnabled() ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Shows Android's "Allow notifications?" popup (Android 13+).
  static Future<bool> requestPermission() async =>
      await _android?.requestNotificationsPermission() ?? false;

  /// Initialize local notifications plugin and create notification channels.
  /// [askPermission]: false on the very first start, so the welcome
  /// screens can explain why before Android asks.
  static Future<void> init({bool askPermission = true}) async {
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings(
      '@drawable/ic_stat_taskbot', // white chat bubble with a check
    );
    const initSettings = InitializationSettings(android: androidSettings);

    await _plugin.initialize(
      settings: initSettings,
      // [Add] / [Dismiss] tapped while the app is open.
      onDidReceiveNotificationResponse: onNotificationResponse,
      // ... and while the app is closed.
      onDidReceiveBackgroundNotificationResponse:
          onNotificationResponseBackground,
    );

    // Request permission on Android 13+. In a background job there is no
    // screen to ask on, so a failure here is fine.
    try {
      if (askPermission) await requestPermission();
    } catch (e) {
      debugPrint('TaskBot: notification permission request skipped: $e');
    }

    _initialized = true;
  }

  /// Tints the small icon (the app's red-orange accent).
  static const _brand = Color(0xFFE5482D);

  static const _androidDetails = AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: _channelDescription,
    color: _brand,
    importance: Importance.high,
    priority: Priority.high,
    showWhen: true,
  );

  static const _notificationDetails = NotificationDetails(
    android: _androidDetails,
  );

  /// Same as above, but repeats of the same notice don't beep again
  /// (e.g. "Sign-in required" from the 15-minute job).
  static const _quietRepeatDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      color: _brand,
      importance: Importance.high,
      priority: Priority.high,
      onlyAlertOnce: true,
    ),
  );

  /// Each different notification gets its own number, so a second one
  /// doesn't replace the first. The same text twice keeps one notification.
  static int _idFor(String title, String body) =>
      Object.hash(title, body) & 0x7fffffff;

  /// Show high-confidence notification (task automatically added to Calendar).
  static Future<void> showTaskAdded({
    required String title,
    required String source,
    String? start,
  }) {
    final body = '$title${_when(start)}';
    return _show(
      _idFor('added', body),
      '📅 Added to Calendar ($source)',
      body,
      payload: 'task_added',
    );
  }

  /// "Add 'Sell 10 shares at 3 PM today'?" with [Add] and [Dismiss] buttons.
  /// [canAdd] = false when the date is unclear: then only [Dismiss] is shown.
  static Future<void> showTaskNeedsReview({
    required String reviewId,
    required String title,
    required String source,
    String? start,
    bool canAdd = true,
  }) {
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        color: _brand,
        importance: Importance.high,
        priority: Priority.high,
        actions: [
          if (canAdd) const AndroidNotificationAction(kActionAdd, 'Add'),
          const AndroidNotificationAction(kActionDismiss, 'Dismiss'),
        ],
      ),
    );
    return _show(
      reviewNotificationId(reviewId),
      '❓ Add this to Calendar? ($source)',
      canAdd
          ? '$title${_when(start)}'
          : '$title\nDate unclear: open TaskBot to check it.',
      payload: reviewId,
      details: details,
    );
  }

  /// The review notification for [reviewId] (to remove it after Add/Dismiss).
  static int reviewNotificationId(String reviewId) =>
      _idFor('review', reviewId);

  static Future<void> cancel(int id) async {
    try {
      await init();
      await _plugin.cancel(id: id);
    } catch (e) {
      debugPrint('TaskBot: could not cancel notification: $e');
    }
  }

  /// Removes every TaskBot notification (used when you sign out).
  static Future<void> cancelAll() async {
    try {
      await init();
      await _plugin.cancelAll();
    } catch (e) {
      debugPrint('TaskBot: could not remove notifications: $e');
    }
  }

  /// The morning summary. Its own channel, so you can change its sound
  /// (or turn it off) in Android settings without affecting other alerts.
  static Future<void> showDigest({
    required String title,
    required String body,
  }) => _show(
    _idFor('digest', 'daily'), // one at a time: today's replaces yesterday's
    title,
    body,
    details: NotificationDetails(
      android: AndroidNotificationDetails(
        'taskbot_digest',
        'Daily summary',
        channelDescription: "Each morning: today's TaskBot tasks.",
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        styleInformation: BigTextStyleInformation(body),
      ),
    ),
  );

  /// Generic notification helper.
  static Future<void> showNotice({
    required String title,
    required String body,
  }) => _show(_idFor(title, body), title, body, details: _quietRepeatDetails);

  static String _when(String? start) {
    final nice = friendlyTime(start);
    return nice.isEmpty ? '' : ' · $nice';
  }

  /// Never throws: a failed notification must not stop the sync.
  static Future<void> _show(
    int id,
    String title,
    String body, {
    String? payload,
    NotificationDetails details = _notificationDetails,
  }) async {
    try {
      await init();
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: details,
        payload: payload,
      );
    } catch (e) {
      debugPrint('TaskBot: could not show notification "$title": $e');
    }
  }
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "2026-11-20T15:00:00+05:30" → "Fri 20 Nov, 3:00 PM" (phone's time zone);
/// "2026-11-20" → "Fri 20 Nov". Unreadable text is returned as it is.
String friendlyTime(String? start) {
  if (start == null || start.trim().isEmpty) return '';
  final t = DateTime.tryParse(start.trim());
  if (t == null) return start;
  final local = t.toLocal();
  final day =
      '${_days[local.weekday - 1]} ${local.day} ${_months[local.month - 1]}';
  if (!start.contains('T')) return day;
  final h = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final m = local.minute.toString().padLeft(2, '0');
  return '$day, $h:$m ${local.hour < 12 ? 'AM' : 'PM'}';
}
