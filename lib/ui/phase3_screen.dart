import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/google_auth.dart';
import '../data/api_key_store.dart';
import '../notify/notification_service.dart';
import '../pipeline/sync_pipeline.dart';
import 'phase1_screen.dart';
import 'phase2_screen.dart';
import 'widgets.dart';

/// Phase 3 screen: Live Gmail sync → Gemini extraction → Google Calendar → Notifications.
class Phase3Screen extends StatefulWidget {
  const Phase3Screen({super.key});

  @override
  State<Phase3Screen> createState() => _Phase3ScreenState();
}

class _Phase3ScreenState extends State<Phase3Screen> {
  String? _email;
  bool _hasKey = false;
  String? _historyId;
  bool _busy = false;
  String _status = 'Ready to sync.';
  SyncReport? _lastReport;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await NotificationService.init();
    await _refresh();
  }

  Future<void> _refresh() async {
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    final history = await SharedPreferencesAsync().getString(
      'gmail_history_id',
    );
    if (!mounted) return;
    setState(() {
      _email = email;
      _hasKey = key != null && key.isNotEmpty;
      _historyId = history;
    });
  }

  Future<void> _syncNow({bool resetFirst = false}) async {
    setState(() {
      _busy = true;
      _status = resetFirst
          ? 'Resetting history and scanning last 2 days…'
          : 'Syncing new Gmail messages…';
    });

    if (resetFirst) {
      await SyncPipeline.resetHistory();
    }

    final report = await SyncPipeline.runSync(allowUi: true);

    if (!mounted) return;
    setState(() {
      _busy = false;
      _lastReport = report;
      if (report.note != null) {
        _status = 'ℹ️ Gmail: ${report.note}';
      } else if (report.hasError && report.emailsScanned == 0) {
        _status = '❌ Sync failed: ${report.error}';
      } else if (report.hasError) {
        _status =
            '⚠️ Sync partly done: ${report.messagesFailed} email(s) '
            'could not be checked and will be tried again next sync.\n'
            'Reason: ${report.error}';
      } else if (report.emailsScanned == 0) {
        _status =
            '✅ Inbox is up to date. No new unread messages since last check.';
      } else {
        _status =
            '✅ Sync finished! Scanned ${report.emailsScanned} message(s), '
            'found ${report.tasksExtracted} task(s), '
            'added ${report.eventsCreated.length} to Google Calendar.';
      }
    });

    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _email != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('TaskBot · Phase 3'),
        actions: [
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
                    'System Status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        signedIn ? Icons.check_circle : Icons.error,
                        size: 18,
                        color: signedIn ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        signedIn ? 'Google: $_email' : 'Google: Not signed in',
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(
                        _hasKey ? Icons.check_circle : Icons.error,
                        size: 18,
                        color: _hasKey ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _hasKey
                            ? 'Gemini: Key ready & encrypted'
                            : 'Gemini: Key missing',
                      ),
                    ],
                  ),
                  if (_historyId != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Gmail history anchor: #$_historyId',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
          StepCard(
            number: 1,
            title: 'Gmail Sync Pipeline',
            subtitle:
                'Fetches new emails, passes through on-device OTP filter, '
                'extracts actionable tasks with Gemini, creates Google Calendar '
                'events, and posts phone notifications.',
            done: _lastReport != null && !_lastReport!.hasError,
            button: FilledButton.icon(
              onPressed: _busy || !signedIn || !_hasKey
                  ? null
                  : () => _syncNow(resetFirst: false),
              icon: const Icon(Icons.sync),
              label: const Text('Sync now'),
            ),
          ),
          StepCard(
            number: 2,
            title: 'Full Rescan (Last 2 Days)',
            subtitle:
                'Resets the sync history anchor and scans all non-promo '
                'emails from the last 48 hours for tasks.',
            button: OutlinedButton.icon(
              onPressed: _busy || !signedIn || !_hasKey
                  ? null
                  : () => _syncNow(resetFirst: true),
              icon: const Icon(Icons.replay),
              label: const Text('Reset & scan last 2 days'),
            ),
          ),
          const SizedBox(height: 8),
          ResultBox(text: _status, busy: _busy),
          if (_lastReport != null) ...[
            const SizedBox(height: 16),
            _buildReportDetails(_lastReport!),
          ],
        ],
      ),
    );
  }

  Widget _buildReportDetails(SyncReport report) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sync Summary',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const Divider(),
            Text('• Emails scanned: ${report.emailsScanned}'),
            Text('• Skipped (OTPs/empty/refused): ${report.emailsSkipped}'),
            Text('• Tasks identified: ${report.tasksExtracted}'),
            if (report.messagesFailed > 0)
              Text(
                '• Waiting to retry: ${report.messagesFailed}',
                style: const TextStyle(color: Colors.red),
              ),
            const SizedBox(height: 12),
            if (report.eventsCreated.isNotEmpty) ...[
              Text(
                '📅 Added to Google Calendar (${report.eventsCreated.length}):',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              for (final ev in report.eventsCreated)
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 4),
                  child: Text(
                    '• $ev',
                    style: const TextStyle(color: Colors.green),
                  ),
                ),
              const SizedBox(height: 8),
            ],
            if (report.tasksNeedingReview.isNotEmpty) ...[
              Text(
                '❓ Medium confidence (Review needed):',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              for (final t in report.tasksNeedingReview)
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 4),
                  child: Text(
                    '• $t',
                    style: const TextStyle(color: Colors.orange),
                  ),
                ),
            ],
            if (report.eventsCreated.isEmpty &&
                report.tasksNeedingReview.isEmpty &&
                report.emailsScanned > 0 &&
                !report.hasError)
              const Text(
                'No actionable tasks in scanned emails.',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
          ],
        ),
      ),
    );
  }
}
