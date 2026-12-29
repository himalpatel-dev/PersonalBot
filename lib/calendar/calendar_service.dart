import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:googleapis/calendar/v3.dart';
import 'package:flutter/foundation.dart';
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/google_auth.dart';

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
///
/// TaskBot has only the `calendar.app.created` permission: it can make its
/// own calendar ("TaskBot") and manage the events in it, and it can't see
/// or change any other calendar. Every task goes into the TaskBot calendar,
/// which shows up in the user's calendar apps next to their other calendars.
class CalendarService {
  CalendarService(AuthClient client) : _api = CalendarApi(client);

  final CalendarApi _api;
  String? _calendarId;

  /// Name and description of the calendar TaskBot makes.
  static const kCalendarName = 'TaskBot';
  static const _kCalendarNote =
      'Reminders that TaskBot found in your messages and emails.';
  static const _kIdKeyPrefix = 'taskbot_calendar_id:';

  /// The TaskBot calendar's id, or null if there is none yet.
  /// [create]: make the calendar if it doesn't exist (only when adding).
  Future<String?> _calendar({bool create = false}) async {
    if (_calendarId != null) return _calendarId;
    final email = await GoogleAuth.savedEmail();
    final prefs = SharedPreferencesAsync();
    final key = '$_kIdKeyPrefix${email ?? ''}';

    // 1. The calendar made earlier, if the user hasn't deleted it.
    final saved = await prefs.getString(key);
    if (saved != null) {
      try {
        await _api.calendars.get(saved);
        return _calendarId = saved;
      } on DetailedApiRequestError catch (e) {
        if (e.status != 404 && e.status != 410) rethrow;
        await prefs.remove(key); // deleted: make a new one below
      }
    }

    // 2. Make it. (TaskBot's narrow permission can't list calendars, so
    //    after a reinstall it can't find the old one and makes a new one.
    //    The saved id survives signing out, so that keeps the same one.)
    if (!create) return null;
    final made = await _api.calendars.insert(
      Calendar(summary: kCalendarName, description: _kCalendarNote),
    );
    await prefs.setString(key, made.id!);
    debugPrint('TaskBot: made the TaskBot calendar');
    return _calendarId = made.id;
  }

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
      final calendarId = await _calendar();
      if (calendarId == null) return null; // no TaskBot calendar yet
      final events = await _api.events.list(
        calendarId,
        timeMin: when.windowStart.toUtc(),
        timeMax: when.windowEnd.toUtc(),
        singleEvents: true,
        maxResults: 50,
        privateExtendedProperty: ['task_type=${task.type}'],
      );
      for (final e in events.items ?? const <Event>[]) {
        if (titlesSimilar(withoutEmoji(e.summary ?? ''), task.title)) {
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
    final calendarId = await _calendar();
    if (calendarId == null) return []; // nothing added yet
    final byId = <String, Event>{};
    for (final source in const ['sms', 'gmail']) {
      final events = await _api.events.list(
        calendarId,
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

  /// The task type TaskBot saved on the event ("payment", "meeting", …).
  static String? taskType(Event e) =>
      e.extendedProperties?.private?['task_type'];

  /// "💳 Pay bill" → "Pay bill" (only TaskBot's own emojis are removed).
  static String withoutEmoji(String summary) {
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
  /// Returns null if this exact task is already in Calendar.
  ///
  /// Calendar keeps the id of a deleted event, so the same task can't simply
  /// be added again. If you deleted it: with [restoreDeleted] (you tapped
  /// Add) the event is brought back; otherwise [EventDeletedBefore] is
  /// thrown, so TaskBot asks you instead of quietly saying "already added".
  Future<Event?> insertTask(
    ExtractedTask task,
    TaskTimes when, {
    required String eventId,
    String source = 'Gmail',
    bool restoreDeleted = false,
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

    final calendarId = (await _calendar(create: true))!;
    try {
      return await _api.events.insert(event, calendarId);
    } on DetailedApiRequestError catch (e) {
      if (e.status != 409) rethrow;
    }
    // 409: an event with this id exists. Is it still in Calendar?
    final Event old;
    try {
      old = await _api.events.get(calendarId, eventId);
    } catch (_) {
      return null; // can't tell: assume it is
    }
    if (old.status != 'cancelled') return null; // already in Calendar
    if (!restoreDeleted) throw EventDeletedBefore();
    event.status = 'confirmed';
    return _api.events.update(event, calendarId, eventId);
  }

  /// Phase 1 test: adds "TaskBot test event" tomorrow 10:00–10:30 AM.
  Future<Event> createTestEvent() async {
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
    return _api.events.insert(event, (await _calendar(create: true))!);
  }
}

/// You deleted this task's event from Calendar earlier, so TaskBot doesn't
/// add it again on its own (it asks you instead).
class EventDeletedBefore implements Exception {
  @override
  String toString() => 'You deleted this event from Calendar earlier.';
}
