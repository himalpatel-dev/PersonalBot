import 'package:flutter/material.dart';

import '../auth/google_auth.dart';
import '../data/api_key_store.dart';
import '../notify/notification_service.dart';
import '../pipeline/extractor.dart';
import '../pipeline/sync_pipeline.dart';
import '../sources/sms_source.dart';
import 'phase1_screen.dart';
import 'phase2_screen.dart';
import 'phase3_screen.dart';
import 'widgets.dart';

/// Phase 4 Screen: SMS Catch-up & Live Receiver
class Phase4Screen extends StatefulWidget {
  const Phase4Screen({super.key});

  @override
  State<Phase4Screen> createState() => _Phase4ScreenState();
}

class _Phase4ScreenState extends State<Phase4Screen> {
  bool _hasSmsPermission = false;
  bool _listenerActive = false;
  bool _hasGoogleAuth = false;
  bool _hasGeminiKey = false;
  bool _busy = false;
  String _status = 'Ready.';
  final _testSmsCtrl = TextEditingController(
    text: 'Doctor appointment tomorrow at 11:30 AM at Apollo Hospital',
  );

  final List<String> _liveEvents = [];
  SyncReport? _lastSmsReport;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _testSmsCtrl.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await NotificationService.init();
    await _refresh();
    if (_hasSmsPermission) {
      await _startLiveListener();
    }
  }

  Future<void> _refresh() async {
    final hasPerm = await SmsSource.hasPermissions();
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    if (!mounted) return;
    setState(() {
      _hasSmsPermission = hasPerm;
      _hasGoogleAuth = email != null;
      _hasGeminiKey = key != null && key.isNotEmpty;
    });
  }

  Future<void> _requestPermissions() async {
    setState(() => _busy = true);
    final granted = await SmsSource.requestPermissions();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasSmsPermission = granted;
      _status = granted
          ? '✅ SMS permissions granted!'
          : '❌ SMS permissions denied.';
    });
    if (granted) {
      await _startLiveListener();
    }
  }

  Future<void> _startLiveListener() async {
    await SmsSource.startListening(
      onForegroundMessage: (msg) async {
        if (!mounted) return;
        setState(() {
          _status = '📩 Live SMS received from ${msg.from}!';
          _liveEvents.insert(0, '${msg.from}: "${msg.body}"');
        });
        final report = await SyncPipeline.processIncomingSms(
          msg,
          allowUi: true,
        );
        if (!mounted) return;
        setState(() => _status = _describe(report, live: true));
      },
    );
    if (mounted) setState(() => _listenerActive = true);
  }

  Future<void> _scanInbox() async {
    setState(() {
      _busy = true;
      _status = 'Scanning recent SMS inbox messages…';
    });
    final report = await SyncPipeline.syncSms(count: 25, allowUi: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lastSmsReport = report;
      if (report.note != null) {
        _status = 'ℹ️ SMS: ${report.note}';
      } else if (report.hasError && report.messagesScanned == 0) {
        _status = '❌ SMS scan failed: ${report.error}';
      } else if (report.hasError) {
        _status =
            '⚠️ SMS scan partly done: ${report.messagesFailed} SMS '
            'could not be checked and will be tried again next scan.\n'
            'Reason: ${report.error}';
      } else if (report.messagesScanned == 0) {
        _status = '✅ No new SMS messages found since last check.';
      } else {
        _status =
            '✅ SMS scan finished! Scanned ${report.messagesScanned} message(s), '
            'found ${report.tasksExtracted} task(s), added ${report.eventsCreated.length} to Calendar.';
      }
      if (report.moreWaiting) {
        _status += '\n📥 More new SMS are waiting. Tap "Scan SMS inbox" again.';
      }
    });
  }

  /// One line about what happened to a single SMS.
  String _describe(SyncReport r, {bool live = false}) {
    final what = live ? 'incoming SMS' : 'test SMS';
    if (r.note != null) return 'ℹ️ Not checked: SMS ${r.note}.';
    if (r.hasError) {
      final retry = live
          ? 'The next inbox scan will try it again.'
          : 'Tap the button to try again.';
      return r.messagesFailed > 0
          ? '⚠️ Could not check the $what yet. $retry\nReason: ${r.error}'
          : '❌ ${r.error}';
    }
    if (r.messagesScanned == 0) return 'This SMS was already processed.';
    if (r.messagesSkipped > 0) {
      return 'Skipped on the phone (OTP or promotional SMS).';
    }
    if (r.eventsCreated.isNotEmpty) {
      return '✅ Added to Calendar: ${r.eventsCreated.join(', ')}';
    }
    if (r.tasksNeedingReview.isNotEmpty) {
      return '❓ Task needs your review: ${r.tasksNeedingReview.join(', ')}';
    }
    if (r.tasksExtracted > 0) {
      return 'Task found, but it was already in your Calendar '
          'or too unsure to add.';
    }
    return 'No actionable task found in the $what.';
  }

  Future<void> _simulateSms() async {
    final text = _testSmsCtrl.text.trim();
    if (text.isEmpty) return;

    setState(() {
      _busy = true;
      _status = 'Processing test SMS…';
    });

    final msg = InputMessage(
      id: 'sms_sim_${DateTime.now().millisecondsSinceEpoch}',
      source: 'sms',
      from: 'Hospital / Clinic',
      receivedAt: DateTime.now(),
      body: text,
    );

    final report = await SyncPipeline.processIncomingSms(msg, allowUi: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = _describe(report);
      for (final title in [
        ...report.eventsCreated,
        ...report.tasksNeedingReview,
      ]) {
        _liveEvents.insert(0, 'Test SMS: $title');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaskBot · Phase 4 (SMS)'),
        actions: [
          IconButton(
            tooltip: 'Phase 3 (Gmail sync)',
            icon: const Icon(Icons.mark_email_unread_outlined),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const Phase3Screen())),
          ),
          IconButton(
            tooltip: 'Phase 2 (Extractor tests)',
            icon: const Icon(Icons.psychology_outlined),
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const Phase2Screen())),
          ),
          IconButton(
            tooltip: 'Phase 1 (Auth & Calendar tests)',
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
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            margin: const EdgeInsets.only(bottom: 16),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'SMS & Pipeline Status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        _hasSmsPermission ? Icons.check_circle : Icons.warning,
                        size: 18,
                        color: _hasSmsPermission ? Colors.green : Colors.amber,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _hasSmsPermission
                            ? 'SMS Permission: Granted'
                            : 'SMS Permission: Not Granted',
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        _listenerActive
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 18,
                        color: _listenerActive ? Colors.green : Colors.grey,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _listenerActive
                            ? 'Live SMS Listener: Active (listening for new SMS)'
                            : 'Live SMS Listener: Inactive',
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        _hasGoogleAuth && _hasGeminiKey
                            ? Icons.check_circle
                            : Icons.error,
                        size: 18,
                        color: _hasGoogleAuth && _hasGeminiKey
                            ? Colors.green
                            : Colors.red,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _hasGoogleAuth && _hasGeminiKey
                              ? 'Google Calendar & Gemini: Ready'
                              : !_hasGoogleAuth
                              ? 'Not ready: sign in to Google (Phase 1 screen)'
                              : 'Not ready: save your Gemini key (Phase 2 screen)',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (!_hasSmsPermission)
            Card(
              color: Theme.of(context).colorScheme.errorContainer,
              margin: const EdgeInsets.only(bottom: 16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'SMS Permissions Required',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'TaskBot needs SMS permissions to detect incoming time-bound appointments, bills, and meetings.',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _busy ? null : _requestPermissions,
                      child: const Text('Grant SMS Permissions'),
                    ),
                  ],
                ),
              ),
            ),
          StepCard(
            number: 1,
            title: 'Scan Recent SMS Inbox (Catch-Up)',
            subtitle:
                'Reads recent SMS messages from your inbox, skips OTPs on the phone, '
                'extracts tasks with Gemini, and adds them to Calendar.',
            button: FilledButton.icon(
              onPressed: _busy || !_hasSmsPermission ? null : _scanInbox,
              icon: const Icon(Icons.sync),
              label: const Text('Scan SMS inbox'),
            ),
          ),
          StepCard(
            number: 2,
            title: 'Test Live SMS Processing',
            subtitle:
                'Simulate an incoming SMS message to test instantaneous extraction, '
                'Calendar addition, and local notification.',
            extra: TextField(
              controller: _testSmsCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: 'SMS text to simulate',
              ),
            ),
            button: FilledButton.icon(
              onPressed: _busy ? null : _simulateSms,
              icon: const Icon(Icons.send_outlined),
              label: const Text('Simulate & Process SMS'),
            ),
          ),
          const SizedBox(height: 8),
          ResultBox(text: _status, busy: _busy),
          if (_lastSmsReport != null) ...[
            const SizedBox(height: 16),
            _buildReportCard(_lastSmsReport!),
          ],
          if (_liveEvents.isNotEmpty) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Recent Intercepted SMS Activity',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Divider(),
                    for (final ev in _liveEvents.take(5))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '• $ev',
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportCard(SyncReport report) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'SMS Sync Report',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Divider(),
            Text('• SMS messages checked: ${report.messagesScanned}'),
            Text('• Skipped (OTPs/promos/refused): ${report.messagesSkipped}'),
            Text('• Tasks identified: ${report.tasksExtracted}'),
            if (report.messagesFailed > 0)
              Text(
                '• Waiting to retry: ${report.messagesFailed}',
                style: const TextStyle(color: Colors.red),
              ),
            if (report.eventsCreated.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '📅 Added to Calendar (${report.eventsCreated.length}):',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final ev in report.eventsCreated)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 4),
                  child: Text(
                    '• $ev',
                    style: const TextStyle(color: Colors.green),
                  ),
                ),
            ],
            if (report.tasksNeedingReview.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '❓ Review suggested:',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final t in report.tasksNeedingReview)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 4),
                  child: Text(
                    '• $t',
                    style: const TextStyle(color: Colors.orange),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
