import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'extractor.dart';
import 'prefilter.dart' show kOtpReason;

/// What happened to a message, best first (the icon shows the best one).
enum ActivityKind { skipped, noTask, retry, duplicate, review, added }

/// One checked message and what TaskBot did with it.
class ActivityEntry {
  ActivityEntry({
    required this.time,
    required this.source,
    required this.from,
    required this.preview,
    required this.kind,
    required this.lines,
  });

  factory ActivityEntry.fromJson(Map<String, dynamic> j) => ActivityEntry(
    time: DateTime.fromMillisecondsSinceEpoch(j['t'] as int? ?? 0),
    source: j['src'] as String? ?? '',
    from: j['from'] as String? ?? '',
    preview: j['p'] as String? ?? '',
    kind: ActivityKind.values.asNameMap()[j['k']] ?? ActivityKind.noTask,
    lines: [for (final l in j['r'] as List? ?? const []) l as String],
  );

  final DateTime time;
  final String source; // "SMS" or "Gmail"
  final String from;
  final String preview; // email subject or start of the SMS
  final ActivityKind kind;
  final List<String> lines; // e.g. "Added: 💳 Pay bill · Fri 28 Nov"

  Map<String, dynamic> toJson() => {
    't': time.millisecondsSinceEpoch,
    'src': source,
    'from': from,
    'p': preview,
    'k': kind.name,
    'r': lines,
  };
}

/// Builds the log entries for one run, one per message.
class ActivityCollector {
  ActivityCollector(List<InputMessage> messages)
    : _messages = {for (final m in messages) m.id: m};

  final Map<String, InputMessage> _messages;
  final _lines = <String, List<String>>{};
  final _kinds = <String, ActivityKind>{};
  final _hidden = <String>{};

  void add(String messageId, ActivityKind kind, String line) {
    if (!_messages.containsKey(messageId)) return;
    (_lines[messageId] ??= []).add(line);
    final old = _kinds[messageId];
    if (old == null || kind.index > old.index) _kinds[messageId] = kind;
  }

  void skip(InputMessage m, String reason) {
    if (reason == kOtpReason) _hidden.add(m.id); // never keep OTP text
    add(m.id, ActivityKind.skipped, 'Skipped: $reason');
  }

  /// Messages Gemini checked without finding anything to do.
  void noTaskUnlessNoted(Iterable<InputMessage> batch) {
    for (final m in batch) {
      if (_lines[m.id] == null) add(m.id, ActivityKind.noTask, 'No task found');
    }
  }

  List<ActivityEntry> entries() {
    final now = DateTime.now();
    return [
      for (final id in _lines.keys)
        ActivityEntry(
          time: now,
          source: _messages[id]!.source == 'sms' ? 'SMS' : 'Gmail',
          from: _messages[id]!.from,
          preview: _hidden.contains(id)
              ? '(text hidden: looks like an OTP)'
              : previewOf(_messages[id]!),
          kind: _kinds[id]!,
          lines: _lines[id]!,
        ),
    ];
  }
}

/// The email subject, or the first 100 characters of the text.
String previewOf(InputMessage m) {
  final subject = m.subject?.trim() ?? '';
  final text = (subject.isNotEmpty ? subject : m.body)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return text.length <= 100 ? text : '${text.substring(0, 100)}…';
}

/// Every checked message with what happened to it, newest last in the file.
/// It stays on the phone (app storage), in its own file, so it's separate
/// from the settings. Old entries are dropped automatically.
class ActivityLog {
  static const _fileName = 'activity_log.jsonl';
  static const _maxBytes = 400 * 1024; // then trim to the newest [_keep]
  static const _keep = 500;

  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/$_fileName');

  /// Never throws: a log problem must not stop the sync.
  static Future<void> addAll(List<ActivityEntry> entries) async {
    if (entries.isEmpty) return;
    try {
      final f = await _file();
      // One JSON object per line; appending is safe even if the app and a
      // background job write at about the same time.
      await f.writeAsString(
        entries.map((e) => '${jsonEncode(e.toJson())}\n').join(),
        mode: FileMode.append,
        flush: true,
      );
      if (await f.length() > _maxBytes) {
        final lines = await f.readAsLines();
        final keep = lines.length > _keep
            ? lines.sublist(lines.length - _keep)
            : lines;
        await f.writeAsString('${keep.join('\n')}\n', flush: true);
      }
    } catch (e) {
      debugPrint('TaskBot: could not write the activity log: $e');
    }
  }

  /// Newest first.
  static Future<List<ActivityEntry>> list() async {
    try {
      final f = await _file();
      if (!await f.exists()) return [];
      final out = <ActivityEntry>[];
      for (final line in await f.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          out.add(
            ActivityEntry.fromJson(
              Map<String, dynamic>.from(jsonDecode(line) as Map),
            ),
          );
        } catch (_) {
          // A half-written line (app killed while writing): skip it.
        }
      }
      return out.reversed.toList();
    } catch (e) {
      debugPrint('TaskBot: could not read the activity log: $e');
      return [];
    }
  }

  static Future<void> clear() async {
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
