import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:googleapis/calendar/v3.dart';
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;

import '../pipeline/dedupe.dart';
import '../pipeline/extractor.dart';

/// The start/end of a task in Google Calendar's format.
class TaskTimes {
  TaskTimes._(this.start, this.end, this.key, this.windowStart, this.windowEnd);

  final EventDateTime start;
  final EventDateTime end;

  /// "About the same time" for spotting duplicates: the whole day(s) for
  /// an all-day task, or 1 hour before/after the start for a timed task.
  final DateTime windowStart;
  final DateTime windowEnd;

  bool overlaps(TaskTimes other) =>
      windowStart.isBefore(other.windowEnd) &&
      other.windowStart.isBefore(windowEnd);

  /// The same moment always gives the same key, however Gemini wrote it
  /// ("…T11:30:00+05:30" and "…T06:00:00Z" match). Used for the event id.
  final String key;

  /// Returns null when Gemini's date can't be read. The task then goes to
  /// review instead of being added at a made-up time.
  static TaskTimes? from(ExtractedTask t) {
    // A date with no time ("2026-11-20") is an all-day task.
    if (t.allDay || !t.start.contains('T')) {
      final first = _dateOnly(t.start);
      if (first == null) return null;
      final last = t.end == null ? null : _dateOnly(t.end!);
      // Gemini gives the LAST day; Calendar wants the day AFTER it.
      // A one-day task on the 28th must end on the 29th, or Calendar refuses it.
      final lastDay = (last == null || last.isBefore(first)) ? first : last;
      final endExclusive = DateTime(
        lastDay.year,
        lastDay.month,
        lastDay.day + 1,
      );
      return TaskTimes._(
        EventDateTime(date: first),
        EventDateTime(date: endExclusive),
        'd${first.year}-${first.month}-${first.day}',
        first,
        endExclusive,
      );
    }

    final start = DateTime.tryParse(t.start);
    if (start == null) return null;
    var end = t.end == null ? null : DateTime.tryParse(t.end!);
    // No end, or an end before the start: make it 30 minutes long.
    if (end == null || !end.isAfter(start)) {
      end = start.add(const Duration(minutes: 30));
    }
    return TaskTimes._(
      EventDateTime(dateTime: start.toUtc()),
      EventDateTime(dateTime: end.toUtc()),
      't${start.toUtc().millisecondsSinceEpoch}',
      start.subtract(const Duration(hours: 1)),
      start.add(const Duration(hours: 1)),
    );
  }

  /// "2026-11-28" or "2026-11-28T00:00:00…" → 28 Nov 2026. Null if unreadable.
  static DateTime? _dateOnly(String s) {
    final d = DateTime.tryParse(s.trim().split('T').first);
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }
}

/// Talks to Google Calendar.
class CalendarService {
  CalendarService(AuthClient client) : _api = CalendarApi(client);

  final CalendarApi _api;

  /// Emoji prefix for each task type.
  static String emojiFor(String type) {
    switch (type.toLowerCase()) {
      case 'payment':
        return '💳';
      case 'meeting':
        return '👥';
      case 'appointment':
        return '🏥';
      case 'deadline':
        return '⏰';
      case 'delivery':
        return '📦';
      case 'call':
        return '📞';
      case 'buy':
        return '📈';
      case 'sell':
        return '📉';
      case 'other':
      default:
        return '📌';
    }
  }

  /// Popup reminder offsets in minutes depending on task type.
  static List<EventReminder> remindersFor(String type) {
    switch (type.toLowerCase()) {
      case 'payment':
        // 1 day (1440 min) and 2 hours (120 min) before
        return [
          EventReminder(method: 'popup', minutes: 1440),
          EventReminder(method: 'popup', minutes: 120),
        ];
      case 'meeting':
      case 'appointment':
        return [EventReminder(method: 'popup', minutes: 30)];
      case 'buy':
      case 'sell':
        return [EventReminder(method: 'popup', minutes: 15)];
      case 'deadline':
        return [
          EventReminder(method: 'popup', minutes: 1440),
          EventReminder(method: 'popup', minutes: 60),
        ];
      default:
        return [EventReminder(method: 'popup', minutes: 30)];
    }
  }

  /// A fixed event id for a task, so the same task can never be added twice:
  /// Google answers "409 already exists" for a repeated id.
  /// [ordinal] tells apart two tasks of one message that share type and time
  /// (e.g. two bills due the same day).
  static String eventIdFor({
    required String sourceId,
    required String type,
    required TaskTimes when,
    int ordinal = 0,
  }) {
    final hash = sha1.convert(
      utf8.encode('$sourceId|$type|${when.key}|$ordinal'),
    );
    // Calendar ids may only use a-v and 0-9; hex digits fit.
    return 'tb$hash';
  }

  /// A TaskBot event of the same type, at about the same time, with a
  /// similar title (e.g. the bank's SMS and email about one bill).
  /// Best effort: if Calendar can't be asked, returns null.
  Future<Event?> findSimilar(ExtractedTask task, TaskTimes when) async {
    try {
      final events = await _api.events.list(
        'primary',
        timeMin: when.windowStart.toUtc(),
        timeMax: when.windowEnd.toUtc(),
        singleEvents: true,
        maxResults: 50,
        privateExtendedProperty: ['task_type=${task.type}'],
      );
      for (final e in events.items ?? const <Event>[]) {
        if (titlesSimilar(_withoutEmoji(e.summary ?? ''), task.title)) {
          return e;
        }
      }
    } catch (e) {
      // Dedupe is a bonus; the event id still stops exact repeats.
    }
    return null;
  }

  /// Events TaskBot added (from SMS or Gmail) between [from] and [to],
  /// soonest first. Events you added yourself are not included.
  Future<List<Event>> taskBotEvents(DateTime from, DateTime to) async {
    final byId = <String, Event>{};
    for (final source in const ['sms', 'gmail']) {
      final events = await _api.events.list(
        'primary',
        timeMin: from.toUtc(),
        timeMax: to.toUtc(),
        singleEvents: true,
        orderBy: 'startTime',
        maxResults: 100,
        privateExtendedProperty: ['taskbot_source=$source'],
      );
      for (final e in events.items ?? const <Event>[]) {
        if (e.status != 'cancelled') byId[e.id ?? '${byId.length}'] = e;
      }
    }
    return byId.values.toList()
      ..sort((a, b) => eventStart(a).compareTo(eventStart(b)));
  }

  /// When an event starts, in the phone's time (all-day: midnight).
  static DateTime eventStart(Event e) =>
      e.start?.dateTime?.toLocal() ??
      e.start?.date ??
      DateTime.fromMillisecondsSinceEpoch(0);

  /// true for all-day events (no clock time).
  static bool isAllDay(Event e) => e.start?.dateTime == null;

  /// "💳 Pay bill" → "Pay bill" (only TaskBot's own emojis are removed).
  static String _withoutEmoji(String summary) {
    for (final type in const [
      'payment', 'meeting', 'appointment', 'deadline', 'delivery', //
      'call', 'buy', 'sell', 'other',
    ]) {
      final prefix = '${emojiFor(type)} ';
      if (summary.startsWith(prefix)) return summary.substring(prefix.length);
    }
    return summary;
  }

  /// Adds the task to Google Calendar.
  /// Returns null if this exact task was already added before.
  Future<Event?> insertTask(
    ExtractedTask task,
    TaskTimes when, {
    required String eventId,
    String source = 'Gmail',
  }) async {
    final emoji = emojiFor(task.type);
    final summary = '$emoji ${task.title}'.trim();

    final notes = task.notes.isNotEmpty ? '${task.notes}\n\n' : '';
    final description =
        '${notes}Source: $source\nAdded automatically by TaskBot';

    final event = Event(
      id: eventId,
      summary: summary,
      description: description,
      location: task.location,
      start: when.start,
      end: when.end,
      reminders: EventReminders(
        useDefault: false,
        overrides: remindersFor(task.type),
      ),
      extendedProperties: EventExtendedProperties(
        private: {
          'taskbot_source': source.toLowerCase(),
          'source_id': task.sourceId,
          'task_type': task.type,
          'confidence': task.confidence,
        },
      ),
    );

    try {
      return await _api.events.insert(event, 'primary');
    } on DetailedApiRequestError catch (e) {
      if (e.status == 409) return null; // already in Calendar
      rethrow;
    }
  }

  /// Phase 1 test: adds "TaskBot test event" tomorrow 10:00–10:30 AM.
  Future<Event> createTestEvent() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, now.day + 1, 10, 0);
    final end = start.add(const Duration(minutes: 30));

    final event = Event(
      summary: '🤖 TaskBot test event',
      description: 'Phase 1 test, safe to delete.\n\nAdded by TaskBot',
      start: EventDateTime(dateTime: start.toUtc()),
      end: EventDateTime(dateTime: end.toUtc()),
      reminders: EventReminders(
        useDefault: false,
        overrides: [EventReminder(method: 'popup', minutes: 30)],
      ),
      extendedProperties: EventExtendedProperties(
        private: {'taskbot_source': 'phase1_test'},
      ),
    );
    return _api.events.insert(event, 'primary');
  }
}
