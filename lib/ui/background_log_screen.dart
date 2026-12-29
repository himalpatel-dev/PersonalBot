import 'package:flutter/material.dart';

import '../background/run_log.dart';
import 'theme.dart';

/// Developer screen: each time TaskBot ran by itself in the background.
class BackgroundLogScreen extends StatefulWidget {
  const BackgroundLogScreen({super.key});

  @override
  State<BackgroundLogScreen> createState() => _BackgroundLogScreenState();
}

class _BackgroundLogScreenState extends State<BackgroundLogScreen> {
  List<RunLogEntry>? _runs;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final runs = await RunLog.list();
    if (mounted) setState(() => _runs = runs);
  }

  @override
  Widget build(BuildContext context) {
    final runs = _runs;
    return Scaffold(
      appBar: AppBar(title: const Text('Background log')),
      body: runs == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  0,
                  16,
                  24 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  const Text(
                    'About every 15 minutes, for each new SMS or chat, for '
                    'notification buttons, and for the morning summary.',
                  ),
                  const SizedBox(height: 8),
                  if (runs.isEmpty) const Text('No background runs yet.'),
                  for (final r in runs)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        r.ok ? Icons.check_circle_outline : Icons.error_outline,
                        color: r.ok
                            ? Palette.of(context).ok
                            : Palette.of(context).bad,
                      ),
                      title: Text('${_clock(r.time)} · ${r.kind}'),
                      subtitle: Text(r.summary),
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
}
