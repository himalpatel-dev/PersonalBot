// Decides when two task titles are about the same thing.
// Example: a bank SMS "Pay HDFC card bill Rs 5,344" and the bank's email
// "HDFC Credit Card payment ₹5344 due" should become ONE calendar event.
// (The caller has already checked that the type and time match.)

const _stopWords = {
  'a', 'an', 'the', 'of', 'for', 'your', 'my', 'to', 'on', 'by', 'and', //
  'is', 'at', 'with', 'from', 'in', 'due', 'please', 'rs', 'inr',
  // Words that only repeat the task type. "Pay electricity bill" and
  // "Pay water bill" share "pay" and "bill" but are different bills.
  'pay', 'payment', 'bill', 'meeting', 'appointment', 'call', 'deadline',
  'delivery', 'buy', 'sell', 'reminder', 'today', 'tomorrow',
};

/// Amounts and other long numbers, e.g. "5,344.00" → "5344".
final _number = RegExp(r'\d[\d,]*(\.\d+)?');

Set<String> _amounts(String title) => {
  for (final m in _number.allMatches(title))
    if (m.group(0)!.replaceAll(',', '').split('.').first case final n
        when n.length >= 3)
      n,
};

Set<String> _words(String title) => title
    .toLowerCase()
    .replaceAll('₹', ' ')
    .replaceAll(_number, ' ')
    .split(RegExp(r'[^a-zऀ-૿]+')) // English + Hindi/Gujarati letters
    .where((w) => w.length > 1 && !_stopWords.contains(w))
    .toSet();

/// true if two titles (of the same task type, at about the same time)
/// describe the same task.
bool titlesSimilar(String a, String b) {
  final amountsA = _amounts(a);
  final amountsB = _amounts(b);
  if (amountsA.isNotEmpty && amountsB.isNotEmpty) {
    // Same amount → same bill. Different amounts → different bills.
    return amountsA.intersection(amountsB).isNotEmpty;
  }

  final wordsA = _words(a);
  final wordsB = _words(b);
  if (wordsA.isEmpty || wordsB.isEmpty) {
    // Only generic words ("Pay bill"): same only if written the same.
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    return norm(a).trim() == norm(b).trim();
  }
  final shared = wordsA.intersection(wordsB).length;
  final smaller = wordsA.length < wordsB.length ? wordsA.length : wordsB.length;
  // Most words of the shorter title appear in the longer one.
  return shared >= (smaller <= 2 ? 1 : 2) && shared / smaller >= 0.6;
}
