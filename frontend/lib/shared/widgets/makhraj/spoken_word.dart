/// Written Arabic turned into the sounds it is said with, one after another,
/// for the makhraj diagram to act out: each letter where it is made, the
/// vowel after it, how long it is held, and the Tajweed that joins it to the
/// next.
///
/// This is a teaching model of the text, not a reading of any recording. It
/// follows the rules a Qaida teaches -- harakaat, madd, shaddah, sukoon,
/// tanween, the noon and meem rules, qalqalah, the silent lam -- and is meant
/// to be right for the Qaida's items and ordinary Quran words, not to settle
/// every case a Qari would.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

enum Vowel { a, i, u }

/// How a sound goes through the nose.
enum Nasal { none, ghunnah, ikhfa }

@immutable
class Sound {
  /// What is written for it: the letter with its marks, with any madd letter
  /// after it and any silent letter it carries.
  final String text;

  /// The letter as said: ء for أ إ ؤ ئ, ت for ة, م for a noon turned to meem.
  final String letter;

  /// Its makhraj id, from `makharij`.
  final String makhraj;

  /// The vowel after it; null for sukoon.
  final Vowel? vowel;

  /// How long the vowel is held, in counts: 1 for a short vowel.
  final int beats;

  /// Shaddah: the letter is held, as if said twice.
  final bool doubled;
  final Nasal nasal;

  /// For an ikhfa, the makhraj of the letter the noon is hidden in.
  final String? hiddenIn;
  final bool qalqalah;

  /// After it: 0, the next sound is in the same word; 1, the next word, said
  /// on without a break; 2, a break before the next sound.
  final int gapAfter;

  /// The noon of a tanween, which is said but not written as a letter.
  final bool unwritten;

  /// The Tajweed at work here, in one line, when there is any.
  final String? note;

  const Sound({
    required this.text,
    required this.letter,
    required this.makhraj,
    this.vowel,
    this.beats = 1,
    this.doubled = false,
    this.nasal = Nasal.none,
    this.hiddenIn,
    this.qalqalah = false,
    this.gapAfter = 0,
    this.unwritten = false,
    this.note,
  });

  /// How it sounds in plain Latin letters, as the Qaida's readings write it.
  /// [first]: an opening hamza is not written.
  String reading({bool first = false}) {
    var c = _latin[letter] ?? '';
    if (first && letter == 'ء') c = '';
    final cons = doubled ? '$c$c' : c;
    final v = vowel;
    if (v == null) return cons;
    final long = beats > 1;
    return cons +
        switch (v) {
          Vowel.a => long ? 'aa' : 'a',
          Vowel.i => long ? 'ee' : 'i',
          Vowel.u => long ? 'oo' : 'u',
        };
  }

  @override
  String toString() => '${reading()}${nasal != Nasal.none ? '~' : ''}${qalqalah ? '!' : ''}'
      '${gapAfter == 2 ? ' |' : gapAfter == 1 ? ' _' : ''}';
}

/// The sounds [text] is said with, in order.
///
/// [quran]: the text is from the mushaf, in the King Fahd Complex's encoding,
/// where three marks the Qaida uses for its long vowels stand for the open
/// tanween instead. [reading], when given, is the item's Latin reading: when
/// it ends on a consonant where the text ends on a vowel, the text is read
/// stopping (waqf) -- ahad for أَحَدٌ, an-naas for ٱلنَّاسُ. So it is with [stopping].
///
/// A text with no vowel marks at all is a row of letters said by their names:
/// ا is alif, لا is laam alif, الٓمٓ is alif laam meem.
List<Sound> spokenSounds(String text, {bool quran = false, String? reading, bool stopping = false}) {
  final cs = _clusters(text);
  if (cs.isEmpty) return const [];
  if (!cs.any((c) => c.marks.any(_vowelMarks.contains))) {
    final names = <String>[];
    for (final c in cs) {
      final name = c.isSpace ? null : (quran ? _quranNames[c.base] : null) ?? _letterNames[c.base];
      if (name != null) names.add(name);
    }
    if (names.isEmpty) return const [];
    return spokenSounds(names.join(quran ? ' ' : '  '));
  }

  final out = <_Draft>[];
  var pending = '';
  for (var i = 0; i < cs.length; i++) {
    final c = cs[i];
    if (c.isSpace) {
      if (out.isNotEmpty) out.last.gapAfter = math.max(out.last.gapAfter, c.spaces >= 2 ? 2 : 1);
      continue;
    }
    final m = c.marks;
    final last = out.isEmpty ? null : out.last;
    final sameWord = last != null && last.gapAfter == 0;
    final startsWord = i == 0 || cs[i - 1].isSpace;

    // A letter written but not said: it goes with the sound before it, or,
    // opening a word, with the sound after.
    void silent() {
      if (last != null && !startsWord && pending.isEmpty) {
        last.text += c.raw;
      } else {
        pending += c.raw;
      }
    }

    if (m.contains(_roundZero) || m.contains(_rectZero)) {
      silent();
      continue;
    }

    Vowel? vowel = m.contains(_fatha)
        ? Vowel.a
        : m.contains(_kasra)
            ? Vowel.i
            : m.contains(_damma)
                ? Vowel.u
                : null;
    Vowel? tanween = m.contains(_fathatan)
        ? Vowel.a
        : m.contains(_kasratan)
            ? Vowel.i
            : m.contains(_dammatan)
                ? Vowel.u
                : null;
    if (quran) {
      tanween ??= m.contains(_openFathatan)
          ? Vowel.a
          : m.contains(_openKasratan)
              ? Vowel.i
              : m.contains(_openDammatan)
                  ? Vowel.u
                  : null;
    }
    final sukoon = m.contains(_sukun) || m.contains(_sukunHigh);
    final shadda = m.contains(_shadda);
    final maddah = m.contains(_maddah);
    // Beside a whole tanween, the Uthmani text the server writes puts this sign
    // on the tanween's own side for a noon turned to meem, and on the other side
    // for an open tanween (idgham, ikhfa).
    final smallMeem = switch (tanween) {
      null => m.contains(_smallMeem) || m.contains(_smallLowMeem),
      Vowel.i => m.contains(_smallLowMeem) || (m.contains(_openKasratan) && m.contains(_smallMeem)),
      _ => m.contains(_smallMeem),
    };
    // One haraka with a small meem is the mushaf's tanween turned to meem.
    if (smallMeem && tanween == null && vowel != null && c.base != 'ن') tanween = vowel;
    final bare = vowel == null && tanween == null && !sukoon && !shadda && !(!quran && (m.contains(_openKasratan) || m.contains(_openFathatan)));

    final base = c.base;
    // ── madd letters: they hold the vowel before them ──
    if ((base == 'ا' || base == 'ى') && bare && !m.contains(_hamzaAbove)) {
      if (last != null && sameWord && last.vowel == Vowel.a && !last.tanween && pending.isEmpty) {
        last.beats = math.max(last.beats, _maddBeats(maddah, cs, i));
        last.text += c.raw;
      } else {
        silent();
      }
      continue;
    }
    if (base == 'و' && bare && last != null && sameWord && last.vowel == Vowel.u && !last.tanween && pending.isEmpty) {
      last.beats = math.max(last.beats, _maddBeats(maddah, cs, i));
      last.text += c.raw;
      continue;
    }
    if (base == 'ي' && bare && last != null && sameWord && last.vowel == Vowel.i && !last.tanween && pending.isEmpty) {
      last.beats = math.max(last.beats, _maddBeats(maddah, cs, i));
      last.text += c.raw;
      continue;
    }

    // ── hamzat al-wasl: said only when the text opens with it ──
    if (base == 'ٱ') {
      if (out.isEmpty) {
        out.add(_Draft(pending + c.raw, 'ء', vowel: _waslaVowel(cs, i)));
        pending = '';
      } else {
        pending += c.raw;
      }
      continue;
    }

    // ── the lam of al- before a sun letter, which takes its place ──
    if (base == 'ل' && bare && _next(cs, i)?.marks.contains(_shadda) == true) {
      silent();
      continue;
    }

    if (base == 'آ') {
      // After a zabar in the same word it is a madd alif with its maddah
      // sign; opening a word, a hamza said long.
      if (last != null && sameWord && last.vowel == Vowel.a && !last.tanween && pending.isEmpty) {
        last.beats = math.max(last.beats, _maddBeats(true, cs, i));
        last.text += c.raw;
        continue;
      }
      out.add(_Draft(pending + c.raw, 'ء', vowel: Vowel.a, beats: _maddBeats(true, cs, i) == 6 ? 6 : 2));
      pending = '';
      continue;
    }

    var letter = m.contains(_hamzaAbove) || m.contains(_hamzaBelow) ? 'ء' : (_said[base] ?? base);
    if (base == 'ة' && vowel == null && tanween == null) letter = 'ه';
    final makhraj = _makhrajOf[letter];
    if (makhraj == null) {
      silent();
      continue;
    }

    var beats = 1;
    var silah = false;
    if (!quran && m.contains(_openKasratan)) {
      vowel = Vowel.i;
      beats = 2;
    }
    if (!quran && m.contains(_openFathatan)) {
      vowel = Vowel.u;
      beats = 2;
    }
    if (m.contains(_dagger)) {
      vowel ??= Vowel.a;
      if (vowel == Vowel.a) beats = 2;
    }
    if (m.contains(_smallWaw)) {
      vowel ??= Vowel.u;
      beats = 2;
      silah = true;
    }
    if (m.contains(_smallYa)) {
      vowel ??= Vowel.i;
      beats = 2;
      silah = true;
    }
    if (tanween != null) vowel = tanween;
    if (vowel == null && !sukoon && !shadda) {
      if (base == 'إ') vowel = Vowel.i;
      if (base == 'أ' || base == 'ؤ' || base == 'ئ') vowel = Vowel.a;
    }
    // The madd of Allah's name is not written in the mushaf.
    if (letter == 'ل' && shadda && vowel == Vowel.a && i > 0 && cs[i - 1].base == 'ل' && cs[i - 1].marks.isEmpty) {
      final n = _next(cs, i);
      if (n != null && n.base == 'ه' && (n.marks.contains(_kasra) || n.marks.contains(_damma) || n.marks.contains(_fatha))) {
        beats = 2;
      }
    }

    out.add(_Draft(
      pending + c.raw,
      letter,
      vowel: vowel,
      beats: beats,
      doubled: shadda,
      tanween: tanween != null,
      tanweenVowel: tanween,
      silah: silah,
      fromTaMarbuta: base == 'ة',
      iqlab: smallMeem,
    ));
    pending = '';
    if (tanween != null) {
      out.add(_Draft('ن', 'ن', fromTanween: true, iqlab: smallMeem));
    }
  }
  if (pending.isNotEmpty && out.isNotEmpty) out.last.text += pending;
  if (out.isEmpty) return const [];

  if (stopping || (reading != null && _readsStopping(out, reading))) _waqf(out);
  _tajweed(out);

  return [
    for (final d in out)
      if (!d.dropped)
        Sound(
          text: d.text,
          letter: d.letter,
          makhraj: _makhrajOf[d.letter]!,
          vowel: d.vowel,
          beats: d.vowel == null ? 1 : d.beats,
          doubled: d.doubled,
          nasal: d.nasal,
          hiddenIn: d.hiddenIn,
          qalqalah: d.qalqalah,
          gapAfter: d.gapAfter,
          unwritten: d.fromTanween,
          note: d.note,
        ),
  ];
}

/// Whether [reading] stops at the end of [out].
bool _readsStopping(List<_Draft> out, String reading) {
  // An apostrophe is a consonant here: ع or ء, as in joo'.
  final r = reading.trim().toLowerCase().replaceAll(RegExp(r"[^a-z']"), '');
  if (r.isEmpty || 'aeiou'.contains(r[r.length - 1])) return false;
  // The tanween lesson reads its noon: an in un.
  return !(out.last.fromTanween && r.endsWith('n'));
}

/// The end of [out], said stopping.
void _waqf(List<_Draft> out) {
  var last = out.last;
  if (last.fromTanween) {
    out.removeLast();
    last = out.last;
    // A tanween fath is stopped on as a madd: ahadaa.
    if (last.tanweenVowel == Vowel.a && !last.fromTaMarbuta) {
      last.vowel = Vowel.a;
      last.beats = 2;
      last.tanween = false;
      return;
    }
    last.vowel = null;
    last.tanween = false;
  } else if (last.vowel != null && (last.beats == 1 || last.silah)) {
    last.vowel = null;
    last.beats = 1;
  }
  if (last.fromTaMarbuta) last.letter = 'ه';
}

/// The rules that join a sound to the next: the noon and meem sakin, the
/// ghunnah of a doubled noon or meem, qalqalah, and the madd.
void _tajweed(List<_Draft> out) {
  for (var i = 0; i < out.length; i++) {
    final d = out[i];
    if (d.dropped || d.vowel != null || d.doubled) continue;
    final n = i + 1 < out.length ? out[i + 1] : null;
    if (n == null || d.gapAfter >= 2) continue;
    final acrossWords = d.gapAfter == 1 || d.fromTanween;
    final whose = d.fromTanween ? 'The tanween\'s noon' : 'The noon';
    if (d.letter == 'ن') {
      if (d.iqlab || n.letter == 'ب') {
        d.letter = 'م';
        d.nasal = Nasal.ghunnah;
        d.note = 'Iqlab: $whose turns to meem; the lips close, the sound in the nose.';
      } else if (_throat.contains(n.letter)) {
        d.note = 'Izhar: $whose is said clearly, with no ghunnah.';
      } else if (acrossWords && 'ينمو'.contains(n.letter)) {
        d.dropped = true;
        n.doubled = true;
        n.nasal = Nasal.ghunnah;
        n.note = 'Idgham: $whose merges into ${n.letter}, held in the nose.';
      } else if (acrossWords && 'لر'.contains(n.letter)) {
        d.dropped = true;
        n.doubled = true;
        n.note = 'Idgham: $whose merges into ${n.letter}, with no ghunnah.';
      } else if (_ikhfa.contains(n.letter)) {
        d.nasal = Nasal.ikhfa;
        d.hiddenIn = _makhrajOf[n.letter];
        d.note = 'Ikhfa: $whose is hidden in the nose; the tongue gets ready for ${n.letter}.';
      }
    } else if (d.letter == 'م') {
      if (n.letter == 'ب') {
        d.nasal = Nasal.ghunnah;
        d.note = 'Ikhfa shafawi: the lips close on the meem, the sound in the nose.';
      } else if (n.letter == 'م') {
        d.dropped = true;
        n.doubled = true;
        n.nasal = Nasal.ghunnah;
        n.note = 'Idgham: the meem merges into the next meem, held in the nose.';
      }
    }
  }
  for (final d in out) {
    if (d.dropped) continue;
    if ((d.letter == 'ن' || d.letter == 'م') && d.doubled && d.nasal == Nasal.none) {
      d.nasal = Nasal.ghunnah;
      d.note ??= 'Ghunnah: the doubled ${d.letter} is held two counts in the nose.';
    }
    if (d.vowel == null && !d.doubled && _qalqalah.contains(d.letter)) {
      d.qalqalah = true;
      d.note ??= 'Qalqalah: ${d.letter} with sukoon is let go with a small bounce.';
    }
    if (d.vowel != null && d.beats >= 2) {
      d.note ??= 'Madd: the vowel is held ${d.beats} counts.';
    }
  }
}

class _Draft {
  String text;
  String letter;
  Vowel? vowel;
  int beats;
  bool doubled;
  bool tanween;
  final Vowel? tanweenVowel;
  final bool silah;
  final bool fromTaMarbuta;
  final bool fromTanween;
  final bool iqlab;
  int gapAfter = 0;
  bool dropped = false;
  Nasal nasal = Nasal.none;
  String? hiddenIn;
  bool qalqalah = false;
  String? note;

  _Draft(
    this.text,
    this.letter, {
    this.vowel,
    this.beats = 1,
    this.doubled = false,
    this.tanween = false,
    this.tanweenVowel,
    this.silah = false,
    this.fromTaMarbuta = false,
    this.fromTanween = false,
    this.iqlab = false,
  });
}

class _Cluster {
  final String base;
  final Set<int> marks = {};
  String raw;
  int spaces = 0;
  _Cluster(this.base) : raw = base;
  bool get isSpace => base == ' ';
}

/// [text] cut into letters, each with the marks written on it, and runs of spaces.
List<_Cluster> _clusters(String text) {
  final out = <_Cluster>[];
  for (final r in text.runes) {
    if (r == 0x20 || r == 0xA0 || r == 0x09 || r == 0x0A) {
      if (out.isEmpty) continue;
      if (out.last.isSpace) {
        out.last.spaces++;
      } else {
        out.add(_Cluster(' ')..spaces = 1);
      }
      continue;
    }
    final ch = String.fromCharCode(r);
    if (_ignored(r)) continue;
    if (_isMark(r)) {
      if (out.isEmpty || out.last.isSpace) continue;
      out.last.marks.add(r);
      out.last.raw += ch;
      continue;
    }
    if (r == 0x0640) {
      // A tatweel only stretches the letter before it -- unless it carries a hamza.
      out.add(_Cluster('ـ'));
      continue;
    }
    out.add(_Cluster(ch));
  }
  // Fold each tatweel into the letter before it, or make it the hamza it carries.
  final folded = <_Cluster>[];
  for (final c in out) {
    if (c.base == 'ـ') {
      if (c.marks.contains(_hamzaAbove) || c.marks.contains(_hamzaBelow)) {
        folded.add(_Cluster('ء')
          ..marks.addAll(c.marks)
          ..raw = c.raw);
      } else if (folded.isNotEmpty && !folded.last.isSpace) {
        folded.last.marks.addAll(c.marks);
        folded.last.raw += c.raw;
      }
      continue;
    }
    folded.add(c);
  }
  while (folded.isNotEmpty && folded.last.isSpace) {
    folded.removeLast();
  }
  return folded;
}

bool _isMark(int r) =>
    (r >= 0x064B && r <= 0x065F) || r == 0x0670 || (r >= 0x06D6 && r <= 0x06ED && r != 0x06DE && r != 0x06E9) || (r >= 0x08F0 && r <= 0x08F2);

/// Signs of the mushaf that are not part of any letter's sound.
bool _ignored(int r) => r == 0x06DE || r == 0x06E9 || r == 0x200C || r == 0x200D || r == 0x200F || r == 0x200E;

_Cluster? _next(List<_Cluster> cs, int i) {
  for (var j = i + 1; j < cs.length; j++) {
    if (!cs[j].isSpace) return cs[j];
  }
  return null;
}

/// A madd letter's counts: 2, or with a maddah sign 4 -- 6 when a sukoon or
/// shaddah follows (madd lazim).
int _maddBeats(bool maddah, List<_Cluster> cs, int i) {
  if (!maddah) return 2;
  final n = _next(cs, i);
  if (n != null && (n.marks.contains(_shadda) || n.marks.contains(_sukun) || n.marks.contains(_sukunHigh))) return 6;
  return 4;
}

/// The vowel an opening hamzat al-wasl is said with: a before the lam of al-,
/// u when the third letter has a damma, otherwise i.
Vowel _waslaVowel(List<_Cluster> cs, int i) {
  final second = _next(cs, i);
  if (second == null || second.base == 'ل') return Vowel.a;
  final j = cs.indexOf(second);
  final third = _next(cs, j);
  return third != null && third.marks.contains(_damma) ? Vowel.u : Vowel.i;
}

const int _fathatan = 0x064B, _dammatan = 0x064C, _kasratan = 0x064D;
const int _fatha = 0x064E, _damma = 0x064F, _kasra = 0x0650, _shadda = 0x0651, _sukun = 0x0652;
const int _maddah = 0x0653, _hamzaAbove = 0x0654, _hamzaBelow = 0x0655;

/// In the Qaida, the standing zer and the inverted pesh (long ee, oo); in the
/// mushaf's King Fahd encoding, the open tanween.
const int _openKasratan = 0x0656, _openFathatan = 0x0657, _openDammatan = 0x065E;
const int _dagger = 0x0670;
const int _roundZero = 0x06DF, _rectZero = 0x06E0, _sukunHigh = 0x06E1;
const int _smallMeem = 0x06E2, _smallWaw = 0x06E5, _smallYa = 0x06E6, _smallLowMeem = 0x06ED;

const Set<int> _vowelMarks = {
  _fathatan, _dammatan, _kasratan, _fatha, _damma, _kasra, _shadda, _sukun, //
  _openKasratan, _openFathatan, _openDammatan, _dagger, _sukunHigh,
};

/// Seats and spellings that are said as another letter.
const Map<String, String> _said = {
  'أ': 'ء', 'إ': 'ء', 'ؤ': 'ء', 'ئ': 'ء', 'ة': 'ت', 'ى': 'ي', 'ٲ': 'ء', 'ٳ': 'ء',
};

/// Each letter's makhraj, by the ids in `makharij`.
const Map<String, String> _makhrajOf = {
  'ء': 'aqsal_halq', 'ه': 'aqsal_halq',
  'ع': 'wasat_al_halq', 'ح': 'wasat_al_halq',
  'غ': 'adnal_halq', 'خ': 'adnal_halq',
  'ق': 'aqsal_lisan_qaf', 'ك': 'aqsal_lisan_kaf',
  'ج': 'wasat_al_lisan', 'ش': 'wasat_al_lisan', 'ي': 'wasat_al_lisan',
  'ض': 'janib_al_lisan',
  'ل': 'taraf_al_lisan_lam', 'ن': 'taraf_al_lisan_noon', 'ر': 'taraf_al_lisan_reh',
  'ط': 'taraf_al_lisan_tdt', 'د': 'taraf_al_lisan_tdt', 'ت': 'taraf_al_lisan_tdt',
  'ص': 'taraf_al_lisan_szs', 'ز': 'taraf_al_lisan_szs', 'س': 'taraf_al_lisan_szs',
  'ظ': 'taraf_al_lisan_thdhz', 'ذ': 'taraf_al_lisan_thdhz', 'ث': 'taraf_al_lisan_thdhz',
  'ف': 'batn_ush_shafah',
  'ب': 'ash_shafatain', 'م': 'ash_shafatain', 'و': 'ash_shafatain',
};

const String _throat = 'ءهعحغخ';
const String _ikhfa = 'صذثكجشقسدطزفتضظ';
const String _qalqalah = 'قطبجد';

const Map<String, String> _latin = {
  'ء': "'", 'ب': 'b', 'ت': 't', 'ث': 'th', 'ج': 'j', 'ح': 'h', 'خ': 'kh', 'د': 'd', 'ذ': 'dh',
  'ر': 'r', 'ز': 'z', 'س': 's', 'ش': 'sh', 'ص': 's', 'ض': 'd', 'ط': 't', 'ظ': 'z', 'ع': "'",
  'غ': 'gh', 'ف': 'f', 'ق': 'q', 'ك': 'k', 'ل': 'l', 'م': 'm', 'ن': 'n', 'ه': 'h', 'و': 'w', 'ي': 'y',
};

/// The letters' names, as the Qaida's first lesson says them: baa and taa, with
/// no hamza after them, the same as its `nameAr` and the server's check.
const Map<String, String> _letterNames = {
  'ا': 'أَلِف', 'ب': 'بَا', 'ت': 'تَا', 'ث': 'ثَا', 'ج': 'جِيم', 'ح': 'حَا', 'خ': 'خَا', 'د': 'دَال',
  'ذ': 'ذَال', 'ر': 'رَا', 'ز': 'زَا', 'س': 'سِين', 'ش': 'شِين', 'ص': 'صَاد', 'ض': 'ضَاد', 'ط': 'طَا',
  'ظ': 'ظَا', 'ع': 'عَيْن', 'غ': 'غَيْن', 'ف': 'فَا', 'ق': 'قَاف', 'ك': 'كَاف', 'ل': 'لَام', 'م': 'مِيم',
  'ن': 'نُون', 'و': 'وَاو', 'ه': 'هَا', 'ء': 'هَمْزَة', 'ي': 'يَا', 'ى': 'يَا', 'ة': 'تَا',
};

/// The opening letters of the surahs as the Quran says them, with the madd
/// each is held for.
const Map<String, String> _quranNames = {
  'ا': 'أَلِفْ', 'ل': 'لَآمْ', 'م': 'مِيٓمْ', 'ص': 'صَآدْ', 'ر': 'رَا', 'ك': 'كَآفْ', 'ه': 'هَا', 'ي': 'يَا',
  'ع': 'عَيٓنْ', 'ط': 'طَا', 'س': 'سِيٓنْ', 'ح': 'حَا', 'ق': 'قَآفْ', 'ن': 'نُوٓنْ',
};
