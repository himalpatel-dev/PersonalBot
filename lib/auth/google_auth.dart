import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Everything about logging in to Google and getting a token for Gmail/Calendar.
class GoogleAuth {
  static const _kEmailKey = 'google_email';
  static Future<void>? _initFuture;

  /// Must run once in every isolate before anything else: once in the app,
  /// and once inside each background job (they are separate Dart worlds).
  static Future<void> init() => _initFuture ??= GoogleSignIn.instance
      .initialize(serverClientId: kWebClientId);

  /// The Google account we signed in with last time, or null.
  static Future<String?> savedEmail() =>
      SharedPreferencesAsync().getString(_kEmailKey);

  /// Full sign-in with Google's popups. Only call this from a button tap.
  static Future<String> signIn() async {
    await init();
    // Popup 1: choose your Google account.
    final account = await GoogleSignIn.instance.authenticate(
      scopeHint: kGoogleScopes,
    );
    // Popup 2: "Allow TaskBot to read Gmail / manage Calendar events".
    await account.authorizationClient.authorizeScopes(kGoogleScopes);
    // Remember which account, so background jobs can ask for its token.
    await SharedPreferencesAsync().setString(_kEmailKey, account.email);
    return account.email;
  }

  static Future<void> signOut() async {
    await init();
    await GoogleSignIn.instance.signOut();
    await SharedPreferencesAsync().remove(_kEmailKey);
  }

  /// Returns an HTTP client that is logged in to Gmail + Calendar.
  ///
  /// [allowUi] = false → never shows a popup (use this in background jobs).
  /// Returns null if the user has to open the app and sign in again.
  ///
  /// We call the platform layer directly (instead of
  /// `GoogleSignIn.instance.authorizationClient`) because only this lets us
  /// say WHICH account we want. Without that, a phone with several Google
  /// accounts would need an account picker, which a background job can't show.
  static Future<AuthClient?> authClient({required bool allowUi}) async {
    await init();
    final email = await savedEmail();
    if (email == null) return null;

    final tokens = await GoogleSignInPlatform.instance
        .clientAuthorizationTokensForScopes(
          ClientAuthorizationTokensForScopesParameters(
            request: AuthorizationRequestDetails(
              scopes: kGoogleScopes,
              userId: null,
              email: email,
              promptIfUnauthorized: allowUi,
            ),
          ),
        );
    if (tokens == null) return null;

    return GoogleSignInClientAuthorization(
      accessToken: tokens.accessToken,
    ).authClient(scopes: kGoogleScopes);
  }
}
