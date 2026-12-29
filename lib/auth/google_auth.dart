import 'package:extension_google_sign_in_as_googleapis_auth/extension_google_sign_in_as_googleapis_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:googleapis_auth/googleapis_auth.dart' show AuthClient;
import 'package:http/http.dart' as http;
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
    // Popup 2: "Allow TaskBot to read Gmail / manage its calendar".
    final auth = await account.authorizationClient.authorizeScopes(
      kGoogleScopes,
    );
    if (!await _tokenWorks(auth.accessToken)) {
      // The phone remembered a permission that Google has since removed
      // (e.g. at myaccount.google.com). Forget it and ask again: now
      // Google shows its permission screens.
      await _forget(auth.accessToken);
      await account.authorizationClient.authorizeScopes(kGoogleScopes);
    }
    // Remember which account, so background jobs can ask for its token.
    await SharedPreferencesAsync().setString(_kEmailKey, account.email);
    return account.email;
  }

  /// Signs out AND removes TaskBot's access to Gmail and Calendar at
  /// Google (like deleting TaskBot at myaccount.google.com/connections).
  /// Returns false if Google couldn't be reached to remove the access
  /// (e.g. no internet); this phone is signed out either way.
  static Future<bool> signOut() async {
    await init();
    var revoked = false;
    final email = await savedEmail();
    if (email != null) {
      try {
        // A working token for this account (no popup). null = TaskBot has
        // no access any more (e.g. it was removed on Google's page).
        final token = await _workingToken(email);
        if (token == null) {
          revoked = true; // nothing left to remove
        } else {
          // Google's own "remove access": ends TaskBot's whole permission
          // for this account, not just this one token.
          final res = await http.post(
            Uri.parse('https://oauth2.googleapis.com/revoke'),
            body: {'token': token},
          );
          revoked = res.statusCode == 200;
          if (!revoked) {
            debugPrint('TaskBot: revoke answered ${res.statusCode}');
          }
          await _forget(token); // and forget it on this phone
        }
      } catch (e) {
        debugPrint('TaskBot: could not remove Google access: $e');
      }
    }
    // The sign-in library's own way, as a second try (it only knows
    // accounts used since the app started, so it often has nothing to do).
    try {
      await GoogleSignIn.instance.disconnect();
    } catch (e) {
      debugPrint('TaskBot: disconnect: $e');
    }
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
    await SharedPreferencesAsync().remove(_kEmailKey);
    return revoked;
  }

  /// This account's token if Google still accepts it, asking the phone for
  /// a new one once if not. null = no access (no popup is ever shown).
  static Future<String?> _workingToken(String email) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final tokens = await GoogleSignInPlatform.instance
          .clientAuthorizationTokensForScopes(
            ClientAuthorizationTokensForScopesParameters(
              request: AuthorizationRequestDetails(
                scopes: kGoogleScopes,
                userId: null,
                email: email,
                promptIfUnauthorized: false,
              ),
            ),
          );
      final token = tokens?.accessToken;
      if (token == null) return null;
      if (await _tokenWorks(token)) return token;
      await _forget(token);
    }
    return null;
  }

  /// Whether Google still accepts [token]. The phone keeps tokens for a
  /// while, even after the access was removed at Google. If Google can't
  /// be asked (no internet), the token is assumed to work.
  static Future<bool> _tokenWorks(String token) async {
    try {
      final res = await http.post(
        Uri.parse('https://oauth2.googleapis.com/tokeninfo'),
        body: {'access_token': token},
      );
      return res.statusCode != 400; // 400 = invalid or expired
    } catch (_) {
      return true;
    }
  }

  /// Makes the phone forget [token], so it asks Google again next time.
  static Future<void> _forget(String token) async {
    try {
      await GoogleSignInPlatform.instance.clearAuthorizationToken(
        ClearAuthorizationTokenParams(accessToken: token),
      );
    } catch (_) {}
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
