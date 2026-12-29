import 'package:taskbot_mms/taskbot_mms.dart';

/// Encrypts text before TaskBot saves it on the phone (AES-256-GCM, with
/// the key kept in the Android Keystore; see Vault.java in taskbot_mms).
///
/// Encrypted text starts with [prefix]. Text without it was saved by an
/// older TaskBot version, before encryption: it is read as it is and
/// encrypted the next time it is saved.
class Vault {
  static const prefix = 'e1:';

  /// Tests replace these (unit tests have no Android Keystore).
  static Future<List<String>> Function(List<String>) sealer = TaskbotMms.seal;
  static Future<List<String?>> Function(List<String>) opener = TaskbotMms.open;

  static bool isSealed(String text) => text.startsWith(prefix);

  /// Throws if the phone's key store can't be used: then nothing is saved,
  /// rather than saving it unencrypted.
  static Future<String> seal(String text) async =>
      (await sealAll([text])).single;

  static Future<List<String>> sealAll(List<String> texts) async {
    if (texts.isEmpty) return const [];
    final out = await sealer(texts);
    if (out.length != texts.length) throw StateError('Vault: wrong reply');
    return out;
  }

  /// null if [text] can't be decrypted.
  static Future<String?> open(String text) async =>
      (await openAll([text])).single;

  /// Only encrypted entries go to Android; old plain entries come back as
  /// they are. An entry is null if it can't be decrypted.
  static Future<List<String?>> openAll(List<String> texts) async {
    final sealedAt = [
      for (var i = 0; i < texts.length; i++)
        if (isSealed(texts[i])) i,
    ];
    final out = List<String?>.of(texts);
    if (sealedAt.isEmpty) return out;
    try {
      final opened = await opener([for (final i in sealedAt) texts[i]]);
      for (var j = 0; j < sealedAt.length; j++) {
        out[sealedAt[j]] = j < opened.length ? opened[j] : null;
      }
    } catch (_) {
      for (final i in sealedAt) {
        out[i] = null;
      }
    }
    return out;
  }
}
