import 'package:flutter/material.dart';
import 'package:googleapis/calendar/v3.dart' show Event;

import '../auth/google_auth.dart';
import '../background/digest.dart' show dayKey;
import '../background/run_log.dart';
import '../calendar/calendar_service.dart';
import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../data/settings_changes.dart';
import '../notify/notification_service.dart';
import '../pipeline/extractor.dart' show isoWithOffset;
import '../pipeline/review_actions.dart';
import '../pipeline/review_store.dart';
import '../pipeline/sync_pipeline.dart';
import '../sources/sms_source.dart';
import '../system/system_settings.dart';
import 'activity_screen.dart';
import 'phase2_screen.dart';
import 'settings_screen.dart';
import 'widgets.dart';

/// The main screen: anything that needs your attention, tasks waiting for
/// your review, and TaskBot's tasks for the next 7 days.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  AppSettings _settings = const AppSettings();
  String? _email;
  bool _hasKey = true;
  bool _smsPermission = true;
  bool? _batteryOk;
  RunLogEntry? _lastRun;
  List<ReviewEntry> _reviews = [];

  List<Event>? _upcoming; // null = still loading
  String? _upcomingError;
  int _loadId = 0; // ignore answers from an older load

  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.init();
    _refresh();
    _listenForSms();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from another app (Settings, a notification): show fresh data.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  /// SMS that arrive while TaskBot is open are checked right away.
  /// (When it's closed, the background handler does this.)
  Future<void> _listenForSms() async {
    if (!await SmsSource.hasPermissions()) return;
    await SmsSource.startListening(
      onForegroundMessage: (msg) async {
        final report = await SyncPipeline.processIncomingSms(
          msg,
          allowUi: true,
        );
        if (!mounted) return;
        setState(
          () => _status = '📩 New SMS from ${msg.from}: ${report.summary}',
        );
        _refresh();
      },
    );
  }

  Future<void> _refresh() async {
    final settings = await AppSettings.load();
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    final smsPermission = await SmsSource.hasPermissions();
    bool? battery;
    try {
      battery = await SystemSettings.isIgnoringBatteryOptimizations();
    } catch (_) {}
    final runs = await RunLog.list();
    final reviews = await ReviewStore.list();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _email = email;
      _hasKey = key != null && key.isNotEmpty;
      _smsPermission = smsPermission;
      _batteryOk = battery;
      _lastRun = runs.firstOrNull;
      _reviews = reviews.reversed.toList(); // newest first
    });
    await _loadUpcoming();
  }

  Future<void> _loadUpcoming() async {
    final id = ++_loadId;
    void show(List<Event> events, String? error) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _upcoming = events;
        _upcomingError = error;
      });
    }

    if (_email == null) {
      return show([], 'Sign in to Google to see your tasks.');
    }
    try {
      final client = await GoogleAuth.authClient(allowUi: false);
      if (client == null) {
        return show([], 'Google sign-in expired. Sign in again in Settings.');
      }
      try {
        final now = DateTime.now();
        final events = await CalendarService(
          client,
        ).taskBotEvents(now, now.add(const Duration(days: 7)));
        show(events, null);
      } finally {
        client.close();
      }
    } catch (e) {
      show([], 'Could not load your Calendar (no internet?).');
    }
  }

  Future<void> _checkNow() async {
    setState(() {
      _busy = true;
      _status = 'Checking new SMS and emails…';
    });
    final sms = await SyncPipeline.syncSms(allowUi: true);
    final gmail = await SyncPipeline.runSync(allowUi: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status =
          'SMS: ${sms.summary}\nGmail: ${gmail.summary}'
          '${sms.moreWaiting ? '\nMore SMS are waiting: tap "Check now" again.' : ''}';
    });
    await _refresh();
  }

  Future<void> _resume() async {
    await saveSettings(_settings, _settings.copyWith(paused: false));
    if (!mounted) return;
    setState(() => _status = '▶️ Resumed. TaskBot is catching up now.');
    await _refresh();
  }

  Future<void> _review(ReviewEntry e, String action) async {
    setState(() {
      _busy = true;
      _status = action == kActionAdd
          ? 'Adding "${e.task.title}" to Calendar…'
          : 'Dismissing…';
    });
    final done = await ReviewActions.apply(e.id, action, allowUi: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = !done
          ? '⚠️ Could not add it right now (no internet?). Try again.'
          : action == kActionAdd
          ? '✅ Added "${e.task.title}" to Calendar.'
          : 'Dismissed "${e.task.title}".';
    });
    await _refresh();
  }

  Future<void> _signIn() async {
    try {
      await GoogleAuth.signIn();
    } catch (e) {
      if (mounted) setState(() => _status = '❌ Sign-in failed: $e');
    }
    await _refresh();
  }

  /// Opens a screen; when you come back, everything is reloaded.
  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    // A test screen may have taken over the live SMS listener.
    await _listenForSms();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('TaskBot'),
        actions: [
          IconButton(
            tooltip: 'Activity',
            icon: const Icon(Icons.history),
            onPressed: () => _open(const ActivityScreen()),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: () => _open(const SettingsScreen()),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_settings.paused) _pausedCard(),
            ..._problemCards(),
            _statusCard(),
            if (_reviews.isNotEmpty) _reviewCard(),
            _upcomingCard(),
          ],
        ),
      ),
    );
  }

  Widget _pausedCard() => Card(
    color: Colors.orange.shade100,
    child: ListTile(
      leading: const Icon(Icons.pause_circle, color: Colors.orange),
      title: const Text('TaskBot is paused'),
      subtitle: const Text("It isn't checking your SMS or emails."),
      trailing: FilledButton(onPressed: _resume, child: const Text('Resume')),
    ),
  );

  /// Things that stop TaskBot from working, each with a fix button.
  List<Widget> _problemCards() {
    Widget problem(String text, String button, VoidCallback onTap) => Card(
      color: Colors.red.shade50,
      child: ListTile(
        leading: const Icon(Icons.warning_amber, color: Colors.red),
        title: Text(text),
        trailing: TextButton(onPressed: onTap, child: Text(button)),
      ),
    );
    return [
      if (_email == null)
        problem('Not signed in to Google', 'Sign in', _signIn),
      if (!_hasKey)
        problem(
          'No Gemini API key',
          'Add key',
          () => _open(const Phase2Screen()),
        ),
      if (_settings.smsOn && !_smsPermission)
        problem('SMS permission not given', 'Allow', () async {
          await SmsSource.requestPermissions();
          await _listenForSms();
          await _refresh();
        }),
      if (_batteryOk == false)
        problem(
          'Battery saver may stop TaskBot',
          'Allow',
          SystemSettings.requestIgnoreBatteryOptimizations,
        ),
    ];
  }

  Widget _statusCard() {
    final last = _lastRun;
    final ok = last != null && last.ok;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  last == null
                      ? Icons.hourglass_empty
                      : ok
                      ? Icons.check_circle
                      : Icons.error_outline,
                  color: last == null
                      ? Colors.grey
                      : ok
                      ? Colors.green
                      : Colors.orange,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    last == null
                        ? 'No background check yet'
                        : 'Last background check: ${_ago(last.time)}',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy || _settings.paused ? null : _checkNow,
              icon: const Icon(Icons.refresh),
              label: const Text('Check now'),
            ),
            if (_status != null) ...[
              const SizedBox(height: 12),
              ResultBox(text: _status!, busy: _busy),
            ],
          ],
        ),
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
              '❓ Waiting for your review (${_reviews.length})',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text('TaskBot was not sure about these. Add or dismiss?'),
            const Divider(),
            for (final e in _reviews)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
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

  Widget _upcomingCard() {
    final events = _upcoming;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '📅 Coming up (next 7 days)',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text('Tasks TaskBot added to your Google Calendar.'),
            const Divider(),
            if (events == null)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_upcomingError != null)
              Text(_upcomingError!, style: const TextStyle(color: Colors.red))
            else if (events.isEmpty)
              const Text(
                'Nothing in the next 7 days.',
                style: TextStyle(fontStyle: FontStyle.italic),
              )
            else
              for (final e in events)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(e.summary ?? '(no title)'),
                  subtitle: Text(_eventWhen(e)),
                ),
          ],
        ),
      ),
    );
  }

  /// "Fri 28 Nov" (all day) or "Fri 28 Nov, 3:00 PM".
  static String _eventWhen(Event e) {
    final start = CalendarService.eventStart(e);
    return friendlyTime(
      CalendarService.isAllDay(e) ? dayKey(start) : isoWithOffset(start),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ${d.inMinutes % 60} min ago';
    return '${d.inDays} day(s) ago';
  }
}
