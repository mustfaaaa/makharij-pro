import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/shared/ui/mushaf_text.dart';

/// `mushaf` against the Quran's text in the Hafs font's own marks, word by
/// word. What may still differ is how a word is spelt out, not its marks: waqf
/// signs written as words of their own, a final yaa with or without dots in
/// the code, a hamza before its alif.
String _bare(String s) => s
    .replaceAll(RegExp('[\u06D6-\u06DB\u06E9\u06E4\u0640 ]'), '')
    .replaceAll('\u0649', '\u064A')
    .replaceAll('\u06E7', '\u06E6')
    .replaceAll('\u0621\u064E\u0627', '\u0623\u0653')
    .replaceAll('\u0626', '\u064A\u0655');

/// Spelt another way in the other text, or carrying its small seen of a pause
/// where the bundled text has none. Their marks are right.
const _otherSpelling = {
  '2:72', '12:39', '12:41', '17:7', '18:1', '36:52', '37:130', '56:23', '69:28', '75:27', '83:14', '95:1', '97:1',
};

void main() {
  final bundled = (jsonDecode(File('assets/quran/quran_full.json').readAsStringSync()) as Map)['surahs'] as List;
  final hafs = (jsonDecode(File('assets/quran/quran_scripts.json').readAsStringSync()) as Map)['surahs'] as List;

  test("every word of the Quran gets the Hafs font's own marks", () {
    var words = 0;
    final wrong = <String>[];
    final other = <String>{};
    for (var s = 0; s < bundled.length; s++) {
      final ayahs = (bundled[s] as Map)['ayahs'] as List;
      for (var a = 0; a < ayahs.length; a++) {
        final mine = ((ayahs[a] as Map)['arabicText'] as String).split(' ');
        final theirs = (((hafs[s] as List)[a] as Map)['u'] as String).split('|');
        expect(mine.length, theirs.length, reason: '${s + 1}:${a + 1}');
        for (var w = 0; w < mine.length; w++) {
          // Empty: a waqf sign of its own, or a word the script joins.
          if (theirs[w].isEmpty) continue;
          words++;
          if (_bare(mushaf(mine[w])) == _bare(theirs[w])) continue;
          final at = '${s + 1}:${a + 1}';
          if (!_otherSpelling.contains(at) || !other.add(at)) wrong.add('$at ${mine[w]} ${theirs[w]}');
        }
      }
    }
    expect(words, greaterThan(77000));
    expect(wrong, isEmpty, reason: '${wrong.length}: ${wrong.take(12).join(' / ')}');
  });

  test('no sign is left that the font draws as a black disc', () {
    final missing = RegExp('[\u06DF\u06E3\u06EB]');
    for (final surah in bundled) {
      for (final ayah in (surah as Map)['ayahs'] as List) {
        final text = (ayah as Map)['arabicText'] as String;
        expect(missing.hasMatch(mushaf(text)), isFalse, reason: text);
      }
    }
  });

  test('a sukun is not the sign of a silent letter', () {
    expect(mushaf('\u0648\u064E\u0647\u064F\u0645\u0652'), '\u0648\u064E\u0647\u064F\u0645\u06E1');
    expect(mushaf('\u0642\u064E\u0627\u0644\u064F\u0648\u0627\u06DF'), '\u0642\u064E\u0627\u0644\u064F\u0648\u0627\u0652');
  });
}
