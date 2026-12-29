import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/google_auth.dart';
import '../data/api_key_store.dart';
import '../notify/notification_service.dart';
import 'activity_screen.dart';
import 'demo_data.dart';
import 'home_screen.dart';
import 'onboarding_screen.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'widgets.dart';

/// The app's frame: the welcome/setup screens on the first start, then
/// three tabs (Today, Activity, Settings).
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  bool? _onboarding; // null = still checking
  int _tab = 0;
  int _settingsVisit = 0;
  final _home = GlobalKey<HomeScreenState>();
  final _activity = GlobalKey<ActivityScreenState>();

  @override
  void initState() {
    super.initState();
    _decide();
  }

  /// First start → welcome screens. People who already set TaskBot up
  /// (signed in and key saved) skip them.
  Future<void> _decide() async {
    var onboarded = await UiPrefs.onboarded();
    if (!onboarded) {
      final email = await GoogleAuth.savedEmail();
      final key = await ApiKeyStore.read();
      if (email != null && key != null && key.isNotEmpty) {
        await UiPrefs.setOnboarded();
        onboarded = true;
      }
    }
    // On the first start the setup screen asks for notifications itself.
    await NotificationService.init(askPermission: onboarded);
    if (mounted) setState(() => _onboarding = !onboarded);
  }

  void _select(int tab) {
    setState(() {
      _tab = tab;
      if (tab == 2) _settingsVisit++; // fresh settings each visit
    });
    if (tab == 0) _home.currentState?.refresh();
    if (tab == 1) _activity.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final onboarding = _onboarding;
    if (onboarding == null) return const _Splash();
    if (onboarding) {
      return OnboardingScreen(
        onDone: () => setState(() => _onboarding = false),
      );
    }
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          HomeScreen(key: _home, onShowActivity: () => _select(1)),
          ActivityScreen(key: _activity),
          SettingsScreen(key: ValueKey(_settingsVisit)),
        ],
      ),
      bottomNavigationBar: _TabBar(index: _tab, onSelect: _select),
    );
  }
}

/// The bottom bar: paper, a hairline on top, and a short accent bar over
/// the open tab. It also fills the space behind Android's own buttons.
class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  static const _items = [
    (Icons.calendar_today_outlined, 'Today'),
    (Icons.format_list_bulleted, 'Activity'),
    (Icons.tune, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.paper,
        border: Border(top: BorderSide(color: p.line)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: SizedBox(
        height: 62,
        child: Row(
          children: [
            for (final (i, (icon, label)) in _items.indexed)
              Expanded(
                child: _item(context, icon, label, i == index, () {
                  if (i != index) HapticFeedback.selectionClick();
                  onSelect(i);
                }),
              ),
          ],
        ),
      ),
    );
  }

  Widget _item(
    BuildContext context,
    IconData icon,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    final p = Palette.of(context);
    final color = selected ? p.ink : p.soft;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: selected ? 28 : 0,
              height: 2,
              color: p.accent,
            ),
            const Spacer(),
            Icon(icon, size: 21, color: color),
            const SizedBox(height: 5),
            ExcludeSemantics(child: MonoLabel(label, color: color, size: 9.5)),
            const Spacer(),
          ],
        ),
      ),
    );
  }
}

/// Shown for a moment while TaskBot starts (same ink as the launch screen).
class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    final ink = Palette.light.ink;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemBars(
        Brightness.dark,
      ).copyWith(systemNavigationBarColor: ink),
      child: Scaffold(
        backgroundColor: ink,
        body: const Center(child: AppLogo(size: 76)),
      ),
    );
  }
}
