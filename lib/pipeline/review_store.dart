import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../calendar/calendar_service.dart';
import '../data/vault.dart';
import 'dedupe.dart';
import 'extractor.dart';

/// A task TaskBot wasn't sure about, waiting for you to tap Add or Dismiss.
class ReviewEntry {
  ReviewEntry({
    required this.id,
    required this.task,
    required this.source,
    required this.sourceId,
    required this.createdAt,
  });

  factory ReviewEntry.fromJson(Map<String, dynamic> j) => ReviewEntry(
    id: j['id'] as String,
    task: ExtractedTask.fromJson(Map<String, dynamic>.from(j['task'] as Map)),
    source: j['source'] as String? ?? 'SMS',
    sourceId: j['source_id'] as String? ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      j['created_at'] as int? ?? 0,
    ),
  );

  final String id;
  final ExtractedTask task;
  final String source; // "SMS" or "Gmail"
  final String sourceId; // the message it came from
  final DateTime createdAt;

  /// null if the date couldn't be read (then it can't be added automatically).
  TaskTimes? get times => TaskTimes.from(task);

  Map<String, dynamic> toJson() => {
    'id': id,
    'task': task.toJson(),
    'source': source,
    'source_id': sourceId,
    'created_at': createdAt.millisecondsSinceEpoch,
  };
}

/// Saves review tasks on the phone (they must survive the app being closed,
/// because the [Add] button may be tapped hours later). Encrypted ([Vault]).
class ReviewStore {
  static const _kKey = 'review_tasks';
  static const _maxEntries = 50;
  static const _maxAge = Duration(days: 30);

  /// Same task → same id, so processing a message twice can't add it twice.
  static String idFor(String sourceId, ExtractedTask t) {
    final key = '$sourceId|${t.type}|${t.title}|${t.start}';
    return 'r${sha1.convert(utf8.encode(key)).toString().substring(0, 16)}';
  }

  /// Oldest first.
  static Future<List<ReviewEntry>> list() async {
    final stored = await SharedPreferencesAsync().getString(_kKey);
    if (stored == null) return [];
    final raw = await Vault.open(stored);
    if (raw == null) return []; // can't be decrypted
    try {
      final cutoff = DateTime.now().subtract(_maxAge);
      final entries = (jsonDecode(raw) as List)
          .map((e) => ReviewEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .where((e) => e.createdAt.isAfter(cutoff))
          .toList();
      // Saved before encryption existed: encrypt it now (once).
      if (!Vault.isSealed(stored)) {
        try {
          await _save(entries);
        } catch (_) {}
      }
      return entries;
    } catch (_) {
      return [];
    }
  }

  static Future<ReviewEntry?> get(String id) async {
    for (final e in await list()) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// Saves the task. Returns null if it (or a very similar task from another
  /// message, e.g. the SMS and email about the same bill) is already waiting.
  static Future<ReviewEntry?> add(
    ExtractedTask task, {
    required String source,
    required String sourceId,
  }) async {
    final entries = await list();
    final id = idFor(sourceId, task);
    final times = TaskTimes.from(task);
    for (final e in entries) {
      if (e.id == id) return null;
      if (e.task.type == task.type &&
          titlesSimilar(e.task.title, task.title) &&
          _sameTime(e.times, times)) {
        return null;
      }
    }
    final entry = ReviewEntry(
      id: id,
      task: task,
      source: source,
      sourceId: sourceId,
      createdAt: DateTime.now(),
    );
    entries.add(entry);
    if (entries.length > _maxEntries) {
      entries.removeRange(0, entries.length - _maxEntries); // drop the oldest
    }
    await _save(entries);
    return entry;
  }

  static Future<void> remove(String id) async {
    final entries = await list();
    entries.removeWhere((e) => e.id == id);
    await _save(entries);
  }

  static bool _sameTime(TaskTimes? a, TaskTimes? b) {
    if (a == null || b == null) return a == null && b == null;
    return a.overlaps(b);
  }

  /// Deletes every waiting task (used when you sign out).
  static Future<void> clear() => SharedPreferencesAsync().remove(_kKey);

  static Future<void> _save(List<ReviewEntry> entries) async =>
      SharedPreferencesAsync().setString(
        _kKey,
        await Vault.seal(jsonEncode([for (final e in entries) e.toJson()])),
      );
}
