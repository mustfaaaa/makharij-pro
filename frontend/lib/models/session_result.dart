import 'dart:typed_data';

import '../dummy/dummy_surahs.dart';
import 'quran_position.dart';
import 'tajweed_error.dart';
import 'word_verdict.dart';

class SessionResult {
  final String id;
  final String surahName;
  final int surahNumber;
  final DateTime dateTime;

  /// Share of the words actually recited that were pronounced correctly.
  /// Read it together with [wordsRecited]: reciting three words perfectly and
  /// stopping is 100% accurate and almost no coverage.
  final double accuracyScore;

  /// How many words [accuracyScore] is over: those that were clearly right or
  /// clearly wrong. Null from a server that does not say.
  final int? wordsJudged;

  /// False when none of the words could be judged: there is then no score,
  /// which is not the same as 0%.
  bool get hasScore => wordsJudged != 0;
  final Duration duration;

  /// The mistakes to explain in writing, one per flagged word. Derived from
  /// [wordVerdicts] for real backend sessions; only [DummySessionService]
  /// (which has no backend at all) still fills this with a simulation, and
  /// result_screen.dart labels that case a preview.
  final List<TajweedError> errors;

  /// Real, evidence-based per-word results from POST .../analyze_word_level
  /// (phoneme recognition diffed against the ayah's canonical phoneme
  /// sequence), covering the whole ayah range. Null only when the phoneme model
  /// isn't loaded server-side, or for a session loaded from history (which
  /// stores the mistakes, not every word).
  final List<WordVerdict>? wordVerdicts;

  /// How much of the requested range was covered: [wordsRecited] of
  /// [totalWords]. Without these the accuracy percentage is unreadable.
  final int wordsRecited;
  final int totalWords;

  /// The recitation itself, as recorded (16 kHz mono PCM16, no WAV header).
  /// Kept so the user can hear the word they were marked down on -- being told
  /// an elongation was short is not much use if you can't hear your own. Null
  /// for sessions loaded from history: audio is never uploaded or stored.
  final Uint8List? audioPcm;

  /// Hasanah earned for the letters recited this session (ten per letter,
  /// per the hadith behind the app's hasanah counter).
  final int hasanahEarned;

  /// The ayah range the recitation covered, when known. History has stored
  /// these all along; they are what lets Home offer to reopen the exact
  /// passage rather than the whole surah.
  final int? fromAyah;
  final int? toAyah;

  /// The surah the covered range ends in. Null for a session that stayed in
  /// [surahNumber], which every session stored so far did.
  final int? endSurah;

  /// The last word the analysis is confident was recited -- where "Continue
  /// from here" picks up. Null when nothing was recited, or for an older
  /// stored session that did not keep it.
  final QuranPosition? reached;

  /// Every surah recited. Only from history.
  final List<int> surahs;

  /// Where a link that opens [surahNumber] to recite this again tells it to
  /// stop. Null when the recitation was left to run on: past the surah, or to
  /// its last ayah.
  int? get practiceEnd {
    if (endSurah != null && endSurah != surahNumber) return null;
    final last = dummySurahs.where((s) => s.number == surahNumber).firstOrNull?.ayahCount;
    return toAyah == last ? null : toAyah;
  }

  /// What was recited, up to the last word heard. The analysis is given the
  /// whole surah to compare with, so [toAyah] is its end even when the reciter
  /// stopped after three ayat.
  String? get passageLabel {
    final from = fromAyah;
    if (from == null) return null;
    final end = reached;
    if (end != null && end.surah != surahNumber) return '$surahNumber:$from – ${end.surah}:${end.ayah}';
    final to = end?.ayah ?? practiceEnd;
    return to == null ? 'From ayah $from' : (to == from ? 'Ayah $from' : 'Ayahs $from–$to');
  }

  const SessionResult({
    required this.id,
    required this.surahName,
    required this.surahNumber,
    required this.dateTime,
    required this.accuracyScore,
    this.wordsJudged,
    required this.duration,
    required this.errors,
    this.wordVerdicts,
    this.wordsRecited = 0,
    this.totalWords = 0,
    this.audioPcm,
    this.hasanahEarned = 0,
    this.fromAyah,
    this.toAyah,
    this.endSurah,
    this.reached,
    this.surahs = const [],
  });
}
