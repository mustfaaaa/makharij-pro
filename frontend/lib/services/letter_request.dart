/// Which letters a message asks about: "difference between saad and seen",
/// "ص aur س mein farq", "how do I say ض". Empty when it asks about none.
///
/// Letters share their names with surahs (Qaf, Sad) and with ordinary words
/// (ain, noon), so a name counts only beside a word that says a letter is meant,
/// or when two letters are all the message has.
List<String> lettersAskedAbout(String text) {
  final words = text
      .toLowerCase()
      .replaceAll(RegExp("[’‘'`ʿʾً-ْ]"), '')
      .split(RegExp(r'[^a-z\u0621-\u064a\u066e-\u06d3]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.any(_aboutSomethingElse.contains)) return const [];
  final letters = <String>[];
  var others = 0;
  var asks = words.any(_how.contains) && words.any(_saying.contains);
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    // "bari hay", "chhoti hay": one name in two words.
    final big = i > 0 && const {'bari', 'badi', 'big', 'barri'}.contains(words[i - 1]);
    final small = i > 0 && const {'choti', 'chhoti', 'small'}.contains(words[i - 1]);
    final letter = big && _haa.contains(w)
        ? 'ح'
        : small && _haa.contains(w)
            ? 'ه'
            : _isAnd(words, i)
                ? null
                : _written[w] ?? _named[w];
    if (letter != null) {
      if (!letters.contains(letter)) letters.add(letter);
    } else if (_asking.contains(w)) {
      asks = true;
    } else if (!_joining.contains(w)) {
      others++;
    }
  }
  // Two letters are called haa. Beside another letter it is most often the big
  // one that is meant, and the answer shows which was taken.
  if (letters.length == 1 && letters.first != 'ح' && words.any(_haa.contains)) {
    if (words.indexWhere(_haa.contains) < words.indexWhere((w) => _written[w] == letters.first || _named[w] == letters.first)) {
      letters.insert(0, 'ح');
    } else {
      letters.add('ح');
    }
    others--;
  }
  // "haa" with nothing beside it: both, side by side.
  if (letters.isEmpty && asks && words.any(_haa.contains)) return const ['ح', 'ه'];
  if (letters.isEmpty || letters.length > 2) return const [];
  if (asks) return letters;
  return letters.length == 2 && others == 0 ? letters : const [];
}

/// Between two letters a waw is "and": "الفرق بين ق و ك".
bool _isAnd(List<String> words, int i) {
  bool letter(int at) => at >= 0 && at < words.length && (_written[words[at]] ?? _named[words[at]]) != null;
  return words[i] == 'و' && letter(i - 1) && letter(i + 1);
}

const _haa = {'haa', 'ha', 'hay', 'hey'};

/// A letter standing alone, in the shapes Urdu keyboards write too.
const _written = {
  'ب': 'ب', 'ت': 'ت', 'ث': 'ث', 'ج': 'ج', 'ح': 'ح', 'خ': 'خ', 'د': 'د', 'ذ': 'ذ', 'ر': 'ر', 'ز': 'ز', //
  'س': 'س', 'ش': 'ش', 'ص': 'ص', 'ض': 'ض', 'ط': 'ط', 'ظ': 'ظ', 'ع': 'ع', 'غ': 'غ', 'ف': 'ف', 'ق': 'ق',
  'ك': 'ك', 'ک': 'ك', 'ل': 'ل', 'م': 'م', 'ن': 'ن', 'ه': 'ه', 'ہ': 'ه', 'ھ': 'ه', 'ء': 'ء', 'ي': 'ي', 'ی': 'ي',
  'ا': 'ا', 'و': 'و',
};

const _named = {
  'alif': 'ا', 'alef': 'ا', 'baa': 'ب', 'taa': 'ت', 'thaa': 'ث', 'jeem': 'ج', 'jim': 'ج', 'khaa': 'خ', 'daal': 'د', 'dal': 'د', //
  'hhaa': 'ح', 'hha': 'ح', 'dhaal': 'ذ', 'dhal': 'ذ', 'zaal': 'ذ', 'zal': 'ذ', 'raa': 'ر', 'zaay': 'ز', 'zay': 'ز', 'zaa': 'ز',
  'seen': 'س', 'sin': 'س', 'sheen': 'ش', 'shin': 'ش', 'saad': 'ص', 'suad': 'ص', 'swad': 'ص', 'sad': 'ص',
  'daad': 'ض', 'dhaad': 'ض', 'zuad': 'ض', 'zwad': 'ض', 'zaad': 'ض', 'toa': 'ط', 'toay': 'ط', 'tua': 'ط',
  'zoa': 'ظ', 'zoay': 'ظ', 'zua': 'ظ', 'ain': 'ع', 'ayn': 'ع', 'ghain': 'غ', 'ghayn': 'غ', 'faa': 'ف',
  'qaaf': 'ق', 'qaf': 'ق', 'kaaf': 'ك', 'kaf': 'ك', 'laam': 'ل', 'meem': 'م', 'noon': 'ن', 'waw': 'و',
  'wow': 'و', 'hamza': 'ء', 'hamzah': 'ء', 'yaa': 'ي',
};

const _asking = {
  'difference', 'differ', 'differs', 'different', 'differentiate', 'farq', 'farak', 'compare', 'vs', 'versus', //
  'confuse', 'letter', 'letters', 'harf', 'haraf', 'huroof', 'makhraj', 'pronounce', 'فرق', 'حرف', 'مخرج', 'الفرق', 'الحرف', 'المخرج',
};

/// "How do I say", "kaise parhte hain": together they ask for a letter's sound.
const _how = {'how', 'kaise', 'kese', 'kesay', 'kaisay', 'kaisey', 'کیسے', 'كيف'};
const _saying = {
  'say', 'said', 'sound', 'sounds', 'make', 'made', 'pronounced', 'articulate', 'articulated', //
  'parhte', 'parhtay', 'parhta', 'parhna', 'parhen', 'parhein', 'parhun', 'parhoon', 'parhe', 'parhi', 'padhte', 'padhna',
  'padhe', 'padhen', 'bolte', 'boltay', 'bolna', 'bolen', 'bolein', 'bolun', 'bola', 'ada', 'nikalte', 'nikaltay',
  'nikalta', 'nikalti', 'nikalna', 'nikalen', 'nikalein', 'nikale', 'kehte', 'kehna', //
  'پڑھتے', 'پڑھنا', 'پڑھیں', 'پڑھوں', 'بولتے', 'بولنا', 'بولیں', 'ادا', 'نکالتے', 'نکالنا', 'نکلتا', 'نکلتی', 'ننطق', 'أنطق', 'انطق', 'ينطق',
};

/// Rules are named after letters (noon sakin), and so are surahs.
const _aboutSomethingElse = {
  'sakin', 'sakinah', 'sakina', 'saakin', 'tanween', 'tanwin', 'qutni', 'surah', 'surat', 'sura', 'soorah', 'ayah', //
  'ayat', 'ghunnah', 'ikhfa', 'idgham', 'izhar', 'iqlab', 'madd', 'qalqalah', 'shaddah', 'سورة', 'سورہ',
};

const _joining = {'and', 'aur', 'or', 'ya', 'between', 'the', 'of', 'in', 'mein', 'me', 'main', 'ka', 'ki', 'ke', 'اور', 'و', 'میں'};
