import 'package:flutter/material.dart';

import '../pipeline/extractor.dart';
import '../pipeline/sync_pipeline.dart';
import '../sources/sms_source.dart';
import 'disclosures.dart';
import 'widgets.dart';

/// Developer test screen for messages: TaskBot reads new SMS and chats from
/// notifications (no SMS permission). Check now, or try a typed message.
class Phase4Screen extends StatefulWidget {
  const Phase4Screen({super.key});

  @override
  State<Phase4Screen> createState() => _Phase4ScreenState();
}

class _Phase4ScreenState extends State<Phase4Screen>
    with WidgetsBindingObserver {
  bool? _access;
  bool _busy = false;
  String _status = 'Ready.';
  final _text = TextEditingController(
    text: 'Doctor appointment tomorrow at 11:30 AM at Apollo Hospital',
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final access = await SmsSource.hasAccess();
    if (mounted) setState(() => _access = access);
  }

  Future<void> _run(String label, Future<SyncReport> Function() work) async {
    setState(() {
      _busy = true;
      _status = '$label…';
    });
    final r = await work();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = _describe(r);
    });
  }

  String _describe(SyncReport r) {
    if (r.note != null) return 'Not checked: ${r.note}.';
    if (r.hasError) return 'Problem: ${r.error}';
    final parts = [
      'Checked ${r.messagesScanned} message(s), '
          'skipped ${r.messagesSkipped} on the phone (OTP or ad).',
      if (r.eventsCreated.isNotEmpty) 'Added: ${r.eventsCreated.join(', ')}',
      if (r.tasksNeedingReview.isNotEmpty)
        'Asked you: ${r.tasksNeedingReview.join(', ')}',
      if (r.moreWaiting) 'More messages are waiting: check again.',
    ];
    return parts.join('\n');
  }

  Future<void> _checkNow() =>
      _run('Checking messages', () => SyncPipeline.syncSms(allowUi: true));

  Future<void> _tryText() {
    final text = _text.text.trim();
    if (text.isEmpty) return Future.value();
    final msg = InputMessage(
      id: 'sms_test_${DateTime.now().millisecondsSinceEpoch}',
      source: 'sms',
      from: 'Test message',
      receivedAt: DateTime.now(),
      body: text,
    );
    return _run(
      'Checking the test message',
      () => SyncPipeline.processMessageNow(msg, allowUi: true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = _access == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Messages (test)')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          24 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          StepCard(
            number: 1,
            title: 'Notification access',
            subtitle: access
                ? 'On: new SMS and chats are seen.'
                : 'Off: TaskBot can\'t see new SMS and chats.',
            done: access,
            button: OutlinedButton(
              onPressed: access
                  ? SmsSource.openAccess
                  : () => explainMessageAccess(context),
              child: Text(access ? 'Open' : 'Allow'),
            ),
          ),
          StepCard(
            number: 2,
            title: 'Check messages now',
            subtitle: 'New SMS and chats from the last 2 days.',
            button: FilledButton(
              onPressed: _busy ? null : _checkNow,
              child: const Text('Check'),
            ),
          ),
          StepCard(
            number: 3,
            title: 'Try a typed message',
            subtitle: 'Checked like a real SMS (uses Gemini).',
            button: FilledButton(
              onPressed: _busy ? null : _tryText,
              child: const Text('Try'),
            ),
            extra: TextField(
              controller: _text,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Message text'),
            ),
          ),
          const SizedBox(height: 8),
          ResultBox(text: _status, busy: _busy),
        ],
      ),
    );
  }
}
