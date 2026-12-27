import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

import '../dummy/dummy_surahs.dart';
import '../models/ayah.dart';
import '../models/session_result.dart';
import '../models/surah.dart';
import 'quran_text_repository.dart';

abstract class SurahService {
  /// Every surah, with as much of the reader's own as is already known. Needs
  /// no connection.
  List<Surah> get surahs;

  /// Changes when [surahs] does.
  ValueListenable<int> get changes;

  /// [surahs] once the bookmarks and the history have been read. Throws when
  /// either could not be; [surahs] then still has the other.
  Future<List<Surah>> getSurahs();

  /// The surahs the reader has bookmarked.
  Future<List<Surah>> getSavedSurahs();

  /// One surah, and whether it is bookmarked.
  Future<Surah> getSurahByNumber(int number);

  Future<void> setBookmark(int number, bool saved);

  /// The real Uthmani Arabic text + translation for every ayah of [number],
  /// loaded from the bundled Quran asset (all 114 surahs).
  Future<List<Ayah>> getAyahs(int number);
}

/// Serves the real, complete 114-surah list (names/meanings/ayah counts are
/// accurate reference data) plus real per-user state merged in: what has been
/// practised from the session history, and isBookmarked from the same Firestore
/// user document TajweedRuleService/UserService use.
///
/// The list itself never waits for either. It used to be put together only
/// after both had been read, one after the other, so with the server off the
/// Quran tab showed grey bars for twelve seconds.
class AssetSurahService implements SurahService {
  final Future<List<SessionResult>> Function() _history;
  AssetSurahService({Future<List<SessionResult>> Function()? history}) : _history = history ?? (() async => const []);

  /// What was last read, and for whom.
  Set<int> _saved = {};
  Map<int, double?> _scores = {};
  String? _of;

  @override
  ValueListenable<int> get changes => _changes;
  final ValueNotifier<int> _changes = ValueNotifier(0);

  // Lazy getters, not eager fields: getAyahs() (the only method the Quran
  // text test suite exercises) never touches Firebase, and evaluating
  // FirebaseAuth.instance at construction time would crash there since no
  // Firebase app is initialized in a plain `flutter test` environment.
  FirebaseAuth get _auth => FirebaseAuth.instance;
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;

  String? get _uid {
    try {
      return _auth.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// Another reader's bookmarks and scores are not this one's.
  void _forgetAnother() {
    final uid = _uid;
    if (uid == _of) return;
    _of = uid;
    _saved = {};
    _scores = {};
  }

  Future<void> _readSaved() async {
    final uid = _uid;
    if (uid == null) return;
    final snapshot = await _firestore.collection('users').doc(uid).get();
    final list = (snapshot.data()?['bookmarkedSurahs'] as List?)?.cast<int>() ?? const [];
    _forgetAnother();
    if (uid != _of) return;
    _saved = list.toSet();
    _changes.value++;
  }

  Future<void> _readScores() async {
    final uid = _uid;
    final sessions = await _history();
    _forgetAnother();
    if (uid != _of) return;
    // Newest first, so the first one with a score is the latest.
    final scores = <int, double?>{};
    for (final s in sessions) {
      for (final number in {s.surahNumber, ...s.surahs}) {
        scores.putIfAbsent(number, () => null);
      }
      if (s.hasScore) scores[s.surahNumber] ??= s.accuracyScore;
    }
    _scores = scores;
    _changes.value++;
  }

  @override
  List<Surah> get surahs {
    _forgetAnother();
    return [
      for (final s in dummySurahs)
        s.copyWith(
          isBookmarked: _saved.contains(s.number),
          practised: _scores.containsKey(s.number),
          lastScore: _scores[s.number],
        ),
    ];
  }

  @override
  Future<List<Surah>> getSurahs() async {
    await Future.wait([_readSaved(), _readScores()]);
    return surahs;
  }

  @override
  Future<List<Surah>> getSavedSurahs() async {
    await _readSaved();
    return surahs.where((s) => s.isBookmarked).toList();
  }

  @override
  Future<Surah> getSurahByNumber(int number) async {
    await _readSaved();
    return surahs.firstWhere((s) => s.number == number, orElse: () => surahs.first);
  }

  @override
  Future<void> setBookmark(int number, bool saved) async {
    final uid = _uid;
    if (uid == null) throw StateError('No signed-in user.');
    _forgetAnother();
    final before = _saved;
    _saved = saved ? {...before, number} : ({...before}..remove(number));
    _changes.value++;
    try {
      await _firestore.collection('users').doc(uid).set({
        'bookmarkedSurahs': saved ? FieldValue.arrayUnion([number]) : FieldValue.arrayRemove([number]),
      }, SetOptions(merge: true));
    } catch (_) {
      _saved = before;
      _changes.value++;
      rethrow;
    }
  }

  @override
  Future<List<Ayah>> getAyahs(int number) => QuranTextRepository.instance.ayahsForSurah(number);
}
