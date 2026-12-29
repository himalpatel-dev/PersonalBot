import 'package:flutter/material.dart';

import 'theme.dart';

/// A small uppercase label in the typewriter font.
class MonoLabel extends StatelessWidget {
  const MonoLabel(this.text, {super.key, this.color, this.size = 11});

  final String text;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: labelStyle(context, color: color, size: size),
  );
}

/// "COMING UP ─────── NEXT 7 DAYS": a label, a hairline, and a note.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing, this.top = 32});

  final String text;
  final String? trailing;
  final double top;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 12),
      child: Row(
        children: [
          MonoLabel(text, color: Palette.of(context).ink),
          const SizedBox(width: 12),
          const Expanded(child: Divider()),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            MonoLabel(trailing!),
          ],
        ],
      ),
    );
  }
}

/// A day like a torn-off calendar page: SAT / 13 / DEC.
class DateBlock extends StatelessWidget {
  const DateBlock(this.date, {super.key});

  final DateTime? date;

  static const _days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
  static const _months = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', //
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
  ];

  @override
  Widget build(BuildContext context) {
    final d = date;
    final p = Palette.of(context);
    return SizedBox(
      width: 48,
      child: d == null
          ? Text('?', style: displayStyle(context, size: 30))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MonoLabel(_days[d.weekday - 1], size: 10),
                Text('${d.day}', style: displayStyle(context, size: 32)),
                MonoLabel(_months[d.month - 1], size: 10, color: p.soft),
              ],
            ),
    );
  }
}

/// A task type: a small colored square and a word (BILL, MEETING…).
class TypeTag extends StatelessWidget {
  const TypeTag(this.type, {super.key});

  final String? type;

  @override
  Widget build(BuildContext context) {
    final s = TaskStyle.of(type);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 7, height: 7, color: s.color),
        const SizedBox(width: 6),
        MonoLabel(s.label, color: s.color, size: 10),
      ],
    );
  }
}

/// A colored dot and a label, e.g. "● LIVE · 2 MIN AGO".
class StatusLine extends StatelessWidget {
  const StatusLine(this.text, this.color, {super.key});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        MonoLabel(text, color: Palette.of(context).ink),
      ],
    );
  }
}

/// A text button with an arrow: "Add to calendar →".
class ArrowButton extends StatelessWidget {
  const ArrowButton(this.text, {super.key, this.onPressed, this.color});

  final String text;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final c = onPressed == null ? p.soft : (color ?? p.ink);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: c,
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text),
          const SizedBox(width: 6),
          Icon(Icons.arrow_forward, size: 16, color: c),
        ],
      ),
    );
  }
}

/// A notice with a colored bar on the left, and an optional action.
class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    this.icon,
    required this.color,
    required this.title,
    this.text,
    this.action,
    this.onAction,
  });

  final IconData? icon; // not shown; kept so older screens still compile
  final Color color;
  final String title;
  final String? text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: color),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (text != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                text!,
                                style: TextStyle(fontSize: 13, color: p.soft),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (action != null)
                      ArrowButton(action!, onPressed: onAction, color: color),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Nothing here yet": a serif italic line and a short explanation.
class EmptyNote extends StatelessWidget {
  const EmptyNote({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: displayStyle(
              context,
              size: 26,
            ).copyWith(fontStyle: FontStyle.italic),
          ),
          const SizedBox(height: 6),
          Text(text, style: TextStyle(color: Palette.of(context).soft)),
        ],
      ),
    );
  }
}

/// The TaskBot mark, drawn the same way as the app icon: a chat bubble
/// with a check, on an ink square.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _LogoPainter()),
    );
  }
}

class _LogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on the icon's 108×108 grid, using its middle 30..78 part.
    final s = size.width / 60;
    canvas.translate(-24 * s, -24 * s);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(24 * s, 24 * s, 60 * s, 60 * s),
        Radius.circular(16 * s),
      ),
      Paint()..color = Palette.light.ink,
    );
    final bubble = Path()
      ..moveTo(42 * s, 34 * s)
      ..lineTo(66 * s, 34 * s)
      ..arcToPoint(Offset(74 * s, 42 * s), radius: Radius.circular(8 * s))
      ..lineTo(74 * s, 58 * s)
      ..arcToPoint(Offset(66 * s, 66 * s), radius: Radius.circular(8 * s))
      ..lineTo(51 * s, 66 * s)
      ..lineTo(40 * s, 74 * s)
      ..lineTo(42 * s, 66 * s)
      ..arcToPoint(Offset(34 * s, 58 * s), radius: Radius.circular(8 * s))
      ..lineTo(34 * s, 42 * s)
      ..arcToPoint(Offset(42 * s, 34 * s), radius: Radius.circular(8 * s))
      ..close();
    canvas.drawPath(bubble, Paint()..color = Palette.light.paper);
    canvas.drawPath(
      Path()
        ..moveTo(44 * s, 50 * s)
        ..lineTo(51 * s, 57 * s)
        ..lineTo(64 * s, 44 * s),
      Paint()
        ..color = Palette.light.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5 * s
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => false;
}

/// A numbered card with a title, a short explanation and a button
/// (used by the developer test screens).
class StepCard extends StatelessWidget {
  const StepCard({
    super.key,
    required this.number,
    required this.title,
    required this.subtitle,
    required this.button,
    this.done = false,
    this.extra,
  });

  final int number;
  final String title;
  final String subtitle;
  final Widget button;
  final bool done;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                MonoLabel(done ? 'DONE' : number.toString().padLeft(2, '0')),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(subtitle),
            if (extra != null) ...[const SizedBox(height: 12), extra!],
            const SizedBox(height: 12),
            button,
          ],
        ),
      ),
    );
  }
}

/// A box for status messages; shows a spinner while [busy].
class ResultBox extends StatelessWidget {
  const ResultBox({super.key, required this.text, this.busy = false});

  final String text;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (busy) ...[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(child: SelectableText(text)),
        ],
      ),
    );
  }
}

/// Shows a short message at the bottom of the screen.
void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
