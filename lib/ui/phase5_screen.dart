import 'package:flutter/material.dart';

import '../background/background.dart';
import '../background/run_log.dart';
import '../notify/notification_service.dart';
import '../pipeline/review_actions.dart';
import '../pipeline/review_store.dart';
import '../system/system_settings.dart';
import 'phase1_screen.dart';
import 'phase2_screen.dart';
import 'phase3_screen.dart';
import 'phase4_screen.dart';
import 'widgets.dart';

/// Phase 5: background sync every 15 minutes, keeping TaskBot alive on vivo,
/// and the list of tasks waiting for your review.
class Phase5Screen extends StatefulWidget {
  const Phase5Screen({super.key});

  @override
  State<Phase5Screen> createState() => _Phase5ScreenState();
}

class _Phase5ScreenState extends State<Phase5Screen>
    with WidgetsBindingObserver {
  bool? _batteryOk;
  List<RunLogEntry> _runs = [];
  List<ReviewEntry> _reviews = [];
  bool _busy = false;
  String _status = 'Ready.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.init();
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Coming back from Settings or from a notification: show fresh data.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    bool? battery;
    try {
      battery = await SystemSettings.isIgnoringBatteryOptimizations();
    } catch (_) {}
    final runs = await RunLog.list();
    final reviews = await ReviewStore.list();
    if (!mounted) return;
    setState(() {
      _batteryOk = battery;
      _runs = runs;
      _reviews = reviews.reversed.toList(); // newest first
    });
  }

  Future<void> _runNow() async {
    await runBackgroundSyncNow();
    if (!mounted) return;
    setState(
      () => _status =
          '⏳ Background sync started. It usually takes '
          '10–60 seconds. Pull down on this screen to refresh the log.',
    );
  }

  Future<void> _review(ReviewEntry e, String action) async {
    setState(() {
      _busy = true;
      _status = action == kActionAdd
          ? 'Adding "${e.task.title}" to Calendar…'
          : 'Dismissing…';
    });
    final done = await ReviewActions.apply(e.id, action, allowUi: true);
    await _refresh();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = !done
          ? '⚠️ Could not add it right now (no internet?). Try again.'
          : action == kActionAdd
          ? '✅ Added "${e.task.title}" to Calendar.'
          : 'Dismissed "${e.task.title}".';
    });
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final lastRun = _runs.isEmpty ? null : _runs.first.time;
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaskBot · Phase 5'),
        actions: [
          PopupMenuButton<Widget>(
            tooltip: 'Older test screens',
            onSelected: _open,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: Phase4Screen(),
                child: Text('Phase 4 (SMS)'),
              ),
              PopupMenuItem(
                value: Phase3Screen(),
                child: Text('Phase 3 (Gmail)'),
              ),
              PopupMenuItem(
                value: Phase2Screen(),
                child: Text('Phase 2 (Gemini key)'),
              ),
              PopupMenuItem(
                value: Phase1Screen(),
                child: Text('Phase 1 (Google sign-in)'),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _keepAliveCard(),
            _syncCard(lastRun),
            ResultBox(text: _status, busy: _busy),
            const SizedBox(height: 12),
            _reviewCard(),
          ],
        ),
      ),
    );
  }

  Widget _keepAliveCard() {
    final ok = _batteryOk;
    return StepCard(
      number: 1,
      title: 'Keep TaskBot running (vivo)',
      done: ok == true,
      subtitle:
          'vivo phones stop background apps to save battery. '
          'Do these once:\n'
          '1. Battery: tap "Allow" below if it is not ✅.\n'
          '2. Tap "Open vivo power settings", find TaskBot and turn it ON '
          '(allow high background power use). If App info opens instead, '
          'tap Battery → "Allow background activity" / "Unrestricted".\n'
          '3. Autostart: in vivo Settings, search "Autostart" and turn '
          'TaskBot ON.\n'
          '4. Open Recent apps, long-press TaskBot (or pull its card down) '
          'and tap the lock icon.',
      extra: Row(
        children: [
          Icon(
            ok == true ? Icons.check_circle : Icons.battery_alert,
            color: ok == true ? Colors.green : Colors.orange,
            size: 20,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              ok == null
                  ? 'Battery: checking…'
                  : ok
                  ? 'Battery: not restricted ✅'
                  : 'Battery: restricted (TaskBot may be stopped)',
            ),
          ),
          if (ok == false)
            TextButton(
              onPressed: SystemSettings.requestIgnoreBatteryOptimizations,
              child: const Text('Allow'),
            ),
        ],
      ),
      button: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonal(
            onPressed: SystemSettings.openVivoBackgroundSettings,
            child: const Text('Open vivo power settings'),
          ),
          OutlinedButton(
            onPressed: SystemSettings.openAppInfo,
            child: const Text('Open App info'),
          ),
        ],
      ),
    );
  }

  Widget _syncCard(DateTime? lastRun) {
    return StepCard(
      number: 2,
      title: 'Background sync (every 15 minutes)',
      done:
          lastRun != null &&
          DateTime.now().difference(lastRun) < const Duration(minutes: 40),
      subtitle:
          'TaskBot checks new SMS and Gmail by itself about every '
          '15 minutes when there is internet (Android may delay it a bit). '
          'Each run is listed below, so you can see it kept working while '
          'the app was closed.\n'
          'Last run: ${lastRun == null ? 'not yet' : _ago(lastRun)}',
      extra: _runs.isEmpty
          ? const Text(
              'No background runs yet.',
              style: TextStyle(fontStyle: FontStyle.italic),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in _runs.take(20))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          r.ok ? Icons.check : Icons.error_outline,
                          size: 16,
                          color: r.ok ? Colors.green : Colors.red,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${_clock(r.time)} · ${r.kind}\n${r.summary}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
      button: FilledButton.icon(
        onPressed: _runNow,
        icon: const Icon(Icons.play_arrow),
        label: const Text('Run background sync now (test)'),
      ),
    );
  }

  Widget _reviewCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Waiting for your review (${_reviews.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Tasks TaskBot was not sure about. The same buttons '
              'are on their notifications.',
            ),
            const Divider(),
            if (_reviews.isEmpty)
              const Text(
                'Nothing to review.',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
            for (final e in _reviews)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.task.title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      '${e.times == null ? 'Date unclear' : friendlyTime(e.task.start)}'
                      ' · from ${e.source}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: _busy || e.times == null
                              ? null
                              : () => _review(e, kActionAdd),
                          child: const Text('Add'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _review(e, kActionDismiss),
                          child: const Text('Dismiss'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  static String _clock(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.day}/${t.month} ${two(t.hour)}:${two(t.minute)}';
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ${d.inMinutes % 60} min ago';
    return _clock(t);
  }
}
