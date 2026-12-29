import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:taskbot_mms/taskbot_mms.dart';

import '../config.dart';

/// Keeps the Gemini API key encrypted on the phone (Android Keystore).
/// The key is never written into the source code.
///
/// The key is kept by TaskBot's own vault, which the screen and the
/// background jobs share safely. (It used to be kept by
/// flutter_secure_storage, which breaks when the screen and a background
/// job open it at the same moment: one of them could not decrypt the key
/// and deleted it.)
class ApiKeyStore {
  static const _kGeminiKey = 'gemini_api_key';
  static const _kMoved = 'gemini_key_moved_v1';

  /// True when this build has the shared key built in ([kBuiltInGeminiKey]):
  /// then nobody has to add a key.
  static bool get builtIn => kBuiltInGeminiKey.isNotEmpty;

  /// The key saved on this phone, or else the built-in one.
  static Future<String?> read() async {
    final key = await TaskbotMms.readSecret(_kGeminiKey);
    if (key != null && key.isNotEmpty) return key;
    return builtIn ? kBuiltInGeminiKey : null;
  }

  static Future<void> save(String key) =>
      TaskbotMms.writeSecret(_kGeminiKey, key.trim());

  static Future<void> remove() => TaskbotMms.deleteSecret(_kGeminiKey);

  /// Moves a key saved by an older TaskBot to the new place, once.
  /// Call it only from the app's screen (in `main`), never from a
  /// background job: the old storage must be opened by one engine only.
  static Future<void> moveFromOldStorage() async {
    final prefs = SharedPreferencesAsync();
    if (await prefs.getBool(_kMoved) ?? false) return;
    try {
      if (await read() == null) {
        const old = FlutterSecureStorage();
        final key = await old.read(key: _kGeminiKey);
        if (key != null && key.trim().isNotEmpty) await save(key);
        await old.delete(key: _kGeminiKey);
      }
      await prefs.setBool(_kMoved, true);
    } catch (e) {
      // Try again at the next app start; the user can also re-enter the key.
      debugPrint('TaskBot: could not move the Gemini key: $e');
    }
  }
}
