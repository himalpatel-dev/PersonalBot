import 'package:flutter/material.dart';

/// A numbered card with a title, a short explanation and a button.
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
                CircleAvatar(
                  radius: 14,
                  child: done
                      ? const Icon(Icons.check, size: 16)
                      : Text('$number'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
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

/// A grey box for status messages; shows a spinner while [busy].
class ResultBox extends StatelessWidget {
  const ResultBox({super.key, required this.text, this.busy = false});

  final String text;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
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
