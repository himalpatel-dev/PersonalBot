import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// TaskBot's colors: warm paper, near-black ink and one red-orange accent.
/// Light and dark versions; read them with `Palette.of(context)`.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.paper,
    required this.surface,
    required this.ink,
    required this.soft,
    required this.line,
    required this.accent,
    required this.ok,
    required this.warn,
    required this.bad,
  });

  final Color paper; // page background
  final Color surface; // raised blocks
  final Color ink; // main text
  final Color soft; // secondary text
  final Color line; // hairlines
  final Color accent; // the one bright color
  final Color ok;
  final Color warn;
  final Color bad;

  static const light = Palette(
    paper: Color(0xFFF3EFE6),
    surface: Color(0xFFFBF9F3),
    ink: Color(0xFF17150F),
    soft: Color(0xFF6E685C),
    line: Color(0xFFDDD6C7),
    accent: Color(0xFFE5482D),
    ok: Color(0xFF2E7A4E),
    warn: Color(0xFFB7791F),
    bad: Color(0xFFC0392B),
  );

  static const dark = Palette(
    paper: Color(0xFF13120F),
    surface: Color(0xFF1C1A16),
    ink: Color(0xFFF0EBE1),
    soft: Color(0xFF9D9688),
    line: Color(0xFF34302A),
    accent: Color(0xFFFF6B4E),
    ok: Color(0xFF5DBB84),
    warn: Color(0xFFE0A84A),
    bad: Color(0xFFE36B5E),
  );

  static Palette of(BuildContext context) =>
      Theme.of(context).extension<Palette>() ?? light;

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 ? this : (other ?? this);
}

/// The three typefaces.
class Fonts {
  static const serif = 'InstrumentSerif'; // headings, big numbers
  static const sans = 'PlexSans'; // body text
  static const mono = 'PlexMono'; // small labels
}

/// Big serif heading ("12 December", "Settings").
TextStyle displayStyle(BuildContext context, {double size = 42}) => TextStyle(
  fontFamily: Fonts.serif,
  fontSize: size,
  height: 1.05,
  letterSpacing: -0.4,
  color: Palette.of(context).ink,
);

/// Small typewriter label ("COMING UP", "SMS · 4:00 PM").
TextStyle labelStyle(BuildContext context, {Color? color, double size = 11}) =>
    TextStyle(
      fontFamily: Fonts.mono,
      fontSize: size,
      fontWeight: FontWeight.w500,
      letterSpacing: 1.1,
      height: 1.3,
      color: color ?? Palette.of(context).soft,
    );

/// Status bar and navigation bar: same color as the page, dark icons on
/// paper (light icons in dark mode), no grey band behind the buttons.
SystemUiOverlayStyle systemBars(Brightness brightness) {
  final p = brightness == Brightness.light ? Palette.light : Palette.dark;
  final icons = brightness == Brightness.light
      ? Brightness.dark
      : Brightness.light;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons,
    statusBarBrightness: brightness,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: p.paper,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarContrastEnforced: false,
  );
}

/// The app's look, for light and dark mode.
ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.light ? Palette.light : Palette.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.ink,
    onPrimary: p.paper,
    secondary: p.accent,
    onSecondary: Colors.white,
    error: p.bad,
    onError: Colors.white,
    surface: p.paper,
    onSurface: p.ink,
    onSurfaceVariant: p.soft,
    outline: p.line,
    outlineVariant: p.line,
    surfaceContainerLowest: p.surface,
    surfaceContainerLow: p.surface,
    surfaceContainer: p.surface,
    surfaceContainerHigh: p.surface,
    surfaceContainerHighest: p.line.withValues(alpha: 0.5),
    primaryContainer: p.line,
    onPrimaryContainer: p.ink,
  );
  final base = ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: Fonts.sans,
    useMaterial3: true,
  );
  final shape12 = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );
  return base.copyWith(
    extensions: [p],
    scaffoldBackgroundColor: p.paper,
    splashFactory: InkRipple.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: p.paper,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      systemOverlayStyle: systemBars(brightness),
      titleTextStyle: TextStyle(
        fontFamily: Fonts.serif,
        fontSize: 30,
        color: p.ink,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.ink,
        foregroundColor: p.paper,
        disabledBackgroundColor: p.line,
        disabledForegroundColor: p.soft,
        minimumSize: const Size(0, 52),
        shape: shape12,
        textStyle: const TextStyle(
          fontFamily: Fonts.sans,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        minimumSize: const Size(0, 44),
        side: BorderSide(color: p.ink),
        shape: shape12,
        textStyle: const TextStyle(
          fontFamily: Fonts.sans,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.ink,
        shape: shape12,
        textStyle: const TextStyle(
          fontFamily: Fonts.sans,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.paper : p.soft,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.ink : p.paper,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? p.ink : p.line,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.accent,
      linearTrackColor: p.line,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: p.ink, width: 1.4),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.paper,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: TextStyle(
        fontFamily: Fonts.serif,
        fontSize: 28,
        color: p.ink,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: TextStyle(fontFamily: Fonts.sans, color: p.paper),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    dividerTheme: DividerThemeData(color: p.line, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(
      iconColor: p.ink,
      contentPadding: EdgeInsets.zero,
    ),
    timePickerTheme: TimePickerThemeData(backgroundColor: p.paper),
  );
}

/// How each kind of task is labelled: a short word and a muted color.
class TaskStyle {
  const TaskStyle(this.label, this.color);
  final String label;
  final Color color;

  static TaskStyle of(String? type) => switch (type?.toLowerCase()) {
    'payment' => const TaskStyle('BILL', Color(0xFF2E7A4E)),
    'meeting' => const TaskStyle('MEETING', Color(0xFF2F5DA8)),
    'appointment' => const TaskStyle('APPOINTMENT', Color(0xFF1F7F7A)),
    'deadline' => const TaskStyle('DEADLINE', Color(0xFFC0392B)),
    'delivery' => const TaskStyle('DELIVERY', Color(0xFFB8621B)),
    'call' => const TaskStyle('CALL', Color(0xFF6A4C93)),
    'buy' => const TaskStyle('BUY', Color(0xFF2E7A4E)),
    'sell' => const TaskStyle('SELL', Color(0xFFA23B5C)),
    _ => const TaskStyle('TASK', Color(0xFF6E685C)),
  };
}
