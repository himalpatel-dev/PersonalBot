import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';

/// Your choices on the Settings screen. Saved on the phone, and read by
/// the app and by every background job.
class AppSettings {
  const AppSettings({
    this.paused = false,
    this.smsOn = true,
    this.gmailOn = true,
    this.autoAdd = true,
    this.digestOn = true,
    this.digestHour = 8,
    this.digestMinute = 0,
    this.blockedSenders = const [],
    this.allowedSenders = const [],
    this.model = kGeminiModel,
  });

  /// Stop checking messages until turned back on.
  final bool paused;

  /// Read SMS / Gmail at all. Messages that arrive while off are never read.
  final bool smsOn;
  final bool gmailOn;

  /// true: sure tasks go straight to Calendar. false: always ask first.
  final bool autoAdd;

  /// Morning summary notification, and when it is shown.
  final bool digestOn;
  final int digestHour;
  final int digestMinute;

  /// Senders to ignore, and senders to check even when they look like ads.
  /// A sender matches if its name/number/email contains the text.
  final List<String> blockedSenders;
  final List<String> allowedSenders;

  /// Gemini model id (see kGeminiModels).
  final String model;

  static const _kPaused = 'set_paused';
  static const _kSms = 'set_sms_on';
  static const _kGmail = 'set_gmail_on';
  static const _kAutoAdd = 'set_auto_add';
  static const _kDigest = 'set_digest_on';
  static const _kDigestHour = 'set_digest_hour';
  static const _kDigestMinute = 'set_digest_minute';
  static const _kBlocked = 'set_blocked_senders';
  static const _kAllowed = 'set_allowed_senders';
  static const _kModel = 'set_model';

  static Future<AppSettings> load() async {
    final p = SharedPreferencesAsync();
    const d = AppSettings();
    final model = await p.getString(_kModel);
    return AppSettings(
      paused: await p.getBool(_kPaused) ?? d.paused,
      smsOn: await p.getBool(_kSms) ?? d.smsOn,
      gmailOn: await p.getBool(_kGmail) ?? d.gmailOn,
      autoAdd: await p.getBool(_kAutoAdd) ?? d.autoAdd,
      digestOn: await p.getBool(_kDigest) ?? d.digestOn,
      digestHour: await p.getInt(_kDigestHour) ?? d.digestHour,
      digestMinute: await p.getInt(_kDigestMinute) ?? d.digestMinute,
      blockedSenders: await p.getStringList(_kBlocked) ?? d.blockedSenders,
      allowedSenders: await p.getStringList(_kAllowed) ?? d.allowedSenders,
      // A model that was removed from the list falls back to the default.
      model: kGeminiModels.containsKey(model) ? model! : d.model,
    );
  }

  Future<void> save() async {
    final p = SharedPreferencesAsync();
    await p.setBool(_kPaused, paused);
    await p.setBool(_kSms, smsOn);
    await p.setBool(_kGmail, gmailOn);
    await p.setBool(_kAutoAdd, autoAdd);
    await p.setBool(_kDigest, digestOn);
    await p.setInt(_kDigestHour, digestHour);
    await p.setInt(_kDigestMinute, digestMinute);
    await p.setStringList(_kBlocked, blockedSenders);
    await p.setStringList(_kAllowed, allowedSenders);
    await p.setString(_kModel, model);
  }

  AppSettings copyWith({
    bool? paused,
    bool? smsOn,
    bool? gmailOn,
    bool? autoAdd,
    bool? digestOn,
    int? digestHour,
    int? digestMinute,
    List<String>? blockedSenders,
    List<String>? allowedSenders,
    String? model,
  }) => AppSettings(
    paused: paused ?? this.paused,
    smsOn: smsOn ?? this.smsOn,
    gmailOn: gmailOn ?? this.gmailOn,
    autoAdd: autoAdd ?? this.autoAdd,
    digestOn: digestOn ?? this.digestOn,
    digestHour: digestHour ?? this.digestHour,
    digestMinute: digestMinute ?? this.digestMinute,
    blockedSenders: blockedSenders ?? this.blockedSenders,
    allowedSenders: allowedSenders ?? this.allowedSenders,
    model: model ?? this.model,
  );
}

/// "AMAZON, hdfc\nRavi" → ["AMAZON", "hdfc", "Ravi"] (commas or new lines).
List<String> parseSenderList(String text) => [
  for (final s in text.split(RegExp(r'[,\n]')))
    if (s.trim().isNotEmpty) s.trim(),
];
