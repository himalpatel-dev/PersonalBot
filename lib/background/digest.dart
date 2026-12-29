import 'package:flutter/foundation.dart';
import 'package:googleapis/calendar/v3.dart' show Event;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../auth/google_auth.dart';
import '../calendar/calendar_service.dart';
import '../data/app_settings.dart';
import '../notify/notification_service.dart';
import '../pipeline/review_store.dart';
import 'run_log.dart';

/// WorkManager task name and unique job name for the morning summary.
const kDigestTask = 'dailyDigest';
const _kDigestJob = 'taskbot_digest';

/// The day the last summary was shown ("2026-11-24"), so it's shown once.
const _kLastDigestDay = 'digest_last_day';

/// How late a missed summary may still be shown (e.g. the phone was asleep).
const _kLateLimit = Duration(hours: 4);

String dayKey(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')}';

/// When the next summary should be shown. Pure, so it can be tested.
/// - Today's summary not shown yet and its time is still ahead → today.
/// - Its time passed less than 4 hours ago and it wasn't shown → now.
/// - Otherwise → tomorrow at the same time.
DateTime nextDigestTime(
  DateTime now,
  int hour,
  int minute,
  String? lastShownDay,
) {
  final today = DateTime(now.year, now.month, now.day, hour, minute);
  if (lastShownDay != dayKey(now)) {
    if (now.isBefore(today)) return today;
    if (now.difference(today) < _kLateLimit) return now;
  }
  return DateTime(now.year, now.month, now.day + 1, hour, minute);
}

/// Plans the next morning summary (or cancels it if turned off).
/// Safe to call often: it always replaces the previous plan.
Future<void> scheduleDigest() async {
  final settings = await AppSettings.load();
  if (!settings.digestOn) {
    await Workmanager().cancelByUniqueName(_kDigestJob);
    return;
  }
  final now = DateTime.now();
  final last = await SharedPreferencesAsync().getString(_kLastDigestDay);
  final at = nextDigestTime(
    now,
    settings.digestHour,
    settings.digestMinute,
    last,
  );
  await Workmanager().registerOneOffTask(
    _kDigestJob,
    kDigestTask,
    initialDelay: at.difference(now),
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
  );
  debugPrint('TaskBot: daily summary planned for $at');
}

/// The summary's title and text, from today's and tomorrow's events.
/// Pure, so it can be tested.
({String title, String body}) digestText({
  required List<Event> today,
  required int tomorrowCount,
  required int reviewCount,
}) {
  String line(Event e) {
    final time = CalendarService.isAllDay(e)
        ? 'All day'
        : _clock12(CalendarService.eventStart(e));
    return '• $time  ${e.summary ?? '(no title)'}';
  }

  final title = today.isEmpty
      ? '☀️ No TaskBot tasks today'
      : '☀️ Today: ${today.length} task${today.length == 1 ? '' : 's'}';
  final body = [
    ...today.map(line),
    if (today.isEmpty) 'Nothing from your SMS or emails is due today.',
    if (tomorrowCount > 0)
      'Tomorrow: $tomorrowCount task${tomorrowCount == 1 ? '' : 's'}',
    if (reviewCount > 0)
      '❓ $reviewCount waiting for your review (open TaskBot)',
  ].join('\n');
  return (title: title, body: body);
}

String _clock12(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} '
      '${t.hour < 12 ? 'AM' : 'PM'}';
}

/// Shows the morning summary. [test] = the "Send summary now" button:
/// shown even if already shown today, and the plan isn't changed.
/// Returns false if it should be tried again (e.g. no internet).
Future<bool> runDigest({bool test = false}) async {
  final prefs = SharedPreferencesAsync();
  final now = DateTime.now();
  if (!test) {
    final settings = await AppSettings.load();
    if (!settings.digestOn) return true;
    // Shown already today, or far from its time (e.g. a retry that only got
    // internet at night): don't show it now, plan the next one.
    final due = DateTime(
      now.year,
      now.month,
      now.day,
      settings.digestHour,
      settings.digestMinute,
    );
    final shownToday = await prefs.getString(_kLastDigestDay) == dayKey(now);
    final onTime =
        !now.isBefore(due.subtract(const Duration(minutes: 5))) &&
        now.difference(due) < _kLateLimit;
    if (shownToday || !onTime) {
      await scheduleDigest();
      return true;
    }
  }

  final client = await GoogleAuth.authClient(allowUi: test);
  if (client == null) {
    // Never signed in (still setting up): nothing to report.
    if (await GoogleAuth.savedEmail() != null) {
      await RunLog.add('Daily summary', 'Not signed in to Google', ok: false);
    }
    if (!test) {
      // Skip today. Without this, a summary that is late (but less than
      // 4 hours late) is planned for "now" again and again, every second.
      await prefs.setString(_kLastDigestDay, dayKey(now));
      await scheduleDigest(); // tomorrow's
    }
    return true; // retrying won't help until you sign in
  }
  try {
    final start = DateTime(now.year, now.month, now.day);
    final events = await CalendarService(
      client,
    ).taskBotEvents(start, start.add(const Duration(days: 2)));
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final today = [
      for (final e in events)
        if (CalendarService.eventStart(e).isBefore(tomorrow)) e,
    ];
    final text = digestText(
      today: today,
      tomorrowCount: events.length - today.length,
      reviewCount: (await ReviewStore.list()).length,
    );
    await NotificationService.showDigest(title: text.title, body: text.body);
    await RunLog.add('Daily summary', text.title);
    if (!test) {
      await prefs.setString(_kLastDigestDay, dayKey(now));
      await scheduleDigest(); // tomorrow's
    }
    return true;
  } catch (e) {
    debugPrint('TaskBot: daily summary failed: $e');
    await RunLog.add('Daily summary', 'Will retry: $e', ok: false);
    return test; // background: let WorkManager retry a bit later
  } finally {
    client.close();
  }
}
