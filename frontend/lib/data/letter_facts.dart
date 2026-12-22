import 'makharij.dart';

/// Letters said heavy, with the back of the tongue raised (tafkheem). Raa is
/// heavy or light by its vowel, and is not counted here.
const heavyLetters = 'خصضغطقظ';

/// Letters whose breath runs on (hams).
const breathyLetters = 'فحثهشخصسكت';

/// The letters whose sound whistles (safeer).
const whistlingLetters = 'صزس';

/// How each letter is called, as the Qaida's readings write it.
const letterNames = <String, String>{
  'ا': 'Alif', 'ب': 'Baa', 'ت': 'Taa', 'ث': 'Thaa', 'ج': 'Jeem', 'ح': 'Haa (big)', 'خ': 'Khaa', 'د': 'Daal',
  'ذ': 'Dhaal', 'ر': 'Raa', 'ز': 'Zaay', 'س': 'Seen', 'ش': 'Sheen', 'ص': 'Saad', 'ض': 'Daad', 'ط': 'Taa (heavy)',
  'ظ': 'Zaa (heavy)', 'ع': 'Ain', 'غ': 'Ghain', 'ف': 'Faa', 'ق': 'Qaaf', 'ك': 'Kaaf', 'ل': 'Laam', 'م': 'Meem',
  'ن': 'Noon', 'و': 'Waw', 'ه': 'Haa (small)', 'ء': 'Hamzah', 'ي': 'Yaa', //
};

/// Where in the Qaida each letter's own items are: "mufradaat-saad",
/// "harakaat-saad" ...
const letterIds = <String, String>{
  'ا': 'alif', 'ب': 'baa', 'ت': 'taa', 'ث': 'thaa', 'ج': 'jeem', 'ح': 'hhaa', 'خ': 'khaa', 'د': 'daal',
  'ذ': 'dhaal', 'ر': 'raa', 'ز': 'zaay', 'س': 'seen', 'ش': 'sheen', 'ص': 'saad', 'ض': 'daad', 'ط': 'ttaa',
  'ظ': 'zzaa', 'ع': 'ain', 'غ': 'ghain', 'ف': 'faa', 'ق': 'qaaf', 'ك': 'kaaf', 'ل': 'laam', 'م': 'meem',
  'ن': 'noon', 'و': 'waw', 'ه': 'haa', 'ء': 'hamzah', 'ي': 'yaa', //
};

/// The letter's makhraj, by the letters each makhraj lists.
Makhraj makhrajOfLetter(String letter) => letter == 'ا'
    ? makharij['jawf']!
    : makharij.values.firstWhere((m) => m.id != 'jawf' && m.letters.split(' ').contains(letter));

/// Pairs that are often said alike, the harder one first.
const similarLetters = <(String, String)>[
  ('ص', 'س'), ('ط', 'ت'), ('ق', 'ك'), ('ح', 'ه'), ('ع', 'ء'), ('ض', 'د'), //
  ('ظ', 'ز'), ('ذ', 'ز'), ('ث', 'س'), ('ظ', 'ذ'), ('خ', 'ح'), ('ض', 'ظ'),
];

/// One thing in which two letters differ or are alike.
class LetterContrast {
  final String about;
  final String first;
  final String second;
  const LetterContrast(this.about, this.first, this.second);
  bool get same => first == second;
}

/// What tells [a] from [b], from their makhraj and their lasting qualities.
/// Where they are said comes first, even when it is the same place.
List<LetterContrast> contrastOf(String a, String b) {
  String weight(String l) => heavyLetters.contains(l) ? 'Heavy: the back of the tongue rises' : 'Light: the back of the tongue stays low';
  String breath(String l) => breathyLetters.contains(l) ? 'Breath runs on' : 'Breath is held back';
  String whistle(String l) => whistlingLetters.contains(l) ? 'Whistles' : 'No whistle';
  return [
    LetterContrast('Where', makhrajOfLetter(a).name, makhrajOfLetter(b).name),
    for (final c in [
      LetterContrast('Weight', weight(a), weight(b)),
      LetterContrast('Breath', breath(a), breath(b)),
      LetterContrast('Sound', whistle(a), whistle(b)),
    ])
      if (!c.same) c,
  ];
}

/// The difference in a sentence, for the chat.
String contrastInWords(String a, String b) {
  final parts = contrastOf(a, b);
  final where = parts.first;
  final place = where.same
      ? '$a and $b come from the same place: ${_small(where.first)}.'
      : '$a: ${_small(where.first)}. $b: ${_small(where.second)}.';
  final rest = [
    for (final c in parts.skip(1))
      switch (c.about) {
        'Weight' => heavyLetters.contains(a)
            ? '$a is heavy, the back of the tongue raised; $b is light.'
            : '$b is heavy, the back of the tongue raised; $a is light.',
        'Breath' => breathyLetters.contains(a) ? 'The breath runs on in $a and is held back in $b.' : 'The breath runs on in $b and is held back in $a.',
        _ => whistlingLetters.contains(a) ? '$a whistles and $b does not.' : '$b whistles and $a does not.',
      },
  ];
  return [place, ...rest].join(' ');
}

/// Where one letter is made and how, in a sentence or two.
String letterInWords(String letter) => [
      '$letter (${letterNames[letter]}): ${_small(makhrajOfLetter(letter).name)}.',
      if (heavyLetters.contains(letter))
        'It is heavy: the back of the tongue rises.'
      else if (letter != 'ر' && letter != 'ا')
        'It is light: the back of the tongue stays low.',
      if (breathyLetters.contains(letter)) 'The breath runs on in it.',
      if (whistlingLetters.contains(letter)) 'It whistles.',
    ].join(' ');

String _small(String s) => s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);
