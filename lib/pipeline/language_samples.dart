// Made-up Hindi / Gujarati / Hinglish messages to check that Gemini finds
// tasks in them. They are deliberately different from the examples inside
// the prompt (kSystemPrompt), so the test shows whether it really learned.

/// One sample message and what TaskBot should find in it.
class LanguageSample {
  const LanguageSample(this.text, this.expected);
  final String text;
  final String expected; // shown next to the result, for comparing
}

const _gujaratiMonths = [
  'જાન્યુઆરી', 'ફેબ્રુઆરી', 'માર્ચ', 'એપ્રિલ', 'મે', 'જૂન', //
  'જુલાઈ', 'ઑગસ્ટ', 'સપ્ટેમ્બર', 'ઑક્ટોબર', 'નવેમ્બર', 'ડિસેમ્બર',
];
const _englishMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// The samples for a test run on [today]. The bill's last date is always
/// 10 days ahead: a fixed date would one day be in the past, and Gemini
/// (rightly) finds no task in a bill whose date has gone.
List<LanguageSample> languageSamples(DateTime today) {
  final due = DateTime(today.year, today.month, today.day + 10);
  return [
    ..._fixedSamples.take(4),
    LanguageSample(
      'તમારું ગેસ બિલ ₹860 છે, છેલ્લી તારીખ '
          '${due.day} ${_gujaratiMonths[due.month - 1]}.',
      'payment ₹860 · ${due.day} ${_englishMonths[due.month - 1]} (all day)',
    ),
    ..._fixedSamples.skip(4),
  ];
}

const _fixedSamples = <LanguageSample>[
  LanguageSample(
    'Aaj aapka daat ka appointment hai. Kripya samay par aaye. '
        '- Dr. Shah Dental Clinic',
    'appointment · today (all day)',
  ),
  LanguageSample(
    'आज शाम 6 बजे डॉ. मेहता के क्लिनिक में आपका चेकअप है।',
    'appointment · today 6:00 PM',
  ),
  LanguageSample(
    'કાલે બપોરે 3 વાગ્યે બેંકમાં KYC માટે ડોક્યુમેન્ટ લઈને આવજો.',
    'deadline/appointment · tomorrow 3:00 PM',
  ),
  LanguageSample(
    'Kal subah 8 baje school bus nahi aayegi, bachchon ko khud chhodna hai.',
    'other · tomorrow 8:00 AM (drop the kids at school)',
  ),
  LanguageSample(
    'Parso mummy ka eye checkup hai, 10 baje hospital le jaana hai.',
    'appointment · day after tomorrow 10:00 AM',
  ),
  LanguageSample(
    'Aapka parcel aaj deliver hoga. Delivery boy aapko call karega.',
    'delivery · today (all day)',
  ),
  LanguageSample(
    'Ravivare savare 7 vagye society ma blood donation camp che, jarur aavjo.',
    'other · next Sunday 7:00 AM (medium is fine)',
  ),
  LanguageSample(
    'Diwali dhamaka! Aaj hi kharido, 70% tak chhoot. Offer kal khatam.',
    'NO task (advertisement)',
  ),
  LanguageSample(
    'Kem cho? Badha majama? Ghare badha ne yaad aapjo.',
    'NO task (just a greeting)',
  ),
];
