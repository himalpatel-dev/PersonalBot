import 'package:flutter/material.dart';
import 'package:workmanager/workmanager.dart';

import 'auth/google_auth.dart';
import 'background/background.dart';
import 'background/digest.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Workmanager().initialize(callbackDispatcher);
  await GoogleAuth.init();
  try {
    // Every 15 minutes: SMS catch-up + new Gmail (keeps the existing schedule).
    await registerPeriodicSync();
    // The morning summary (or cancels it if turned off in Settings).
    await scheduleDigest();
  } catch (e) {
    debugPrint('TaskBot: could not schedule background jobs: $e');
  }
  runApp(const TaskBotApp());
}

class TaskBotApp extends StatelessWidget {
  const TaskBotApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TaskBot',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: const HomeScreen(),
    );
  }
}
