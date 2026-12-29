import 'package:flutter/material.dart';

import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../pipeline/extractor.dart';
import '../system/system_settings.dart';
import 'theme.dart';
import 'widgets.dart';

/// Add, test or remove the Gemini API key (the AI that reads messages).
class GeminiKeyScreen extends StatefulWidget {
  const GeminiKeyScreen({super.key});

  @override
  State<GeminiKeyScreen> createState() => _GeminiKeyScreenState();
}

class _GeminiKeyScreenState extends State<GeminiKeyScreen> {
  final _ctrl = TextEditingController();
  bool _hasKey = false;
  bool _busy = false;
  bool _hidden = true;
  String? _result;
  bool _ok = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final key = await ApiKeyStore.read();
    if (mounted) setState(() => _hasKey = key != null && key.isNotEmpty);
  }

  /// Tries the key on a made-up message, so a wrong key is caught now.
  Future<String?> _test(String key) async {
    try {
      final settings = await AppSettings.load();
      await extractTasks(key, [
        InputMessage(
          id: 'key_test',
          source: 'sms',
          from: 'Test',
          receivedAt: DateTime.now(),
          body: 'Meeting with Ravi tomorrow at 4 pm',
        ),
      ], model: settings.model);
      return null;
    } catch (e) {
      return '$e';
    }
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    final key = _ctrl.text.trim();
    if (key.length < 20) {
      return setState(() {
        _ok = false;
        _result = "That doesn't look like a full key. Copy it again.";
      });
    }
    setState(() {
      _busy = true;
      _result = 'Checking the key…';
    });
    final error = await _test(key);
    if (error == null) await ApiKeyStore.save(key);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = error == null;
      _result = error == null
          ? 'Key works and is saved, encrypted, on this phone.'
          : 'This key did not work, so it was not saved.\n$error';
      if (error == null) _ctrl.clear();
    });
    await _load();
  }

  Future<void> _testSaved() async {
    setState(() {
      _busy = true;
      _result = 'Checking your saved key…';
    });
    final key = await ApiKeyStore.read();
    final error = key == null ? 'No key saved.' : await _test(key);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _ok = error == null;
      _result = error == null ? 'Your key works.' : 'Problem: $error';
    });
  }

  Future<void> _remove() async {
    await ApiKeyStore.remove();
    setState(() {
      _ok = false;
      _result = 'Key removed. TaskBot cannot check messages until you add one.';
    });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Gemini key')),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
          children: [
            Text(
              'TaskBot uses Google Gemini to understand your messages. '
              'The key is free and is stored encrypted on this phone only.',
              style: TextStyle(color: p.soft, height: 1.5),
            ),
            const SizedBox(height: 18),
            if (_hasKey)
              NoticeCard(
                color: p.ok,
                title: 'A key is saved',
                text: 'Paste a new one below to replace it.',
              )
            else ...[
              const SectionLabel('How to get a key', top: 6),
              for (final (i, step) in const [
                'Tap "Get a free key" and sign in with Google.',
                'Tap "Create API key" and copy it.',
                'Come back here and paste it below.',
              ].indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 32,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: MonoLabel('0${i + 1}', color: p.accent),
                        ),
                      ),
                      Expanded(child: Text(step)),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () => SystemSettings.openUrl(
                    'https://aistudio.google.com/apikey',
                  ),
                  icon: const Icon(Icons.open_in_new, size: 18),
                  label: const Text('Get a free key'),
                ),
              ),
            ],
            const SizedBox(height: 24),
            TextField(
              controller: _ctrl,
              obscureText: _hidden,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(fontFamily: Fonts.mono),
              decoration: InputDecoration(
                labelText: _hasKey ? 'New key' : 'Paste your key',
                suffixIcon: IconButton(
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Save and test'),
            ),
            if (_hasKey) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _testSaved,
                      child: const Text('Test saved key'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextButton(
                      style: TextButton.styleFrom(foregroundColor: p.bad),
                      onPressed: _busy ? null : _remove,
                      child: const Text('Remove key'),
                    ),
                  ),
                ],
              ),
            ],
            if (_result != null) ...[
              const SizedBox(height: 16),
              _busy
                  ? ResultBox(text: _result!, busy: true)
                  : NoticeCard(color: _ok ? p.ok : p.ink, title: _result!),
            ],
          ],
        ),
      ),
    );
  }
}
