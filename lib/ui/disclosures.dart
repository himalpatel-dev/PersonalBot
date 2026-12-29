import 'package:flutter/material.dart';

import '../config.dart';
import '../sources/sms_source.dart';
import '../system/system_settings.dart';
import 'theme.dart';
import 'widgets.dart';

// "Prominent disclosures": Google (for Gmail) and Google Play (for reading
// messages) require the app itself to say what it collects and why, BEFORE
// asking for the permission, with a clear way to say no.

/// Before Google's own sign-in and permission screens.
/// Returns true if you tap Continue.
Future<bool> explainGoogleAccess(BuildContext context) => _show(
  context,
  title: 'Before you sign in',
  sections: [
    (
      'Google will ask you to allow',
      [
        'Read your Gmail: to find bills, appointments, deliveries and '
            'deadlines in new emails.',
        'Make a calendar named "TaskBot" in your Google Calendar and add '
            'those tasks to it. TaskBot can\'t see or change your other '
            'calendars.',
      ],
    ),
    (
      'What happens to your emails',
      [
        'New emails are sent to Google Gemini (AI) only to find tasks in '
            'them.',
        'TaskBot has no server. A short preview of each checked message '
            'stays on this phone, encrypted, so you can see what TaskBot did.',
        'TaskBot never sends, deletes or changes your emails.',
        'Your data is not sold, not used for ads, and not used to train AI '
            'models.',
        'Sign out in Settings at any time: TaskBot\'s access is removed and '
            'its saved data is deleted.',
      ],
    ),
  ],
);

/// Before Android's "Notification access" page. Returns true if you tap
/// Continue (the page is then opened).
Future<bool> explainMessageAccess(BuildContext context) async {
  final ok = await _show(
    context,
    title: 'Reading your messages',
    sections: [
      (
        'TaskBot will read',
        [
          'New SMS and chat messages, from the notifications of Google '
              'Messages or Samsung Messages: to find bills, appointments, '
              'deliveries and deadlines.',
          'Notifications from other apps are ignored.',
        ],
      ),
      (
        'What happens to your messages',
        [
          'OTPs and verification codes are removed on the phone and never '
              'sent anywhere.',
          'Other new messages are sent to Google Gemini (AI) only to find '
              'tasks in them.',
          'A short preview stays on this phone, encrypted. Your messages are '
              'not sold, not used for ads, and not used to train AI models.',
          'Turn it off any time: Settings → SMS and chat messages.',
        ],
      ),
      ('Next', ['In the list that opens, turn TaskBot on and tap Allow.']),
    ],
  );
  if (ok) await SmsSource.openAccess();
  return ok;
}

Future<bool> _show(
  BuildContext context, {
  required String title,
  required List<(String, List<String>)> sections,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => _DisclosureDialog(title, sections),
  );
  return ok == true;
}

class _DisclosureDialog extends StatelessWidget {
  const _DisclosureDialog(this.title, this.sections);

  final String title;
  final List<(String, List<String>)> sections;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final t = Theme.of(context).textTheme;

    Widget point(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7, right: 10),
            child: Container(width: 5, height: 5, color: p.accent),
          ),
          Expanded(child: Text(text, style: t.bodyMedium)),
        ],
      ),
    );

    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, (label, points)) in sections.indexed) ...[
              if (i > 0) const SizedBox(height: 8),
              MonoLabel(label),
              const SizedBox(height: 10),
              for (final text in points) point(text),
            ],
            if (kPrivacyPolicyUrl.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  foregroundColor: p.accent,
                ),
                onPressed: () => SystemSettings.openUrl(kPrivacyPolicyUrl),
                child: const Text('Read the privacy policy'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: p.soft),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
