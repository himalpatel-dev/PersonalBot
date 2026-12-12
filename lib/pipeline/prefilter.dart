// Free checks that run on the phone BEFORE anything is sent to the AI.
// The ignore / always-check sender lists come from the Settings screen.

const _otpWord =
    r'(otp|one[- ]time (password|passcode|pin)|verification code|'
    r'security code|login code|auth(entication)? code|passcode)';

// A real OTP message puts the code right next to the OTP words.
// Bank alerts that only say "never share your OTP" must NOT match.
final _otpPatterns = [
  // "verification code 5521", "OTP: 482913"
  RegExp('\\b$_otpWord\\W{0,3}\\d{4,8}\\b', caseSensitive: false),
  // "Your OTP for login is 482913", "OTP for INR 500 at Amazon is 482913"
  RegExp(
    '\\b$_otpWord\\b.{0,60}?(\\bis\\b|:)\\s*\\d{4,8}\\b',
    caseSensitive: false,
  ),
  // "482913 is your OTP", "G-123456 is your Google verification code"
  RegExp(
    '\\b\\d{4,8}\\b\\s+is\\s+(your|the)\\s+(\\w+\\s+){0,3}$_otpWord',
    caseSensitive: false,
  ),
];

// India (TRAI rule): a business SMS sender name ends with its message type.
// -P = promotional (ads/offers), -S = service, -T = transactional, -G = govt.
// Ads can't legally carry bills or OTPs, so -P senders are safe to skip.
final _promoSender = RegExp(r'-P$', caseSensitive: false);

/// The reason given for OTP messages (their text is hidden in the log).
const kOtpReason = 'OTP / verification code';

/// Returns why a message should be skipped, or null if it may go to the AI.
/// OTP / verification-code messages never leave the phone, even from a
/// sender on the [allowed] list.
/// [blocked]: senders you chose to ignore. [allowed]: senders to check even
/// when they look like ads (-P).
String? skipReason(
  String body, {
  String? subject,
  String? from,
  String? source,
  List<String> blocked = const [],
  List<String> allowed = const [],
}) {
  final text = '${subject ?? ''}\n$body';
  if (text.trim().isEmpty) return 'empty message';
  if (_otpPatterns.any((p) => p.hasMatch(text))) return kOtpReason;
  if (senderMatches(from, blocked)) return 'sender is on your ignore list';
  if (source == 'sms' &&
      from != null &&
      _promoSender.hasMatch(from.trim()) &&
      !senderMatches(from, allowed)) {
    return 'promotional SMS (sender ends in -P)';
  }
  return null;
}

/// true if [from] contains any of [patterns] (ignoring upper/lower case).
/// "hdfc" matches "JD-HDFCBK-S" and "HDFC Bank, alerts@hdfcbank.net".
bool senderMatches(String? from, List<String> patterns) {
  if (from == null) return false;
  final f = from.toLowerCase();
  return patterns.any(
    (p) => p.trim().isNotEmpty && f.contains(p.trim().toLowerCase()),
  );
}
