import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps the Gemini API key encrypted on the phone (Android Keystore).
/// The key is never written into the source code.
class ApiKeyStore {
  static const _storage = FlutterSecureStorage();
  static const _kGeminiKey = 'gemini_api_key';

  static Future<String?> read() => _storage.read(key: _kGeminiKey);

  static Future<void> save(String key) =>
      _storage.write(key: _kGeminiKey, value: key.trim());

  static Future<void> remove() => _storage.delete(key: _kGeminiKey);
}
