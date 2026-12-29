import 'package:flutter/material.dart';

import '../pipeline/activity_log.dart';
import 'demo_data.dart';
import 'theme.dart';
import 'widgets.dart';

/// What TaskBot did with every message it checked, newest first.
class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key});

  @override
  State<ActivityScreen> createState() => ActivityScreenState();
}

class ActivityScreenState extends State<ActivityScreen> {
  List<ActivityEntry>? _entries;
  bool _onlyTasks = false;

  @override
  void initState() {
    super.initState();
    UiPrefs.demo.addListener(refresh);
    refresh();
  }

  @override
  void dispose() {
    UiPrefs.demo.removeListener(refresh);
    super.dispose();
  }

  Future<void> refresh() async {
    final entries = UiPrefs.demo.value
        ? DemoData.activity()
        : await ActivityLog.list();
    if (mounted) setState(() => _entries = entries);
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear this list?'),
        content: const Text(
          'This only clears the list on your phone. '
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
    if (ok != true || UiPrefs.demo.value) return;
    await ActivityLog.clear();
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final all = _entries;
    final shown = all == null
        ? null
        : _onlyTasks
        ? all
              .where((e) => e.kind.index >= ActivityKind.duplicate.index)
              .toList()
        : all;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: p.accent,
          onRefresh: refresh,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text('Activity', style: displayStyle(context)),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: p.soft),
                    onPressed: _clear,
                    child: const Text('Clear'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Every message TaskBot read, and what it did with it. '
                'This list never leaves your phone.',
                style: TextStyle(color: p.soft, height: 1.45),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  _filter('All messages', !_onlyTasks, false),
                  const SizedBox(width: 22),
                  _filter('Tasks found', _onlyTasks, true),
                ],
              ),
              Divider(height: 1, color: p.line),
              if (shown == null)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Center(
                    child: CircularProgressIndicator(color: p.accent),
                  ),
                )
              else if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 28),
                  child: EmptyNote(
                    title: 'Nothing here yet.',
                    text:
                        'Messages show up here after TaskBot checks them. '
                        'Pull down to refresh.',
                  ),
                )
              else
                ..._grouped(shown),
            ],
          ),
        ),
      ),
    );
  }

  /// A text tab with an accent underline when selected.
  Widget _filter(String text, bool selected, bool value) {
    final p = Palette.of(context);
    return InkWell(
      onTap: () => setState(() => _onlyTasks = value),
      child: Container(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? p.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: selected ? p.ink : p.soft,
          ),
        ),
      ),
    );
  }

  List<Widget> _grouped(List<ActivityEntry> entries) {
    final out = <Widget>[];
    String? lastDay;
    var first = true;
    for (final e in entries) {
      final day = _dayLabel(e.time);
      if (day != lastDay) {
        out.add(SectionLabel(day, top: first ? 22 : 30));
        lastDay = day;
        first = true;
      }
      if (!first) out.add(const Divider(height: 26));
      out.add(_row(e));
      first = false;
    }
    return out;
  }

  Widget _row(ActivityEntry e) {
    final p = Palette.of(context);
    final (Color color, String label) = switch (e.kind) {
      ActivityKind.added => (p.ok, 'Added'),
      ActivityKind.review => (p.warn, 'To review'),
      ActivityKind.duplicate => (p.soft, 'Already added'),
      ActivityKind.retry => (p.bad, 'Will retry'),
      ActivityKind.noTask => (p.soft, 'No task'),
      ActivityKind.skipped => (p.soft, 'Skipped'),
    };
    final showLines =
        e.kind == ActivityKind.added ||
        e.kind == ActivityKind.review ||
        e.kind == ActivityKind.retry;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 62,
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: MonoLabel(_clock(e.time), size: 10),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      e.from,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 10),
                  MonoLabel(label, color: color, size: 10),
                ],
              ),
              if (e.preview.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    e.preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.soft, fontSize: 14, height: 1.4),
                  ),
                ),
              if (showLines)
                for (final line in e.lines)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.only(left: 10),
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: color, width: 2)),
                    ),
                    child: Text(
                      line,
                      style: const TextStyle(fontSize: 14, height: 1.35),
                    ),
                  ),
              const SizedBox(height: 6),
              MonoLabel('via ${e.source}', size: 9.5),
            ],
          ),
        ),
      ],
    );
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _dayLabel(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${t.day} ${_months[t.month - 1]}';
  }

  static String _clock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
  }
}
