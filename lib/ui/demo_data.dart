import 'package:flutter/foundation.dart';
import 'package:googleapis/calendar/v3.dart'
    show Event, EventDateTime, EventExtendedProperties;
import 'package:shared_preferences/shared_preferences.dart';

import '../calendar/calendar_service.dart';
import '../pipeline/activity_log.dart';
import '../pipeline/extractor.dart';
import '../pipeline/review_store.dart';

/// Screen-only preferences (not used by the background jobs).
class UiPrefs {
  static const _kDemo = 'ui_demo_mode';
  static const _kOnboarded = 'ui_onboarded';
  static const _kDevOptions = 'ui_dev_options';

  /// Demo mode: Home and Activity show made-up sample data, so the app can
  /// be shown to other people without showing your real messages.
  /// TaskBot keeps working normally in the background.
  static final demo = ValueNotifier<bool>(false);

  static Future<void> load() async {
    demo.value = await SharedPreferencesAsync().getBool(_kDemo) ?? false;
  }

  static Future<void> setDemo(bool on) async {
    demo.value = on;
    await SharedPreferencesAsync().setBool(_kDemo, on);
  }

  static Future<bool> onboarded() async =>
      await SharedPreferencesAsync().getBool(_kOnboarded) ?? false;

  static Future<void> setOnboarded() =>
      SharedPreferencesAsync().setBool(_kOnboarded, true);

  static Future<bool> devOptions() async =>
      await SharedPreferencesAsync().getBool(_kDevOptions) ?? false;

  static Future<void> setDevOptions(bool on) =>
      SharedPreferencesAsync().setBool(_kDevOptions, on);
}

/// Made-up data for demo mode. Times are relative to now, so it always
/// looks fresh.
class DemoData {
  static DateTime get _now => DateTime.now();

  static DateTime _at(int days, int hour, [int minute = 0]) {
    final d = _now.add(Duration(days: days));
    return DateTime(d.year, d.month, d.day, hour, minute);
  }

  static String _day(int days) {
    final d = _now.add(Duration(days: days));
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  static Event _event(
    String type,
    String title, {
    DateTime? at,
    int? allDayIn,
  }) {
    return Event(
      summary: '${CalendarService.emojiFor(type)} $title',
      start: at != null
          ? EventDateTime(dateTime: at)
          : EventDateTime(date: DateTime.parse(_day(allDayIn ?? 0))),
      extendedProperties: EventExtendedProperties(private: {'task_type': type}),
    );
  }

  static List<Event> upcoming() => [
    _event('meeting', 'Project review with Ravi', at: _at(0, 16)),
    _event('appointment', 'Dentist appointment', at: _at(1, 11)),
    _event('payment', 'Pay electricity bill ₹1,240', allDayIn: 2),
    _event('delivery', 'Amazon parcel arriving', allDayIn: 3),
    _event('call', 'Call back HDFC home-loan desk', at: _at(4, 10, 30)),
    _event('deadline', 'Submit GST return', allDayIn: 6),
  ];

  static ExtractedTask _task(String type, String title, String start) =>
      ExtractedTask.fromJson({
        'type': type,
        'title': title,
        'start': start,
        'all_day': !start.contains('T'),
        'confidence': 'medium',
        'notes': '',
      });

  static List<ReviewEntry> reviews() => [
    ReviewEntry(
      id: 'demo_review_1',
      task: _task(
        'meeting',
        'Parents–teacher meeting',
        isoWithOffset(_at(2, 9, 30)),
      ),
      source: 'SMS',
      sourceId: 'demo',
      createdAt: _now.subtract(const Duration(minutes: 12)),
    ),
    ReviewEntry(
      id: 'demo_review_2',
      task: _task('payment', 'Credit card bill due ₹8,450', _day(5)),
      source: 'Gmail',
      sourceId: 'demo',
      createdAt: _now.subtract(const Duration(hours: 2)),
    ),
  ];

  static List<ActivityEntry> activity() {
    ActivityEntry e(
      int minutesAgo,
      String source,
      String from,
      String preview,
      ActivityKind kind,
      List<String> lines,
    ) => ActivityEntry(
      time: _now.subtract(Duration(minutes: minutesAgo)),
      source: source,
      from: from,
      preview: preview,
      kind: kind,
      lines: lines,
    );
    return [
      e(
        12,
        'SMS',
        'School Office',
        'PTM on Monday 9:30 AM. Please be on time.',
        ActivityKind.review,
        ['To review: 👥 Parents–teacher meeting'],
      ),
      e(
        40,
        'SMS',
        'Ravi',
        'Can we do the project review today at 4?',
        ActivityKind.added,
        ['Added: 👥 Project review with Ravi · today 4:00 PM'],
      ),
      e(
        95,
        'Gmail',
        'BESCOM',
        'Your electricity bill of ₹1,240 is due',
        ActivityKind.added,
        ['Added: 💳 Pay electricity bill ₹1,240'],
      ),
      e(
        130,
        'SMS',
        'AX-JIOINF',
        'Recharge now and get 2GB extra data!',
        ActivityKind.skipped,
        ['Skipped: looks like an ad'],
      ),
      e(
        180,
        'SMS',
        'Dr. Mehta Clinic',
        'Aapka appointment kal subah 11 baje hai',
        ActivityKind.added,
        ['Added: 🏥 Dentist appointment · 11:00 AM'],
      ),
      e(
        240,
        'SMS',
        'VM-HDFCBK',
        'OTP for your transaction is ******',
        ActivityKind.skipped,
        ['Skipped: OTP (never sent to the AI)'],
      ),
      e(
        300,
        'Gmail',
        'Amazon.in',
        'Your order has shipped',
        ActivityKind.added,
        ['Added: 📦 Amazon parcel arriving'],
      ),
      e(420, 'SMS', 'Mom', 'Khana kha liya?', ActivityKind.noTask, [
        'No task found',
      ]),
      e(
        1500,
        'Gmail',
        'GST Portal',
        'Reminder: return filing due soon',
        ActivityKind.added,
        ['Added: ⏰ Submit GST return'],
      ),
      e(
        1600,
        'SMS',
        'HDFC Bank',
        'Please call us back about your loan',
        ActivityKind.added,
        ['Added: 📞 Call back HDFC home-loan desk'],
      ),
    ];
  }
}
