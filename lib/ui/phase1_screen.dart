import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import '../auth/google_auth.dart';
import '../background/background.dart';
import '../calendar/calendar_service.dart';
import '../data/vault.dart';
import 'widgets.dart';

/// Phase 1 tests (all passed on 2026-11-18). Kept so the background test
/// can be re-run, e.g. after changing vivo battery settings in Phase 5.
class Phase1Screen extends StatefulWidget {
  const Phase1Screen({super.key});

  @override
  State<Phase1Screen> createState() => _Phase1ScreenState();
}

class _Phase1ScreenState extends State<Phase1Screen>
    with WidgetsBindingObserver {
  String? _email;
  String? _bgResult;
  String _status = 'Ready.';
  bool _busy = false;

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

  /// When you come back to the app, re-read the background job's result.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final email = await GoogleAuth.savedEmail();
    final stored = await SharedPreferencesAsync().getString(kBgResultKey);
    final bg = stored == null ? null : await Vault.open(stored);
    if (!mounted) return;
    setState(() {
      _email = email;
      _bgResult = bg;
    });
  }

  Future<void> _run(String label, Future<String> Function() action) async {
    setState(() {
      _busy = true;
      _status = '$label…';
    });
    String status;
    try {
      status = await action();
    } catch (e) {
      status = '❌ $label failed:\n$e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
    });
    await _refresh();
  }

  void _signIn() => _run('Signing in', () async {
    final email = await GoogleAuth.signIn();
    return '✅ Signed in as $email';
  });

  void _createEvent() => _run('Creating calendar event', () async {
    final client = await GoogleAuth.authClient(allowUi: true);
    if (client == null) return '❌ Not signed in. Do step 1 first.';
    try {
      final event = await CalendarService(client).createTestEvent();
      return '✅ "${event.summary}" added for tomorrow 10:00 AM.\n'
          'Open the Google Calendar app to check.';
    } finally {
      client.close();
    }
  });

  void _scheduleBackgroundTest() => _run('Scheduling background job', () async {
    await SharedPreferencesAsync().remove(kBgResultKey);
    await Workmanager().registerOneOffTask(
      'gmail-test',
      kGmailTestTask,
      initialDelay: const Duration(seconds: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.replace,
    );
    return '⏳ Scheduled to run in ~15 seconds.\n'
        'Now press your phone\'s HOME button to leave the app, '
        'wait 1 minute, then come back here.';
  });

  void _signOut() => _run('Signing out', () async {
    await GoogleAuth.signOut();
    return 'Signed out.';
  });

  @override
  Widget build(BuildContext context) {
    final signedIn = _email != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Phase 1 tests')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          StepCard(
            number: 1,
            title: 'Sign in with Google',
            subtitle: signedIn ? 'Signed in as $_email' : 'Not signed in',
            done: signedIn,
            button: FilledButton(
              onPressed: _busy ? null : _signIn,
              child: Text(signedIn ? 'Sign in again' : 'Sign in'),
            ),
          ),
          StepCard(
            number: 2,
            title: 'Create a test Calendar event',
            subtitle: 'Adds "🤖 TaskBot test event" tomorrow at 10:00 AM',
            button: FilledButton(
              onPressed: _busy || !signedIn ? null : _createEvent,
              child: const Text('Create event'),
            ),
          ),
          StepCard(
            number: 3,
            title: 'Read Gmail from a background job',
            subtitle:
                'Can the app get a Google token while it is NOT on '
                'screen?',
            done: _bgResult?.contains('✅') ?? false,
            button: FilledButton(
              onPressed: _busy || !signedIn ? null : _scheduleBackgroundTest,
              child: const Text('Start background test'),
            ),
            extra: _bgResult == null
                ? null
                : ResultBox(text: 'Background result:\n$_bgResult'),
          ),
          const SizedBox(height: 8),
          ResultBox(text: _status, busy: _busy),
          if (signedIn)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _busy ? null : _signOut,
                child: const Text('Sign out'),
              ),
            ),
        ],
      ),
    );
  }
}
