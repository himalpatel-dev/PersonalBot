import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:workmanager/workmanager.dart';

import 'auth/google_auth.dart';
import 'background/background.dart';
import 'background/digest.dart';
import 'data/api_key_store.dart';
import 'data/app_settings.dart';
import 'data/settings_changes.dart';
import 'system/logs.dart';
import 'ui/app_shell.dart';
import 'ui/demo_data.dart';
import 'ui/theme.dart';

Future<void> main() async {
  quietLogsInRelease();
  WidgetsFlutterBinding.ensureInitialized();
  // Once, after an update: the Gemini key moves to TaskBot's own vault.
  await ApiKeyStore.moveFromOldStorage();
  // Draw behind the status bar and Android's buttons; each screen pads
  // itself, so the page color runs from the top edge to the bottom edge.
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    systemBars(WidgetsBinding.instance.platformDispatcher.platformBrightness),
  );
  await Workmanager().initialize(callbackDispatcher);
  await GoogleAuth.init();
  try {
    // Every 15 minutes: new SMS/chats + new Gmail (keeps the schedule).
    await registerPeriodicSync();
    // The morning summary (or cancels it if turned off in Settings).
    await scheduleDigest();
  } catch (e) {
    debugPrint('TaskBot: could not schedule background jobs: $e');
  }
  await syncMessageListener(await AppSettings.load());
  await UiPrefs.load();
  runApp(const TaskBotApp());
}

class TaskBotApp extends StatelessWidget {
  const TaskBotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaskBot',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      // Every screen, pushed ones too, gets the paper-colored bars.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemBars(Theme.of(context).brightness),
        child: child!,
      ),
      home: const AppShell(),
    );
  }
}
