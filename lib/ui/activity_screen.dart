import 'package:flutter/material.dart';

import '../background/run_log.dart';
import '../pipeline/activity_log.dart';

/// What TaskBot did: every checked message, and every background run.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  List<ActivityEntry>? _messages;
  List<RunLogEntry> _runs = [];
  bool _onlyTasks = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final messages = await ActivityLog.list();
    final runs = await RunLog.list();
    if (!mounted) return;
    setState(() {
      _messages = messages;
      _runs = runs;
    });
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the message list?'),
        content: const Text(
          'This only clears this list on your phone. '
          'Nothing is removed from your Calendar.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ActivityLog.clear();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Activity'),
          actions: [
            IconButton(
              tooltip: 'Clear the message list',
              icon: const Icon(Icons.delete_outline),
              onPressed: _clear,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Messages'),
              Tab(text: 'Background runs'),
            ],
          ),
        ),
        body: TabBarView(children: [_messagesTab(), _runsTab()]),
      ),
    );
  }

  Widget _messagesTab() {
    final all = _messages;
    if (all == null) return const Center(child: CircularProgressIndicator());
    final shown = _onlyTasks
        ? all
              .where((e) => e.kind.index >= ActivityKind.duplicate.index)
              .toList()
        : all;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text(
            'Every message TaskBot checked, and what it did. '
            'This list stays on your phone.',
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Only messages with tasks'),
            value: _onlyTasks,
            onChanged: (v) => setState(() => _onlyTasks = v),
          ),
          if (shown.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Nothing yet. New messages will show up here.',
                style: TextStyle(fontStyle: FontStyle.italic),
              ),
            ),
          for (final e in shown) _messageTile(e),
        ],
      ),
    );
  }

  Widget _messageTile(ActivityEntry e) {
    final (icon, color) = switch (e.kind) {
      ActivityKind.added => (Icons.event_available, Colors.green),
      ActivityKind.review => (Icons.help_outline, Colors.orange),
      ActivityKind.duplicate => (Icons.copy_all, Colors.blueGrey),
      ActivityKind.retry => (Icons.schedule, Colors.red),
      ActivityKind.noTask => (Icons.remove_circle_outline, Colors.grey),
      ActivityKind.skipped => (Icons.block, Colors.grey),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${e.source} · ${e.from}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  if (e.preview.isNotEmpty)
                    Text(
                      e.preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontStyle: FontStyle.italic),
                    ),
                  const SizedBox(height: 4),
                  for (final line in e.lines) Text(line),
                  const SizedBox(height: 4),
                  Text(
                    _clock(e.time),
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _runsTab() {
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          const Text(
            'Each time TaskBot ran by itself in the background: about every '
            '15 minutes, for each new SMS, for notification buttons, and '
            'for the morning summary.',
          ),
          const SizedBox(height: 8),
          if (_runs.isEmpty)
            const Text(
              'No background runs yet.',
              style: TextStyle(fontStyle: FontStyle.italic),
            ),
          for (final r in _runs)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                r.ok ? Icons.check : Icons.error_outline,
                color: r.ok ? Colors.green : Colors.red,
              ),
              title: Text('${_clock(r.time)} · ${r.kind}'),
              subtitle: Text(r.summary),
            ),
        ],
      ),
    );
  }

  static String _clock(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.day}/${t.month} ${two(t.hour)}:${two(t.minute)}';
  }
}
