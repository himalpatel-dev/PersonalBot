// App-wide settings.

/// Shown in Settings → About. Keep it the same as `version:` in pubspec.yaml.
const kAppVersion = '1.0.0';

/// The "TaskBot Web" client ID from Google Cloud → Google Auth Platform → Clients.
/// This is NOT a secret (it only names the app), so it's fine to keep in code.
/// Never put the client *secret* here — the app doesn't need it.
const kWebClientId =
    '818311069238-g7jt16fdf7dkt0372gh50v0ufl160tvq.apps.googleusercontent.com';

/// Which Gemini model finds tasks in messages. Changing it is a one-line edit.
/// 3.5 Flash-Lite: stable, on Google's free tier, cheapest Gemini model.
const kGeminiModel = 'gemini-3.5-flash-lite';

/// Models you can pick in Settings (id → what to show). See PLAN.md §7.5.
const kGeminiModels = <String, String>{
  'gemini-3.5-flash-lite': 'Flash-Lite: cheapest (default)',
  'gemini-3.8-flash': 'Flash: smarter, costs a bit more',
};

/// Gemini API version header (from Google's Interactions API docs).
const kGeminiApiRevision = '2026-05-20';

/// TaskBot's privacy policy page on your website (Google needs one for
/// Gmail access). Empty = no link is shown in the app yet.
const kPrivacyPolicyUrl = 'https://www.krimal.in/privacy-policy-taskbot.html';

/// What the app asks Google permission for. Must match the scopes you added
/// under "Data Access" in Google Cloud (plus openid, userinfo.email and
/// userinfo.profile, which Google sign-in itself asks for).
const kGoogleScopes = <String>[
  'https://www.googleapis.com/auth/gmail.readonly', // read Gmail (cannot send/delete)
  // Only TaskBot's own "TaskBot" calendar: make it, manage events in it.
  // It can't see or change the user's other calendars.
  'https://www.googleapis.com/auth/calendar.app.created',
];

/// The shared Gemini key, built into the app at build time:
///   flutter build apk --dart-define-from-file=secrets/gemini_key.json
/// It is never written into the code. Empty when built without it; then
/// the user adds a key in Settings, as before.
const kBuiltInGeminiKey = String.fromEnvironment('GEMINI_API_KEY');
