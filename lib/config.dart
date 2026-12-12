// App-wide settings.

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

/// What the app asks Google permission for. Must match the scopes you added
/// under "Data Access" in Google Cloud.
const kGoogleScopes = <String>[
  'https://www.googleapis.com/auth/gmail.readonly', // read Gmail (cannot send/delete)
  'https://www.googleapis.com/auth/calendar.events', // add/edit calendar events
];
