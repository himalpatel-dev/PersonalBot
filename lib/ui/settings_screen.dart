import 'package:flutter/material.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../auth/google_auth.dart';
import '../background/digest.dart';
import '../config.dart';
import '../data/api_key_store.dart';
import '../data/app_settings.dart';
import '../data/settings_changes.dart';
import '../pipeline/extractor.dart';
import '../system/system_settings.dart';
import 'phase1_screen.dart';
import 'phase2_screen.dart';
import 'phase3_screen.dart';
import 'phase4_screen.dart';
import 'phase5_screen.dart';
import 'widgets.dart';

/// Everything you can change. Each change is saved right away.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  AppSettings? _s;
  String? _email;
  bool? _batteryOk;
  bool? _chatAccess;
  bool _busy = false;
  String? _status;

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
    // Back from Android settings (battery, App info): show fresh status.
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = await AppSettings.load();
    final email = await GoogleAuth.savedEmail();
    bool? battery;
    try {
      battery = await SystemSettings.isIgnoringBatteryOptimizations();
    } catch (_) {}
    bool? chatAccess;
    try {
      chatAccess = await TaskbotMms.hasNotificationAccess();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _s = s;
      _email = email;
      _batteryOk = battery;
      _chatAccess = chatAccess;
    });
  }

  Future<void> _update(AppSettings next) async {
    final old = _s!;
    setState(() => _s = next);
    await saveSettings(old, next);
  }

  void _say(String text, {bool busy = false}) {
    if (mounted) {
      setState(() {
        _status = text;
        _busy = busy;
      });
    }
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
    _say('Testing "$picked" with a sample message…', busy: true);
    final key = await ApiKeyStore.read();
    if (key == null || key.isEmpty) {
      return _say('❌ Save your Gemini API key first.');
    }
    try {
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
      _say('✅ Now using ${kGeminiModels[picked]}.');
    } catch (e) {
      _say('❌ That model did not work, so TaskBot keeps the old one.\n$e');
    }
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
    _say('Making your summary…', busy: true);
    final ok = await runDigest(test: true);
    _say(
      ok
          ? '✅ Summary sent. Look in your notifications.'
          : '❌ Could not make the summary (no internet?). Try again.',
    );
  }

  Future<void> _signIn() async {
    try {
      final email = await GoogleAuth.signIn();
      _say('✅ Signed in as $email');
    } catch (e) {
      _say('❌ Sign-in failed: $e');
    }
    await _load();
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text(
          'TaskBot will stop reading Gmail and adding to Calendar until you '
          'sign in again. Nothing is deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await GoogleAuth.signOut();
    _say('Signed out.');
    await _load();
  }

  void _open(Widget screen) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: ResultBox(text: _status!, busy: _busy),
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.pause_circle_outline),
                  title: const Text('Pause TaskBot'),
                  subtitle: const Text(
                    'Stop checking SMS and emails for now. When you turn this '
                    'off again, TaskBot catches up on the last 2 days.',
                  ),
                  value: s.paused,
                  onChanged: (v) => _update(s.copyWith(paused: v)),
                ),
                _header('What TaskBot reads'),
                SwitchListTile(
                  secondary: const Icon(Icons.sms_outlined),
                  title: const Text('Read SMS & chat messages'),
                  subtitle: const Text(
                    'SMS, plus RCS chats and MMS from Google Messages. When off, '
                    'messages that arrive are never read, even later.',
                  ),
                  value: s.smsOn,
                  onChanged: (v) => _update(s.copyWith(smsOn: v)),
                ),
                ListTile(
                  leading: Icon(
                    _chatAccess == true
                        ? Icons.mark_chat_read_outlined
                        : Icons.chat_bubble_outline,
                  ),
                  title: Text(
                    _chatAccess == true
                        ? 'Chat notifications: on'
                        : 'Chat notifications: off',
                  ),
                  subtitle: const Text(
                    'Google Messages does not always share RCS chats with '
                    'other apps. With this on, TaskBot reads new chats from '
                    'their notification. Tap to change (Notification access).',
                  ),
                  onTap: TaskbotMms.openNotificationAccess,
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.mail_outline),
                  title: const Text('Read Gmail'),
                  subtitle: const Text(
                    'When off, emails that arrive are never read, even later.',
                  ),
                  value: s.gmailOn,
                  onChanged: (v) => _update(s.copyWith(gmailOn: v)),
                ),
                ListTile(
                  leading: const Icon(Icons.block),
                  title: const Text('Ignore these senders'),
                  subtitle: Text(
                    s.blockedSenders.isEmpty
                        ? 'None'
                        : s.blockedSenders.join(', '),
                  ),
                  trailing: const Icon(Icons.edit),
                  onTap: () => _editSenders(blocked: true),
                ),
                ListTile(
                  leading: const Icon(Icons.verified_outlined),
                  title: const Text('Always check these senders'),
                  subtitle: Text(
                    s.allowedSenders.isEmpty
                        ? 'None (for SMS senders that end in -P)'
                        : s.allowedSenders.join(', '),
                  ),
                  trailing: const Icon(Icons.edit),
                  onTap: () => _editSenders(blocked: false),
                ),
                _header('Adding tasks'),
                SwitchListTile(
                  secondary: const Icon(Icons.auto_awesome),
                  title: const Text('Add sure tasks automatically'),
                  subtitle: Text(
                    s.autoAdd
                        ? 'Tasks TaskBot is sure about go straight to '
                              'Calendar. Unsure ones ask you first.'
                        : 'TaskBot asks you (Add / Dismiss) before adding '
                              'anything.',
                  ),
                  value: s.autoAdd,
                  onChanged: (v) => _update(s.copyWith(autoAdd: v)),
                ),
                ListTile(
                  leading: const Icon(Icons.psychology_outlined),
                  title: const Text('AI model'),
                  subtitle: Text(kGeminiModels[s.model] ?? s.model),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy ? null : _pickModel,
                ),
                _header('Morning summary'),
                SwitchListTile(
                  secondary: const Icon(Icons.wb_sunny_outlined),
                  title: const Text('Daily summary'),
                  subtitle: const Text(
                    "One notification each morning with today's tasks.",
                  ),
                  value: s.digestOn,
                  onChanged: (v) => _update(s.copyWith(digestOn: v)),
                ),
                ListTile(
                  enabled: s.digestOn,
                  leading: const Icon(Icons.schedule),
                  title: const Text('Time'),
                  subtitle: Text(
                    MaterialLocalizations.of(context).formatTimeOfDay(
                      TimeOfDay(hour: s.digestHour, minute: s.digestMinute),
                    ),
                  ),
                  trailing: const Icon(Icons.edit),
                  onTap: _pickTime,
                ),
                ListTile(
                  leading: const Icon(Icons.notifications_active_outlined),
                  title: const Text('Send the summary now (test)'),
                  onTap: _busy ? null : _testDigest,
                ),
                _header('Keep TaskBot running'),
                ListTile(
                  leading: Icon(
                    _batteryOk == true
                        ? Icons.check_circle
                        : Icons.battery_alert,
                    color: _batteryOk == true ? Colors.green : Colors.orange,
                  ),
                  title: Text(
                    _batteryOk == true
                        ? 'Battery: not restricted'
                        : 'Battery: restricted (TaskBot may be stopped)',
                  ),
                  trailing: _batteryOk == true
                      ? null
                      : TextButton(
                          onPressed:
                              SystemSettings.requestIgnoreBatteryOptimizations,
                          child: const Text('Allow'),
                        ),
                ),
                ListTile(
                  leading: const Icon(Icons.power_settings_new),
                  title: const Text('Open power settings'),
                  subtitle: const Text(
                    'vivo: turn TaskBot on. Samsung: opens App info; also '
                    'add TaskBot to Battery → Background usage limits → '
                    'Never sleeping apps.',
                  ),
                  onTap: SystemSettings.openVivoBackgroundSettings,
                ),
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Open App info'),
                  onTap: SystemSettings.openAppInfo,
                ),
                _header('Account'),
                ListTile(
                  leading: const Icon(Icons.account_circle_outlined),
                  title: Text(_email ?? 'Not signed in'),
                  subtitle: const Text('Google account for Gmail and Calendar'),
                  trailing: _email == null
                      ? FilledButton(
                          onPressed: _signIn,
                          child: const Text('Sign in'),
                        )
                      : TextButton(
                          onPressed: _signOut,
                          child: const Text('Sign out'),
                        ),
                ),
                ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: const Text('Gemini API key'),
                  subtitle: const Text('Change or test your key'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _open(const Phase2Screen()),
                ),
                ExpansionTile(
                  leading: const Icon(Icons.build_outlined),
                  title: const Text('Setup & test screens'),
                  children: [
                    ListTile(
                      title: const Text('1 · Google sign-in test'),
                      onTap: () => _open(const Phase1Screen()),
                    ),
                    ListTile(
                      title: const Text('2 · Gemini key & test messages'),
                      onTap: () => _open(const Phase2Screen()),
                    ),
                    ListTile(
                      title: const Text('3 · Gmail sync'),
                      onTap: () => _open(const Phase3Screen()),
                    ),
                    ListTile(
                      title: const Text('4 · SMS (permission & simulate)'),
                      onTap: () => _open(const Phase4Screen()),
                    ),
                    ListTile(
                      title: const Text('5 · Background sync'),
                      onTap: () => _open(const Phase5Screen()),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  Widget _header(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
      ),
    ),
  );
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
          TextField(
            controller: _controller,
            maxLines: 3,
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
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
