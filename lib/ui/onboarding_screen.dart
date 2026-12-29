import 'package:flutter/material.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../auth/google_auth.dart';
import '../data/api_key_store.dart';
import '../notify/notification_service.dart';
import '../pipeline/sync_pipeline.dart';
import '../system/system_settings.dart';
import 'demo_data.dart';
import 'gemini_key_screen.dart';
import 'disclosures.dart';
import 'theme.dart';
import 'widgets.dart';

/// Three welcome pages, then the setup steps. Shown on the first start,
/// and from Settings → "Run setup again".
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onDone});

  final VoidCallback onDone;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

const _slideCount = 3;

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  int _page = 0;

  bool get _onSetup => _page == _slideCount;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    _pages.nextPage(
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _finish() async {
    await UiPrefs.setOnboarded();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
              child: Row(
                children: [
                  const AppLogo(size: 26),
                  const SizedBox(width: 10),
                  const Text(
                    'TaskBot',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  MonoLabel(
                    _onSetup ? 'Setup' : '0${_page + 1} / 0$_slideCount',
                    color: p.ink,
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  _slide(
                    const _Slips(),
                    'Tasks hide in your ',
                    'messages.',
                    'Bills, meetings, appointments and deliveries arrive by '
                        'SMS, chat and email. TaskBot reads them in English, '
                        'Hindi, Gujarati or Hinglish.',
                  ),
                  _slide(
                    const _MessageToAgenda(),
                    'TaskBot puts them in your ',
                    'calendar.',
                    'With the right reminders. When it is not sure, it asks '
                        'you first. Every morning you get a short summary.',
                  ),
                  _slide(
                    const _PrivacyReceipt(),
                    'Private by ',
                    'design.',
                    ApiKeyStore.builtIn
                        ? 'There is no TaskBot server. Messages are checked '
                              'by Google Gemini, then tasks go to your '
                              'TaskBot calendar.'
                        : 'There is no TaskBot server. Messages are checked '
                              'by Google Gemini with your own key.',
                  ),
                  _SetupChecklist(onFinish: _finish),
                ],
              ),
            ),
            if (!_onSetup) _bottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _slide(Widget visual, String title, String italic, String text) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Center(child: visual)),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: title),
                TextSpan(
                  text: italic,
                  style: TextStyle(
                    fontStyle: FontStyle.italic,
                    color: p.accent,
                  ),
                ),
              ],
            ),
            style: displayStyle(context, size: 42),
          ),
          const SizedBox(height: 14),
          Text(
            text,
            style: TextStyle(fontSize: 16, height: 1.5, color: p.soft),
          ),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  Widget _bottomBar() {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      child: Row(
        children: [
          for (var i = 0; i <= _slideCount; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              margin: const EdgeInsets.only(right: 6),
              width: i == _page ? 28 : 12,
              height: 3,
              color: i == _page ? p.ink : p.line,
            ),
          const Spacer(),
          FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 26),
            ),
            onPressed: _next,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_page == _slideCount - 1 ? 'Set up' : 'Next'),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward, size: 18),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A message as it arrives, with the part TaskBot cares about marked.
class _Slip extends StatelessWidget {
  const _Slip({
    required this.from,
    required this.before,
    required this.mark,
    this.after = '',
    this.angle = 0,
  });

  final String from;
  final String before;
  final String mark;
  final String after;
  final double angle;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Transform.rotate(
      angle: angle,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 290),
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 13),
        decoration: BoxDecoration(
          color: p.surface,
          border: Border.all(color: p.line),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(4),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MonoLabel(from, size: 9.5),
            const SizedBox(height: 5),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: before),
                  TextSpan(
                    text: mark,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      backgroundColor: p.accent.withValues(alpha: 0.2),
                    ),
                  ),
                  TextSpan(text: after),
                ],
              ),
              style: TextStyle(fontSize: 15, height: 1.45, color: p.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// Page 1: three messages with tasks hidden in them.
class _Slips extends StatelessWidget {
  const _Slips();

  @override
  Widget build(BuildContext context) {
    return const Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: _Slip(
            from: 'HDFC Bank · SMS',
            before: 'Your card bill of Rs 4,250 is ',
            mark: 'due on 18 Dec',
            after: '. Pay on time to avoid charges.',
            angle: -0.025,
          ),
        ),
        SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: _Slip(
            from: 'Riya · Chat',
            before: 'Can we meet ',
            mark: 'tomorrow at 4 pm',
            after: ' to go over the plan?',
            angle: 0.02,
          ),
        ),
        SizedBox(height: 14),
        Align(
          alignment: Alignment(-0.4, 0),
          child: _Slip(
            from: 'Bluedart · Gmail',
            before: 'Your parcel will be ',
            mark: 'delivered Saturday',
            after: ' between 10 and 2.',
            angle: -0.01,
          ),
        ),
      ],
    );
  }
}

/// Page 2: a message turns into a calendar entry.
class _MessageToAgenda extends StatelessWidget {
  const _MessageToAgenda();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final now = DateTime.now();
    final toMonday = (8 - now.weekday) % 7;
    final monday = now.add(Duration(days: toMonday == 0 ? 7 : toMonday));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Slip(
          from: 'Dr. Mehta Clinic · SMS',
          before: 'Your appointment is confirmed for ',
          mark: 'Monday, 11 AM',
          after: '. Please come 10 min early.',
          angle: -0.02,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 16, 0, 16),
          child: Row(
            children: [
              Icon(Icons.south, size: 18, color: p.accent),
              const SizedBox(width: 10),
              MonoLabel('TaskBot adds it', color: p.accent, size: 10),
            ],
          ),
        ),
        Container(
          width: 300,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surface,
            border: Border.all(color: p.ink, width: 1.2),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DateBlock(monday),
              const SizedBox(width: 14),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MonoLabel('11:00 AM · Google Calendar', size: 9.5),
                    SizedBox(height: 4),
                    Text(
                      'Appointment with Dr. Mehta',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    SizedBox(height: 6),
                    TypeTag('appointment'),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Page 3: what leaves the phone, and where it goes.
class _PrivacyReceipt extends StatelessWidget {
  const _PrivacyReceipt();

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final rows = [
      (
        'Message text',
        ApiKeyStore.builtIn ? 'Google Gemini' : 'Gemini, your key',
        p.ink,
      ),
      ('Tasks', 'TaskBot calendar', p.ink),
      ('OTPs and ads', 'Never sent', p.accent),
      ('Activity list', 'Stays on phone', p.ok),
    ];
    return Container(
      width: 310,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MonoLabel('Where your data goes', color: p.ink),
          const SizedBox(height: 10),
          for (final (what, where, color) in rows) ...[
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      what,
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  MonoLabel(where, color: color, size: 10),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The setup steps, each with its status and a button.
class _SetupChecklist extends StatefulWidget {
  const _SetupChecklist({required this.onFinish});

  final VoidCallback onFinish;

  @override
  State<_SetupChecklist> createState() => _SetupChecklistState();
}

class _SetupChecklistState extends State<_SetupChecklist>
    with WidgetsBindingObserver {
  bool _google = false;
  bool _key = false;
  bool _notifications = false;
  bool _chats = false;
  bool _battery = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from an Android settings page: show the new status.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    final notifications = await NotificationService.enabled();
    bool chats = false;
    bool battery = false;
    try {
      chats = await TaskbotMms.hasNotificationAccess();
      battery = await SystemSettings.isIgnoringBatteryOptimizations();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _google = email != null;
      _key = key != null && key.isNotEmpty;
      _notifications = notifications;
      _chats = chats;
      _battery = battery;
    });
  }

  static String _countWord(int n) =>
      const {3: 'three', 4: 'four', 5: 'five', 6: 'six'}[n] ?? '$n';

  Future<void> _do(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) showMessage(context, 'That did not work: $e');
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final steps = [
      (
        'Sign in with Google',
        'To read Gmail and put tasks in a TaskBot calendar.',
        _google,
        () async {
          if (await explainGoogleAccess(context)) {
            await _do(() async => SyncPipeline.signInAndStartGmail());
          }
        },
      ),
      if (!ApiKeyStore.builtIn)
        (
          'Add your Gemini key',
          'Free from Google. The AI that reads your messages.',
          _key,
          () => _do(
            () => Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const GeminiKeyScreen())),
          ),
        ),
      (
        'Allow notifications',
        'To tell you about new tasks and the morning summary.',
        _notifications,
        () => _do(NotificationService.requestPermission),
      ),
      (
        'Read SMS and chats',
        'From your messaging app\'s notifications. In the list, turn '
            'TaskBot on.',
        _chats,
        () => _do(() async {
          await explainMessageAccess(context);
        }),
      ),
      (
        'Run in the background',
        'So TaskBot keeps working when the app is closed.',
        _battery,
        () => _do(SystemSettings.requestIgnoreBatteryOptimizations),
      ),
    ];
    final done = steps.where((s) => s.$3).length;
    final all = done == steps.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 26, 24, 24),
      children: [
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'Set up in '),
              TextSpan(
                text: _countWord(steps.length),
                style: TextStyle(fontStyle: FontStyle.italic, color: p.accent),
              ),
              const TextSpan(text: ' steps.'),
            ],
          ),
          style: displayStyle(context, size: 42),
        ),
        const SizedBox(height: 10),
        Text(
          'Each one takes a few seconds. You can skip any of them and '
          'finish later.',
          style: TextStyle(fontSize: 15, height: 1.5, color: p.soft),
        ),
        const SizedBox(height: 26),
        Row(
          children: [
            MonoLabel('$done of ${steps.length} done', color: p.ink),
            const Spacer(),
            MonoLabel('${(done * 100 / steps.length).round()}%'),
          ],
        ),
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: done / steps.length,
          minHeight: 2,
          color: p.accent,
          backgroundColor: p.line,
        ),
        const SizedBox(height: 6),
        for (final (i, (title, text, isDone, onTap)) in steps.indexed) ...[
          if (i > 0) const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 34,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: MonoLabel(
                      (i + 1).toString().padLeft(2, '0'),
                      color: isDone ? p.soft : p.accent,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: isDone ? p.soft : p.ink,
                          decoration: isDone
                              ? TextDecoration.lineThrough
                              : null,
                          decorationColor: p.soft,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        text,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.4,
                          color: p.soft,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (isDone)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, size: 15, color: p.ok),
                        const SizedBox(width: 4),
                        MonoLabel('Done', color: p.ok),
                      ],
                    ),
                  )
                else
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 38),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: onTap,
                    child: const Text('Set up'),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: widget.onFinish,
          child: Text(all ? 'Start using TaskBot' : 'Finish later'),
        ),
        if (!all)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Missing steps are shown on the Home screen.',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.soft, fontSize: 13),
            ),
          ),
      ],
    );
  }
}
