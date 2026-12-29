import 'package:flutter/material.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../auth/google_auth.dart';
import '../background/digest.dart';
import '../config.dart';
import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../data/local_data.dart';
import '../data/settings_changes.dart';
import '../pipeline/extractor.dart';
import '../pipeline/sync_pipeline.dart';
import '../sources/sms_source.dart';
import '../system/system_settings.dart';
import 'background_log_screen.dart';
import 'demo_data.dart';
import 'gemini_key_screen.dart';
import 'disclosures.dart';
import 'onboarding_screen.dart';
import 'phase1_screen.dart';
import 'phase2_screen.dart';
import 'phase3_screen.dart';
import 'phase4_screen.dart';
import 'phase5_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// Everything you can change. Each change is saved right away.
/// Technical options are under "Developer options" (tap the version 7 times).
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  AppSettings? _s;
  String? _email;
  bool _hasKey = false;
  bool? _batteryOk;
  bool? _chatAccess;
  bool _devOptions = false;
  int _versionTaps = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Android settings (battery, notification access): refresh.
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = await AppSettings.load();
    final email = await GoogleAuth.savedEmail();
    final key = await ApiKeyStore.read();
    final dev = await UiPrefs.devOptions();
    bool? battery;
    bool? chatAccess;
    try {
      battery = await SystemSettings.isIgnoringBatteryOptimizations();
      chatAccess = await TaskbotMms.hasNotificationAccess();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _s = s;
      _email = email;
      _hasKey = key != null && key.isNotEmpty;
      _batteryOk = battery;
      _chatAccess = chatAccess;
      _devOptions = dev;
    });
  }

  Future<void> _update(AppSettings next) async {
    final old = _s!;
    setState(() => _s = next);
    await saveSettings(old, next);
  }

  void _say(String text) {
    if (mounted) showMessage(context, text);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    await _load();
  }

  Future<void> _editSenders({required bool blocked}) async {
    final s = _s!;
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _SenderListDialog(
        title: blocked ? 'Ignore these senders' : 'Always check these senders',
        help: blocked
            ? 'Messages from these senders are never sent to the AI. '
                  'Write part of the name, number or email, separated by '
                  'commas. Example: AMAZON, swiggy, 9876543210'
            : 'SMS from these senders are checked even if they look like '
                  'ads (sender ending in -P). OTP messages are still never '
                  'sent. Example: HDFC, ICICI',
        initial: (blocked ? s.blockedSenders : s.allowedSenders).join(', '),
      ),
    );
    if (text == null) return;
    final list = parseSenderList(text);
    await _update(
      blocked
          ? s.copyWith(blockedSenders: list)
          : s.copyWith(allowedSenders: list),
    );
  }

  Future<void> _pickModel() async {
    final current = _s!.model;
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('AI model'),
        children: [
          for (final m in kGeminiModels.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, m.key),
              child: Row(
                children: [
                  Icon(
                    m.key == current
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(m.value)),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked == null || picked == current) return;

    // Try the model on a made-up message first, so a model that doesn't
    // work never gets saved (your real messages would wait otherwise).
    setState(() => _busy = true);
    _say('Testing "$picked" with a sample message…');
    final key = await ApiKeyStore.read();
    try {
      if (key == null || key.isEmpty) throw 'Save your Gemini API key first.';
      await extractTasks(key, [
        InputMessage(
          id: 'settings_test',
          source: 'sms',
          from: 'Test',
          receivedAt: DateTime.now(),
          body: 'Meeting with Ravi tomorrow at 4 pm',
        ),
      ], model: picked);
      await _update(_s!.copyWith(model: picked));
      _say('Now using ${kGeminiModels[picked]}.');
    } catch (e) {
      _say('That model did not work, so TaskBot keeps the old one. $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _pickTime() async {
    final s = _s!;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: s.digestHour, minute: s.digestMinute),
    );
    if (t == null) return;
    await _update(s.copyWith(digestHour: t.hour, digestMinute: t.minute));
  }

  Future<void> _testDigest() async {
    setState(() => _busy = true);
    _say('Making your summary…');
    final ok = await runDigest(test: true);
    _say(
      ok
          ? 'Summary sent. Look in your notifications.'
          : 'Could not make the summary (no internet?). Try again.',
    );
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _signIn() async {
    if (!await explainGoogleAccess(context)) return;
    try {
      final email = await SyncPipeline.signInAndStartGmail();
      _say('Signed in as $email');
    } catch (e) {
      _say('Sign-in failed: $e');
    }
    await _load();
  }

  Future<void> _signOut() async {
    final ok = await _confirm(
      'Sign out?',
      'TaskBot\'s access to your Gmail and Calendar is removed at Google, '
          'and everything TaskBot saved on this phone is deleted: the '
          'Activity list, tasks waiting for you, and saved chat messages.\n\n'
          'Events already in your Calendar stay there.',
      'Sign out and delete',
    );
    if (!ok) return;
    setState(() => _busy = true);
    final revoked = await LocalData.signOutAndDelete();
    _say(
      revoked
          ? 'Signed out. Access removed and data deleted.'
          : 'Signed out and data deleted. Google could not be reached: '
                'remove TaskBot at myaccount.google.com/permissions.',
    );
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  Future<void> _deleteData() async {
    final ok = await _confirm(
      'Delete saved data?',
      'Deletes the Activity list, tasks waiting for you, the background '
          'log and saved chat messages from this phone. Your settings, your '
          'sign-in and your Calendar events stay.',
      'Delete',
    );
    if (!ok) return;
    await LocalData.deleteAll();
    _say('Saved data deleted.');
  }

  Future<bool> _confirm(String title, String text, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok == true;
  }

  /// Tapping the version 7 times shows the developer options.
  Future<void> _tapVersion() async {
    if (_devOptions) return;
    _versionTaps++;
    if (_versionTaps >= 7) {
      await UiPrefs.setDevOptions(true);
      setState(() => _devOptions = true);
      _say('Developer options are now shown at the bottom.');
    } else if (_versionTaps >= 4) {
      _say('${7 - _versionTaps} more taps to show developer options.');
    }
  }

  Future<void> _hideDevOptions() async {
    await UiPrefs.setDevOptions(false);
    setState(() {
      _devOptions = false;
      _versionTaps = 0;
    });
  }

  void _showPrivacy() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('How TaskBot uses your data'),
        content: const SingleChildScrollView(
          child: Text(
            '• TaskBot reads new emails in Gmail, and new SMS and chats from '
            'your messaging app\'s notifications, only to find tasks.\n\n'
            '• Each message is sent to Google Gemini with your own API key. '
            'OTPs and ads are never sent.\n\n'
            '• Tasks go to a "TaskBot" calendar in your own Google Calendar.\n\n'
            '• There is no TaskBot server: your messages are not stored '
            'anywhere else. The Activity list stays on this phone, '
            'encrypted.\n\n'
            '• Your data is not sold, not used for ads, and not used to '
            'train AI models.\n\n'
            '• Sign out to remove TaskBot\'s Google access and delete its '
            'saved data.',
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final p = Palette.of(context);
    if (s == null) {
      return Scaffold(
        body: Center(child: CircularProgressIndicator(color: p.accent)),
      );
    }
    final chatOn = _chatAccess == true;
    final batteryOk = _batteryOk == true;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
          children: [
            Text('Settings', style: displayStyle(context)),
            const SizedBox(height: 8),
            Text(
              'Every change is saved right away.',
              style: TextStyle(color: p.soft),
            ),
            const SizedBox(height: 22),
            _pauseBlock(s),
            _section('What TaskBot reads', [
              _toggle(
                'SMS and chat messages',
                'New texts and RCS chats, from Google Messages or Samsung '
                    'Messages notifications.',
                s.smsOn,
                (v) => _update(s.copyWith(smsOn: v)),
              ),
              _row(
                'Notification access',
                subtitle: 'Needed to see new SMS and chats.',
                value: chatOn ? 'On' : 'Off',
                valueColor: chatOn ? p.ok : p.warn,
                onTap: chatOn
                    ? SmsSource.openAccess
                    : () => explainMessageAccess(context),
              ),
              _toggle(
                'Gmail',
                'New emails in your inbox.',
                s.gmailOn,
                (v) => _update(s.copyWith(gmailOn: v)),
              ),
              _row(
                'Ignore these senders',
                subtitle: s.blockedSenders.isEmpty
                    ? 'None yet'
                    : s.blockedSenders.join(', '),
                onTap: () => _editSenders(blocked: true),
              ),
            ]),
            _section('Adding tasks', [
              _toggle(
                'Add sure tasks automatically',
                s.autoAdd
                    ? 'Sure tasks go straight to Calendar. Unsure ones ask '
                          'you first.'
                    : 'TaskBot asks you before adding anything.',
                s.autoAdd,
                (v) => _update(s.copyWith(autoAdd: v)),
              ),
            ]),
            _section('Morning summary', [
              _toggle(
                'Daily summary',
                "One notification each morning with today's tasks.",
                s.digestOn,
                (v) => _update(s.copyWith(digestOn: v)),
              ),
              _row(
                'Time',
                value: MaterialLocalizations.of(context).formatTimeOfDay(
                  TimeOfDay(hour: s.digestHour, minute: s.digestMinute),
                ),
                onTap: s.digestOn ? _pickTime : null,
              ),
            ]),
            _section('Keep TaskBot running', [
              _row(
                'Battery',
                subtitle: batteryOk
                    ? 'TaskBot can run in the background.'
                    : 'Tap to let TaskBot run in the background.',
                value: batteryOk ? 'Not restricted' : 'Restricted',
                valueColor: batteryOk ? p.ok : p.warn,
                onTap: batteryOk
                    ? null
                    : SystemSettings.requestIgnoreBatteryOptimizations,
              ),
              _row(
                'Phone power settings',
                subtitle:
                    'If TaskBot still stops: App info → Battery → '
                    'Unrestricted. On Samsung, also add it to Never '
                    'sleeping apps.',
                onTap: SystemSettings.openVivoBackgroundSettings,
              ),
            ]),
            _section('Account', [
              _row(
                _email ?? 'Not signed in',
                subtitle: 'Google account for Gmail and Calendar.',
                trailing: _email == null
                    ? FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 40),
                        ),
                        onPressed: _signIn,
                        child: const Text('Sign in'),
                      )
                    : TextButton(
                        style: TextButton.styleFrom(foregroundColor: p.soft),
                        onPressed: _signOut,
                        child: const Text('Sign out'),
                      ),
              ),
              if (!ApiKeyStore.builtIn || _devOptions)
                _row(
                  'Gemini API key',
                  subtitle: _hasKey ? 'Saved on this phone.' : 'Not added yet.',
                  value: _hasKey ? 'Saved' : 'Missing',
                  valueColor: _hasKey ? p.ok : p.bad,
                  onTap: () => _open(const GeminiKeyScreen()),
                ),
            ]),
            _section('Showing TaskBot to others', [
              ValueListenableBuilder<bool>(
                valueListenable: UiPrefs.demo,
                builder: (context, demo, _) => _toggle(
                  'Demo mode',
                  'Home and Activity show sample tasks, so your real '
                      'messages stay private. TaskBot keeps working.',
                  demo,
                  UiPrefs.setDemo,
                ),
              ),
            ]),
            _section('About', [
              _row('How TaskBot uses your data', onTap: _showPrivacy),
              if (kPrivacyPolicyUrl.isNotEmpty)
                _row(
                  'Privacy policy',
                  onTap: () => SystemSettings.openUrl(kPrivacyPolicyUrl),
                ),
              _row(
                'Delete saved data',
                subtitle: 'Activity, waiting tasks and logs on this phone.',
                onTap: _deleteData,
              ),
              _row(
                'Run setup again',
                subtitle: 'The welcome pages and setup steps.',
                onTap: () =>
                    _open(OnboardingScreen(onDone: Navigator.of(context).pop)),
              ),
              _row(
                'Version',
                value: kAppVersion,
                onTap: _tapVersion,
                arrow: false,
              ),
            ]),
            if (_devOptions)
              _section('Developer options', [
                _row(
                  'AI model',
                  subtitle: kGeminiModels[s.model] ?? s.model,
                  onTap: _busy ? null : _pickModel,
                ),
                _row(
                  'Always check these senders',
                  subtitle: s.allowedSenders.isEmpty
                      ? 'None (for SMS senders that end in -P)'
                      : s.allowedSenders.join(', '),
                  onTap: () => _editSenders(blocked: false),
                ),
                _row(
                  'Send the morning summary now',
                  onTap: _busy ? null : _testDigest,
                ),
                _row(
                  'Background log',
                  subtitle: 'Every background run.',
                  onTap: () => _open(const BackgroundLogScreen()),
                ),
                _row('Open App info', onTap: SystemSettings.openAppInfo),
                Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(left: 16),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    iconColor: p.ink,
                    collapsedIconColor: p.soft,
                    title: const Text(
                      'Test screens',
                      style: TextStyle(fontWeight: FontWeight.w500),
                    ),
                    children: [
                      for (final (name, screen) in [
                        ('Google sign-in test', const Phase1Screen()),
                        ('Gemini test messages', const Phase2Screen()),
                        ('Gmail sync', const Phase3Screen()),
                        ('Messages (test)', const Phase4Screen()),
                        ('Background sync', const Phase5Screen()),
                      ])
                        _row(name, onTap: () => _open(screen)),
                    ],
                  ),
                ),
                _row('Hide developer options', onTap: _hideDevOptions),
              ]),
            const SizedBox(height: 40),
            Center(
              child: Column(
                children: [
                  const AppLogo(size: 26),
                  const SizedBox(height: 10),
                  MonoLabel('TaskBot · $kAppVersion', size: 10),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The big on/off block at the top.
  Widget _pauseBlock(AppSettings s) {
    final p = Palette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusLine(
                  s.paused ? 'Paused' : 'Running',
                  s.paused ? p.warn : p.ok,
                ),
                const SizedBox(height: 8),
                Text(
                  s.paused ? 'TaskBot is paused.' : 'TaskBot is on.',
                  style: displayStyle(context, size: 28),
                ),
                const SizedBox(height: 6),
                Text(
                  'Pause to stop checking for now. When you turn it back on, '
                  'TaskBot catches up on the last 2 days.',
                  style: TextStyle(fontSize: 13.5, height: 1.4, color: p.soft),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch(
            value: !s.paused,
            onChanged: (on) => _update(s.copyWith(paused: !on)),
          ),
        ],
      ),
    );
  }

  /// A labelled group of rows with hairlines between them.
  Widget _section(String title, List<Widget> rows) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(title, top: 34),
        for (final (i, r) in rows.indexed) ...[if (i > 0) const Divider(), r],
      ],
    );
  }

  /// One setting: a title, an optional note, and a value, button or arrow.
  Widget _row(
    String title, {
    String? subtitle,
    String? value,
    Color? valueColor,
    Widget? trailing,
    VoidCallback? onTap,
    bool arrow = true,
  }) {
    final p = Palette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.4,
                          color: p.soft,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 12),
              MonoLabel(value, color: valueColor ?? p.ink, size: 10.5),
            ],
            if (trailing != null) ...[const SizedBox(width: 8), trailing],
            if (trailing == null && onTap != null && arrow) ...[
              const SizedBox(width: 10),
              Icon(Icons.arrow_forward, size: 17, color: p.soft),
            ],
          ],
        ),
      ),
    );
  }

  /// A setting with an on/off switch. Tapping the row flips it too.
  Widget _toggle(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return _row(
      title,
      subtitle: subtitle,
      onTap: () => onChanged(!value),
      trailing: Switch(value: value, onChanged: onChanged),
    );
  }
}

/// A box to type a list of senders. Owns its text field, so it's cleaned
/// up properly when the dialog closes.
class _SenderListDialog extends StatefulWidget {
  const _SenderListDialog({
    required this.title,
    required this.help,
    required this.initial,
  });

  final String title;
  final String help;
  final String initial;

  @override
  State<_SenderListDialog> createState() => _SenderListDialogState();
}

class _SenderListDialogState extends State<_SenderListDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.help),
          const SizedBox(height: 12),
          TextField(controller: _controller, maxLines: 3),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
