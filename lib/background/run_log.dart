import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One background run, shown on the Phase 5 screen.
class RunLogEntry {
  RunLogEntry(this.time, this.kind, this.summary, this.ok);

  factory RunLogEntry.fromJson(Map<String, dynamic> j) => RunLogEntry(
    DateTime.fromMillisecondsSinceEpoch(j['t'] as int? ?? 0),
    j['k'] as String? ?? '',
    j['s'] as String? ?? '',
    j['ok'] as bool? ?? true,
  );

  final DateTime time;
  final String kind; // "15-min sync", "SMS job", "Review button"
  final String summary;
  final bool ok;

  Map<String, dynamic> toJson() => {
    't': time.millisecondsSinceEpoch,
    'k': kind,
    's': summary,
    'ok': ok,
  };
}

/// What the background jobs did, so you can check that TaskBot kept running
/// all day without being opened. Keeps the newest 300 runs (about 3 days).
class RunLog {
  static const _kKey = 'bg_run_log';
  static const _max = 300;

  static Future<void> add(String kind, String summary, {bool ok = true}) async {
    final prefs = SharedPreferencesAsync();
    final entries = await list();
    entries.insert(0, RunLogEntry(DateTime.now(), kind, summary, ok));
    if (entries.length > _max) entries.removeRange(_max, entries.length);
    await prefs.setString(
      _kKey,
      jsonEncode([for (final e in entries) e.toJson()]),
    );
  }

  /// Newest first.
  static Future<List<RunLogEntry>> list() async {
    final raw = await SharedPreferencesAsync().getString(_kKey);
    if (raw == null) return [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          RunLogEntry.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
    } catch (_) {
      return [];
    }
  }
}
