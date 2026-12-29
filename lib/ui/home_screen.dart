import 'package:flutter/material.dart';
import 'package:googleapis/calendar/v3.dart' show Event;
import 'package:taskbot_mms/taskbot_mms.dart';

import '../auth/google_auth.dart';
import '../background/run_log.dart';
import '../calendar/calendar_service.dart';
import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../data/settings_changes.dart';
import '../pipeline/activity_log.dart';
import '../pipeline/review_actions.dart';
import '../pipeline/review_store.dart';
import '../pipeline/sync_pipeline.dart';
import '../system/system_settings.dart';
import 'demo_data.dart';
import 'gemini_key_screen.dart';
import 'disclosures.dart';
import 'theme.dart';
import 'widgets.dart';

/// The main screen: today's date and numbers, tasks waiting for your
/// review, and TaskBot's tasks for the next 7 days.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onShowActivity});

  /// Switches to the Activity tab.
  final VoidCallback? onShowActivity;

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  AppSettings _settings = const AppSettings();
  String? _email;
  bool _hasKey = true;
  bool _chatAccess = true;
  bool? _batteryOk;
  RunLogEntry? _lastRun;
  List<ReviewEntry> _reviews = [];
  int _addedThisWeek = 0;
  int _checkedToday = 0;

  List<Event>? _upcoming; // null = still loading
  String? _upcomingError;
  int _loadId = 0; // ignore answers from an older load

  bool _busy = false;

  bool get _demo => UiPrefs.demo.value;

  /// Reloads everything (called when you come back to the Home tab).
  Future<void> refresh() => _refresh();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UiPrefs.demo.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UiPrefs.demo.removeListener(_refresh);
    super.dispose();
  }

  /// Back from another app (Settings, a notification): show fresh data.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final settings = await AppSettings.load();
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    bool chatAccess = true;
    bool? battery;
    try {
      chatAccess = await TaskbotMms.hasNotificationAccess();
      battery = await SystemSettings.isIgnoringBatteryOptimizations();
    } catch (_) {}
    final runs = await RunLog.list();
    final demo = _demo;
    final reviews = demo ? DemoData.reviews() : await ReviewStore.list();
    final activity = demo ? DemoData.activity() : await ActivityLog.list();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final weekAgo = now.subtract(const Duration(days: 7));
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _email = email;
      _hasKey = key != null && key.isNotEmpty;
      _chatAccess = chatAccess;
      _batteryOk = battery;
      _lastRun = runs.firstOrNull;
      _reviews = demo ? reviews : reviews.reversed.toList(); // newest first
      _addedThisWeek = activity
          .where((e) => e.kind == ActivityKind.added && e.time.isAfter(weekAgo))
          .length;
      _checkedToday = activity.where((e) => e.time.isAfter(today)).length;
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

    if (_demo) return show(DemoData.upcoming(), null);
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
      show([], 'Could not load your Calendar. Check the internet.');
    }
  }

  Future<void> _checkNow() async {
    setState(() => _busy = true);
    String message;
    if (_demo) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      message = 'Checked 3 new messages. 1 task added.';
    } else {
      final sms = await SyncPipeline.syncSms(allowUi: true);
      final gmail = await SyncPipeline.runSync(allowUi: true);
      message =
          'SMS: ${sms.summary}. Gmail: ${gmail.summary}.'
          '${sms.moreWaiting ? '\nMore messages are waiting: tap Check again.' : ''}';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showMessage(context, message);
    await _refresh();
  }

  Future<void> _resume() async {
    await saveSettings(_settings, _settings.copyWith(paused: false));
    if (mounted) showMessage(context, 'Resumed. TaskBot is catching up now.');
    await _refresh();
  }

  Future<void> _review(ReviewEntry e, String action) async {
    final add = action == kActionAdd;
    if (_demo) {
      setState(() => _reviews.remove(e));
      showMessage(
        context,
        add ? 'Added "${e.task.title}" to Calendar.' : 'Dismissed.',
      );
      return;
    }
    setState(() => _busy = true);
    final done = await ReviewActions.apply(e.id, action, allowUi: true);
    if (!mounted) return;
    setState(() => _busy = false);
    showMessage(
      context,
      !done
          ? 'Could not do that right now. Check the internet and try again.'
          : add
          ? 'Added "${e.task.title}" to Calendar.'
          : 'Dismissed "${e.task.title}".',
    );
    await _refresh();
  }

  Future<void> _signIn() async {
    if (!await explainGoogleAccess(context)) return;
    try {
      await SyncPipeline.signInAndStartGmail();
    } catch (e) {
      if (mounted) showMessage(context, 'Sign-in failed: $e');
    }
    await _refresh();
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    await _refresh();
  }

  /// Things that stop TaskBot from working, each with a fix.
  List<(String, VoidCallback)> get _problems => _demo
      ? []
      : [
          if (_email == null) ('Sign in to Google', _signIn),
          if (!_hasKey)
            ('Add your Gemini key', () => _open(const GeminiKeyScreen())),
          if (_settings.smsOn && !_chatAccess)
            (
              'Allow reading SMS and chat notifications',
              () => explainMessageAccess(context),
            ),
          if (_batteryOk == false)
            (
              'Let TaskBot run in the background',
              SystemSettings.requestIgnoreBatteryOptimizations,
            ),
        ];

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final problems = _problems;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: p.accent,
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 32),
            children: [
              _topBar(problems.isNotEmpty),
              const SizedBox(height: 34),
              _today(),
              const SizedBox(height: 28),
              _numbers(),
              const SizedBox(height: 24),
              _checkButton(),
              if (_settings.paused && !_demo) ...[
                const SizedBox(height: 16),
                NoticeCard(
                  color: p.warn,
                  title: 'TaskBot is paused',
                  text: "It isn't checking your messages.",
                  action: 'Resume',
                  onAction: _resume,
                ),
              ],
              if (problems.isNotEmpty) ...[
                SectionLabel(
                  'Finish setting up',
                  trailing: '${problems.length} left',
                ),
                for (final (i, (text, onTap)) in problems.indexed) ...[
                  if (i > 0) const Divider(),
                  Row(
                    children: [
                      Expanded(child: Text(text)),
                      ArrowButton('Fix', onPressed: onTap, color: p.accent),
                    ],
                  ),
                ],
              ],
              if (_reviews.isNotEmpty) ...[
                SectionLabel(
                  'Needs your review',
                  trailing: _reviews.length.toString().padLeft(2, '0'),
                ),
                for (final (i, e) in _reviews.indexed) ...[
                  if (i > 0) const Divider(height: 24),
                  _reviewRow(e),
                ],
              ],
              const SectionLabel('Coming up', trailing: 'Next 7 days'),
              ..._agenda(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(bool needsSetup) {
    final p = Palette.of(context);
    final last = _lastRun;
    final (Color dot, String status) = _demo
        ? (p.ok, 'Live · 2 min ago')
        : _settings.paused
        ? (p.warn, 'Paused')
        : needsSetup
        ? (p.bad, 'Setup needed')
        : last == null
        ? (p.soft, 'Waiting')
        : last.ok
        ? (p.ok, 'Live · ${_ago(last.time)}')
        : (p.warn, 'Problem · ${_ago(last.time)}');
    return Row(
      children: [
        const AppLogo(size: 28),
        const SizedBox(width: 10),
        const Text(
          'TaskBot',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        if (_demo) ...[
          const SizedBox(width: 8),
          MonoLabel('Demo', color: p.accent, size: 10),
        ],
        const Spacer(),
        if (!_demo &&
            !_settings.paused &&
            !needsSetup &&
            last != null &&
            !last.ok)
          InkWell(
            onTap: () => _explainProblem(last),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: StatusLine(status, dot),
            ),
          )
        else
          StatusLine(status, dot),
      ],
    );
  }

  /// "Problem" at the top: shows what went wrong in the last check.
  Future<void> _explainProblem(RunLogEntry run) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('The last check had a problem'),
      content: Text(
        '${run.kind} · ${_ago(run.time)}\n\n${run.summary}\n\n'
        'TaskBot tries again by itself at the next check. This goes away '
        'once a check works.',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('OK'),
        ),
      ],
    ),
  );

  Widget _today() {
    final p = Palette.of(context);
    final now = DateTime.now();
    final coming = _upcoming?.length ?? 0;
    final review = _reviews.length;
    final sentence = [
      coming == 0
          ? 'Nothing on your list for the next 7 days.'
          : '$coming ${coming == 1 ? 'task' : 'tasks'} coming up this week.',
      if (review > 0)
        '$review ${review == 1 ? 'needs' : 'need'} a quick look from you.',
    ].join(' ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MonoLabel(_weekdays[now.weekday - 1], color: p.accent),
        const SizedBox(height: 6),
        Text(
          '${now.day} ${_monthNames[now.month - 1]}',
          style: displayStyle(context, size: 54),
        ),
        const SizedBox(height: 12),
        Text(
          sentence,
          style: TextStyle(fontSize: 16, height: 1.45, color: p.soft),
        ),
      ],
    );
  }

  Widget _numbers() {
    final p = Palette.of(context);
    Widget number(String value, String label, VoidCallback? onTap) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: displayStyle(context, size: 42)),
                const SizedBox(height: 4),
                MonoLabel(label, size: 9.5),
              ],
            ),
          ),
        ),
      );
    }

    String two(int n) => n.toString().padLeft(2, '0');
    Widget rule() => Container(
      width: 1,
      height: 64,
      margin: const EdgeInsets.symmetric(horizontal: 14),
      color: p.line,
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border.symmetric(horizontal: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          number(
            two(_addedThisWeek),
            'Added\nthis week',
            widget.onShowActivity,
          ),
          rule(),
          number(two(_checkedToday), 'Checked\ntoday', widget.onShowActivity),
          rule(),
          number(two(_reviews.length), 'Waiting\nfor you', null),
        ],
      ),
    );
  }

  Widget _checkButton() {
    final p = Palette.of(context);
    return FilledButton(
      onPressed: _busy || (_settings.paused && !_demo) ? null : _checkNow,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (_busy)
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: p.soft),
            )
          else
            const Icon(Icons.sync, size: 19),
          const SizedBox(width: 10),
          Text(_busy ? 'Reading your messages' : 'Check messages now'),
        ],
      ),
    );
  }

  Widget _reviewRow(ReviewEntry e) {
    final p = Palette.of(context);
    final start = DateTime.tryParse(e.task.start)?.toLocal();
    final when = e.times == null || start == null
        ? 'Date unclear'
        : e.task.start.contains('T')
        ? _clock(start)
        : 'All day';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DateBlock(e.times == null ? null : start),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MonoLabel('$when · via ${e.source}', size: 10),
                  const SizedBox(height: 4),
                  Text(
                    e.task.title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TypeTag(e.task.type),
                ],
              ),
            ),
          ],
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: p.soft),
              onPressed: _busy ? null : () => _review(e, kActionDismiss),
              child: const Text('Dismiss'),
            ),
            ArrowButton(
              'Add to calendar',
              color: p.accent,
              onPressed: _busy || e.times == null
                  ? null
                  : () => _review(e, kActionAdd),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _agenda() {
    final p = Palette.of(context);
    final events = _upcoming;
    if (events == null) {
      return [
        Padding(
          padding: const EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator(color: p.accent)),
        ),
      ];
    }
    if (_upcomingError != null) {
      return [NoticeCard(color: p.bad, title: _upcomingError!)];
    }
    if (events.isEmpty) {
      return const [
        EmptyNote(
          title: 'A clear week.',
          text:
              'When TaskBot finds a bill, meeting or appointment in your '
              'messages, it shows up here and in your Google Calendar.',
        ),
      ];
    }
    final rows = <Widget>[];
    DateTime? lastDay;
    for (final e in events) {
      final start = CalendarService.eventStart(e);
      final day = DateTime(start.year, start.month, start.day);
      final newDay = day != lastDay;
      if (newDay && lastDay != null) rows.add(const Divider(height: 32));
      lastDay = day;
      final when = CalendarService.isAllDay(e) ? 'All day' : _clock(start);
      rows.add(
        Padding(
          padding: EdgeInsets.only(top: newDay ? 0 : 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (newDay) DateBlock(day) else const SizedBox(width: 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MonoLabel(
                      _isToday(day) ? '$when · today' : when,
                      color: _isToday(day) ? p.accent : null,
                      size: 10,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      CalendarService.withoutEmoji(e.summary ?? '(no title)'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TypeTag(CalendarService.taskType(e)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    return rows;
  }

  static const _weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', //
    'Friday', 'Saturday', 'Sunday',
  ];
  static const _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June', //
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  static bool _isToday(DateTime day) {
    final now = DateTime.now();
    return day.year == now.year && day.month == now.month && day.day == now.day;
  }

  static String _clock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }
}
