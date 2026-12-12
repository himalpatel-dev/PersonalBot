import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../auth/google_auth.dart';
import '../config.dart';
import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../pipeline/extractor.dart';
import '../pipeline/language_samples.dart';
import '../pipeline/prefilter.dart';
import '../sources/gmail_source.dart';
import 'phase1_screen.dart';
import 'widgets.dart';

/// Phase 2 tests: does Gemini find the right tasks in YOUR messages?
class Phase2Screen extends StatefulWidget {
  const Phase2Screen({super.key});

  @override
  State<Phase2Screen> createState() => _Phase2ScreenState();
}

/// What happened to one message.
class _Result {
  _Result(
    this.msg, {
    this.tasks = const [],
    this.skipped,
    this.error,
    this.expected,
  });
  final InputMessage msg;
  final List<ExtractedTask> tasks;
  final String? skipped;
  final String? error;
  final String? expected; // language samples: what it should find
}

class _Phase2ScreenState extends State<Phase2Screen> {
  final _keyCtrl = TextEditingController();
  final _textCtrl = TextEditingController();

  String? _email;
  bool _hasKey = false;
  String _model = kGeminiModel;
  bool _busy = false;
  String _status = 'Ready.';
  List<_Result> _results = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    final settings = await AppSettings.load();
    if (!mounted) return;
    setState(() {
      _email = email;
      _hasKey = key != null && key.isNotEmpty;
      _model = settings.model;
    });
  }

  Future<void> _run(String label, Future<String> Function() action) async {
    FocusScope.of(context).unfocus(); // hide the keyboard
    setState(() {
      _busy = true;
      _status = '$label…';
    });
    String status;
    try {
      status = await action();
    } catch (e) {
      status = '❌ $label failed:\n$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
    });
    await _refresh();
  }

  void _setStatus(String s) {
    if (mounted) setState(() => _status = s);
  }

  // ---- Actions ----

  void _saveKey() => _run('Saving key', () async {
    final key = _keyCtrl.text.trim();
    if (key.length < 20) return '❌ That doesn\'t look like a full key.';
    await ApiKeyStore.save(key);
    _keyCtrl.clear();
    return '✅ Key saved (encrypted on this phone).';
  });

  void _removeKey() => _run('Removing key', () async {
    await ApiKeyStore.remove();
    return 'Key removed.';
  });

  void _signIn() => _run('Signing in', () async {
    final email = await GoogleAuth.signIn();
    return '✅ Signed in as $email';
  });

  void _testEmails() => _run('Email test', () async {
    final key = await ApiKeyStore.read();
    if (key == null) return '❌ Save your Gemini key first (card 1).';
    final client = await GoogleAuth.authClient(allowUi: true);
    if (client == null) return '❌ Sign in with Google first.';

    _setStatus('Reading your 20 newest emails from Gmail…');
    final List<InputMessage> emails;
    try {
      emails = await GmailSource(client).fetchRecent(count: 20);
    } finally {
      client.close();
    }
    final results = await _extract(key, emails);
    if (mounted) setState(() => _results = results);
    return _summary(results);
  });

  void _testText() => _run('Text test', () async {
    final key = await ApiKeyStore.read();
    if (key == null) return '❌ Save your Gemini key first (card 1).';
    final text = _textCtrl.text.trim();
    if (text.isEmpty) return '❌ Paste a message into the box first.';
    final msg = InputMessage(
      id: 'pasted_${DateTime.now().millisecondsSinceEpoch}',
      source: 'sms',
      from: 'Pasted text',
      receivedAt: DateTime.now(),
      body: text,
    );
    final results = await _extract(key, [msg]);
    if (mounted) setState(() => _results = results);
    return _summary(results);
  });

  /// Made-up Hindi / Gujarati / Hinglish messages, "received" at 9 AM today.
  void _testLanguages() => _run('Hindi & Gujarati test', () async {
    final key = await ApiKeyStore.read();
    if (key == null) return '❌ Save your Gemini key first (card 1).';
    final now = DateTime.now();
    final morning = DateTime(now.year, now.month, now.day, 9);
    final msgs = <InputMessage>[];
    final expected = <String, String>{};
    final samples = languageSamples(now);
    for (var i = 0; i < samples.length; i++) {
      final id = 'sample_${i + 1}';
      msgs.add(
        InputMessage(
          id: id,
          source: 'sms',
          from: 'Sample ${i + 1}',
          receivedAt: morning,
          body: samples[i].text,
        ),
      );
      expected[id] = samples[i].expected;
    }
    final results = await _extract(key, msgs, expected: expected);
    if (mounted) setState(() => _results = results);
    await _saveReport(results);
    return _summary(results);
  });

  /// Saves the sample results on the phone, so they can be compared over
  /// USB without retyping them. Only the made-up samples are saved.
  Future<void> _saveReport(List<_Result> results) async {
    try {
      final b = StringBuffer('Model: $_model\n');
      for (final r in results) {
        b.writeln('${r.msg.id} | expected: ${r.expected}');
        if (r.skipped != null) b.writeln('   skipped: ${r.skipped}');
        if (r.error != null) b.writeln('   error: ${r.error}');
        if (r.tasks.isEmpty && r.skipped == null && r.error == null) {
          b.writeln('   got: no task');
        }
        for (final t in r.tasks) {
          b.writeln(
            '   got: ${t.type} | ${t.title} | ${t.start}'
            '${t.allDay ? ' (all day)' : ''} | ${t.confidence}',
          );
        }
      }
      final dir = await getApplicationSupportDirectory();
      await File('${dir.path}/language_test.txt').writeAsString(b.toString());
    } catch (_) {}
  }

  /// Local filter first, then Gemini in batches of 10.
  Future<List<_Result>> _extract(
    String key,
    List<InputMessage> msgs, {
    Map<String, String> expected = const {},
  }) async {
    final results = <String, _Result>{};
    final toSend = <InputMessage>[];
    for (final m in msgs) {
      final reason = skipReason(
        m.body,
        subject: m.subject,
        from: m.from,
        source: m.source,
      );
      if (reason != null) {
        results[m.id] = _Result(m, skipped: reason, expected: expected[m.id]);
      } else {
        toSend.add(m);
      }
    }

    for (var i = 0; i < toSend.length; i += 10) {
      final batch = toSend.sublist(i, (i + 10).clamp(0, toSend.length));
      _setStatus(
        'Asking Gemini about messages '
        '${i + 1}–${i + batch.length} of ${toSend.length}…',
      );
      try {
        final tasks = await extractTasks(key, batch, model: _model);
        for (final m in batch) {
          results[m.id] = _Result(
            m,
            tasks: tasks.where((t) => t.sourceId == m.id).toList(),
            expected: expected[m.id],
          );
        }
      } catch (e) {
        for (final m in batch) {
          results[m.id] = _Result(
            m,
            error: e.toString(),
            expected: expected[m.id],
          );
        }
      }
    }
    // Keep the original order (newest first).
    return [for (final m in msgs) results[m.id]!];
  }

  String _summary(List<_Result> r) {
    final tasks = r.fold<int>(0, (n, x) => n + x.tasks.length);
    final skipped = r.where((x) => x.skipped != null).length;
    final errors = r.where((x) => x.error != null).length;
    return '${errors == 0 ? '✅' : '⚠️'} Checked ${r.length} message(s): '
        '$tasks task(s) found, $skipped skipped on the phone, $errors error(s).\n'
        'Scroll down and check each result. Is it right?';
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    final signedIn = _email != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaskBot · Phase 2 tests'),
        actions: [
          IconButton(
            tooltip: 'Phase 1 tests',
            icon: const Icon(Icons.science_outlined),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const Phase1Screen())),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          StepCard(
            number: 1,
            title: 'Gemini API key',
            subtitle: _hasKey
                ? 'Saved on this phone (encrypted). Model: $_model'
                : 'Paste the key from Google AI Studio. It starts with "AIza" '
                      'and stays only on this phone.',
            done: _hasKey,
            extra: _hasKey
                ? null
                : TextField(
                    controller: _keyCtrl,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      labelText: 'Gemini API key',
                    ),
                  ),
            button: _hasKey
                ? OutlinedButton(
                    onPressed: _busy ? null : _removeKey,
                    child: const Text('Remove key'),
                  )
                : FilledButton(
                    onPressed: _busy ? null : _saveKey,
                    child: const Text('Save key'),
                  ),
          ),
          StepCard(
            number: 2,
            title: 'Test with your latest emails',
            subtitle:
                'Reads your 20 newest inbox emails (no promotions/'
                'social), skips OTP emails on the phone, and sends the rest '
                'to Gemini to find tasks.',
            button: signedIn
                ? FilledButton(
                    onPressed: _busy || !_hasKey ? null : _testEmails,
                    child: const Text('Run email test'),
                  )
                : FilledButton(
                    onPressed: _busy ? null : _signIn,
                    child: const Text('Sign in with Google first'),
                  ),
          ),
          StepCard(
            number: 3,
            title: 'Test with your own text',
            subtitle:
                'Paste any SMS or message, e.g. "Your credit card bill '
                'of Rs 4,520 is due on 25-Nov".',
            extra: TextField(
              controller: _textCtrl,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'Message text',
              ),
            ),
            button: FilledButton(
              onPressed: _busy || !_hasKey ? null : _testText,
              child: const Text('Find tasks'),
            ),
          ),
          StepCard(
            number: 4,
            title: 'Test Hindi & Gujarati messages',
            subtitle:
                '10 made-up messages in Hindi, '
                'Gujarati and Hinglish (like "aaj aapka daat ka appointment '
                'hai"). Each result shows what TaskBot should find.',
            button: FilledButton(
              onPressed: _busy || !_hasKey ? null : _testLanguages,
              child: const Text('Run language test'),
            ),
          ),
          ResultBox(text: _status, busy: _busy),
          const SizedBox(height: 12),
          for (final r in _results) _ResultCard(r),
        ],
      ),
    );
  }
}

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Wed 19 Nov" or "Wed 19 Nov, 4:30 PM" in the phone's local time.
String _fmt(DateTime t, {bool withTime = true}) {
  final day = '${_days[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';
  if (!withTime) return day;
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return '$day, $h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// A task's date in local time; falls back to the raw text if unparseable.
String _when(ExtractedTask t) {
  final parsed = DateTime.tryParse(t.start);
  if (parsed == null) return t.start;
  return t.allDay
      ? '${_fmt(parsed, withTime: false)} (all day)'
      : _fmt(parsed.toLocal());
}

class _ResultCard extends StatelessWidget {
  const _ResultCard(this.r);
  final _Result r;

  static const _icons = {
    'meeting': '👥',
    'appointment': '🩺',
    'deadline': '⏰',
    'payment': '💳',
    'delivery': '📦',
    'call': '📞',
    'buy': '🛒',
    'sell': '💰',
    'other': '📌',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = r.msg;
    final heading = m.subject?.isNotEmpty == true
        ? m.subject!
        : (m.body.length > 60 ? '${m.body.substring(0, 60)}…' : m.body);

    final List<Widget> lines;
    if (r.skipped != null) {
      lines = [Text('⏭️ Skipped on phone: ${r.skipped}')];
    } else if (r.error != null) {
      lines = [
        Text('❌ ${r.error}', style: TextStyle(color: theme.colorScheme.error)),
      ];
    } else if (r.tasks.isEmpty) {
      lines = [const Text('— No task found')];
    } else {
      lines = [
        for (final t in r.tasks)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${_icons[t.type] ?? '📌'} ${t.title}\n'
              '    ${t.type} · ${_when(t)}'
              '${t.location != null ? ' · ${t.location}' : ''}'
              ' · confidence: ${t.confidence}',
            ),
          ),
      ];
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${m.source == 'gmail' ? '📧' : '💬'} $heading',
              style: theme.textTheme.titleSmall,
            ),
            Text(
              '${m.from} · received ${_fmt(m.receivedAt)}',
              style: theme.textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (r.expected != null)
              Text(
                'Expected: ${r.expected}',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontStyle: FontStyle.italic,
                ),
              ),
            const SizedBox(height: 6),
            ...lines,
          ],
        ),
      ),
    );
  }
}
