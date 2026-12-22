import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/data/makharij.dart';
import 'package:frontend/shared/widgets/makhraj/spoken_word.dart';

/// Each sound as its reading, `~` through the nose, `!` qalqalah, ` _` the
/// next word said on, ` |` a break.
List<String> said(String text, {bool quran = false, String? reading}) =>
    [for (final s in spokenSounds(text, quran: quran, reading: reading)) '$s'];

void main() {
  group('letter names', () {
    test('alif is said a-li-f: the mouth opens, the tongue to the gums, the lip to the teeth', () {
      final s = spokenSounds('ا');
      expect(s.map((e) => '$e'), ["'a", 'li', 'f']);
      expect(s.map((e) => e.makhraj), ['aqsal_halq', 'taraf_al_lisan_lam', 'batn_ush_shafah']);
    });
    test('baa holds its madd, with no hamza after it', () {
      final s = spokenSounds('ب');
      expect(s.map((e) => '$e'), ['baa']);
      expect(s.first.beats, 2);
    });
    test('a joined pair is two names with a break', () {
      expect(said('لا'), ['laa', 'm |', "'a", 'li', 'f']);
      expect(said('س  ص'), ['see', 'n |', 'saa', 'd!']);
    });
    test('the opening letters of a surah are said as the Quran says them', () {
      final s = spokenSounds('الٓمٓ', quran: true);
      expect(s.map((e) => '$e'), ["'a", 'li', 'f _', 'laa', 'mmee~', 'm']);
      expect(s[3].beats, 6);
      expect(s[4].beats, 6);
    });
  });

  group('harakaat', () {
    test('zabar, zer, pesh, each apart', () => expect(said('بَ  بِ  بُ'), ['ba |', 'bi |', 'bu']));
    test('tanween says its noon', () => expect(said('أً  إٍ  أٌ'), ["'a", 'n |', "'i", 'n |', "'u", 'n']));
    test('khari harakaat are long', () => expect(said('أٰ  إٖ  أٗ'), ["'aa |", "'ee |", "'oo"]));
    test('huroof-e-madda hold the vowel', () => expect(said('آ  إِي  أُو'), ["'aa |", "'ee |", "'oo"]));
    test('leen: the waw and yaa glide after a zabar', () => expect(said('أَوْ  أَيْ'), ["'a", 'w |', "'a", 'y']));
    test('jazm on a qalqalah letter bounces', () => expect(said('أَبْ'), ["'a", 'b!']));
    test('shaddah doubles the letter', () => expect(said('أَبَّ'), ["'a", 'bba']));
    test('a word', () => expect(said('خَلَقَ'), ['kha', 'la', 'qa']));
    test('a tatweel carries the mark of the letter before it', () => expect(said('كـَلَّا'), ['ka', 'llaa']));
  });

  group('Quran words', () {
    test('al- with a moon letter', () {
      expect(said('ٱلۡحَمۡدُ', quran: true, reading: 'al-hamdu'), ["'a", 'l', 'ha', 'm', 'du']);
    });
    test('al- with a sun letter, a doubled noon held in the nose, read stopping', () {
      expect(said('ٱلنَّاسُ', quran: true, reading: 'an-naas'), ["'a", 'nnaa~', 's']);
    });
    test('stopping on a tanween: qalqalah on the last letter', () {
      expect(said('أَحَدٌ', quran: true, reading: 'ahad'), ["'a", 'ha', 'd!']);
    });
    test('madd: 4 counts before a hamza, 6 before a shaddah', () {
      expect(spokenSounds('جَآءَ', quran: true).first.beats, 4);
      final d = spokenSounds('ٱلضَّآلِّينَ', quran: true, reading: 'ad-daalleen');
      expect(d.map((e) => '$e'), ["'a", 'ddaa', 'llee', 'n']);
      expect(d[1].beats, 6);
    });
    test('ikhfa: the noon hidden, the tongue ready for the next letter', () {
      final s = spokenSounds('مِن شَرِّ', quran: true);
      expect(s.map((e) => '$e'), ['mi', 'n~ _', 'sha', 'rri']);
      expect(s[1].nasal, Nasal.ikhfa);
      expect(s[1].hiddenIn, 'wasat_al_lisan');
    });
    test('iqlab: the noon becomes a meem before baa', () {
      expect(said('لَيُنۢبَذَنَّ', quran: true), ['la', 'yu', 'm~', 'ba', 'dha', 'nna~']);
    });
    test('a whole tanween with a small meem: iqlab on one side, open on the other', () {
      // As the server writes them; the app's own text has an open tanween's own sign.
      List<String> said(String w) => [for (final s in spokenSounds(w, quran: true)) s.letter];
      expect(said('أَحَد\u064c\u06e2 ب').last, 'ب');
      expect(said('سَمِيع\u064c\u06e2 بَ'), contains('م'));
      expect(said('نَار\u064c\u06ed حَ'), isNot(contains('م')));
      expect(said('بِنَار\u064d\u06e2 حَ'), isNot(contains('م')));
      expect(said('بِنَار\u064d\u06ed بَ'), contains('م'));
    });
    test('stopping at the end of an ayah', () {
      List<String> said(String w, bool stopping) => [for (final s in spokenSounds(w, quran: true, stopping: stopping)) s.letter];
      expect(said('حَامِيَةٌ', false), ['ح', 'م', 'ي', 'ت', 'ن']);
      expect(said('حَامِيَةٌ', true), ['ح', 'م', 'ي', 'ه']);
    });
    test('idgham with ghunnah, and a stop on a taa marbuta', () {
      expect(said('عَمَدٖ مُّمَدَّدَةِۭ', quran: true, reading: "'amadim mumaddadah"),
          ["'a", 'ma', 'di', 'mmu~', 'ma', 'dda', 'da', 'h']);
      expect(said('مَالٗا وَعَدَّدَهُۥ', quran: true, reading: "maalaw wa 'addadah"),
          ['maa', 'la', 'wwa~', "'a", 'dda', 'da', 'h']);
    });
    test('idgham without ghunnah into lam', () => expect(said('يَكُن لَّهُۥ', quran: true), ['ya', 'ku', 'lla', 'hoo']));
    test('ikhfa shafawi', () {
      expect(said('تَرۡمِيهِم بِحِجَارَةٖ', quran: true, reading: 'tarmeehim bihijaarah'),
          ['ta', 'r', 'mee', 'hi', 'm~ _', 'bi', 'hi', 'jaa', 'ra', 'h']);
    });
    test('izhar keeps the noon clear', () {
      final s = spokenSounds('نَارٌ حَامِيَةُۢ', quran: true, reading: 'naarun haamiyah');
      expect(s.map((e) => '$e'), ['naa', 'ru', 'n _', 'haa', 'mi', 'ya', 'h']);
      expect(s[2].note, startsWith('Izhar'));
    });
    test("Allah's name holds its madd, and a hamzat al-wasl inside a phrase is silent", () {
      expect(said('قُلۡ هُوَ ٱللَّهُ أَحَدٌ', quran: true, reading: 'qul huwa allaahu ahad'),
          ['qu', 'l _', 'hu', 'wa _', 'llaa', 'hu _', "'a", 'ha', 'd!']);
    });
    test('the bundled mushaf text', () {
      expect(said('ٱلرَّحْمَٰنِ'), ["'a", 'rra', 'h', 'maa', 'ni']);
      expect(said('ٱلْعَٰلَمِينَ'), ["'a", 'l', "'aa", 'la', 'mee', 'na']);
    });
    test('silent letters are kept with the sound they are written by', () {
      final s = spokenSounds('قَالُوا۟');
      expect(s.map((e) => '$e'), ['qaa', 'loo']);
      expect(s.last.text, 'لُوا۟');
    });
    test('every word of the bundled mushaf can be acted out', () {
      // The word sheet opens on any word of the reading page.
      final raw = jsonDecode(File('assets/quran/quran_full.json').readAsStringSync()) as Map<String, dynamic>;
      var words = 0;
      for (final surah in raw['surahs'] as List) {
        for (final ayah in (surah as Map<String, dynamic>)['ayahs'] as List) {
          for (final word in ((ayah as Map<String, dynamic>)['arabicText'] as String).split(' ')) {
            if (word.isEmpty || RegExp(r'^[ۖ-ۭ۞۩]+$').hasMatch(word)) continue;
            words++;
            final s = spokenSounds(word, quran: true);
            expect(s, isNotEmpty, reason: word);
            expect(s.every((e) => makharij.containsKey(e.makhraj)), isTrue, reason: word);
          }
        }
      }
      expect(words, greaterThan(77000));
    });
  });
}
