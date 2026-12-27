/// The app's own Quran text, written with the marks the Complex's Hafs font
/// expects. For text shown in `AppTypography.quran`, and once only.
///
/// The bundled text, and every word the server names, follows Unicode's
/// meaning of the marks; that font follows the Madinah mushaf's. In it the
/// small circle (U+0652) stands over a letter that is not said, so a sukun left
/// as it was read as a silent letter, and the bundled sign for a silent letter
/// (U+06DF) is not in the font at all and came out as a black disc.
///
/// The rules were taken from the two texts side by side, all 82,456 words, and
/// test/mushaf_text_test.dart holds them to it. Text from QuranScriptRepository
/// is already written this way.
String mushaf(String bundled) => bundled.replaceAllMapped(_marks, (m) => _written[m[0]]!);

final _marks = RegExp(_written.keys.join('|'));

/// The longer ones first: a tanween is told by the mark after it.
const _written = {
  // Tanween, open before the letters it runs into...
  '\u064B\u06ED': '\u0657',
  '\u064C\u06ED': '\u065E',
  '\u064D\u06E2': '\u0656',
  // ...and with its small meem, before baa.
  '\u064B\u06E2': '\u064E\u06E2',
  '\u064C\u06E2': '\u064F\u06E2',
  '\u064D\u06ED': '\u0650\u06ED',
  // Sukun, and the sign over a letter that is not said.
  '\u0652': '\u06E1',
  '\u06DF': '\u0652',
  // One word each: 12:11 and 52:37.
  '\u06EB': '\u06EC',
  '\u06E3': '\u06DC',
};
