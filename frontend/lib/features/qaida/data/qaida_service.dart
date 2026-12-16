import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/audio/wav_encoder.dart';
import '../../../core/errors/app_exception.dart';
import '../../../services/api_client.dart';
import 'qaida_content.dart';

/// The Qari reciting the Quran words in the Tajweed lessons (the recitations
/// /rattil/word cuts words from).
const String qaidaWordQari = 'abdurrahmaan_as_sudais';

/// A take matches the Qari at this similarity. The server sends its own value
/// with every comparison; this is only the fallback before the first one.
const double qaidaPassMark = 0.70;

/// A lesson opens the next one when this share of its scored items match.
const double qaidaLessonPass = 0.80;

/// The result of comparing one take with the Qari's recording.
class QaidaComparison {
  final bool compared;

  /// Why nothing was compared: no_speech, too_quiet, too_long, clipped.
  final String? reason;
  final String? message;
  final double? similarity;
  final bool passed;
  final double passMark;

  /// For the Muqatta'aat, which the server checks by the letters it heard: how
  /// many of the item's letters those were, and how many it has. Null for every
  /// other item, which is compared with the Qari by sound.
  final int? lettersHeard;
  final int? lettersExpected;

  /// The loudness of each recording over time, 0..1, from the server: the
  /// real shape of both sounds, drawn side by side.
  final List<double> referenceEnvelope;
  final List<double> attemptEnvelope;

  const QaidaComparison({
    required this.compared,
    required this.passed,
    required this.passMark,
    this.reason,
    this.message,
    this.similarity,
    this.lettersHeard,
    this.lettersExpected,
    this.referenceEnvelope = const [],
    this.attemptEnvelope = const [],
  });

  /// What the percentage was measured by, for the line under it.
  String get basis {
    final heard = lettersHeard, expected = lettersExpected;
    if (heard == null || expected == null) return "Compared with the Qari's recording";
    return 'Heard $heard of $expected ${expected == 1 ? 'letter' : 'letters'}';
  }

  factory QaidaComparison.fromJson(Map<String, dynamic> j) {
    final letters = j['letters'] as Map?;
    List<double> envelope(String key) =>
        [for (final v in ((j['envelopes'] as Map?)?[key] as List? ?? const [])) (v as num).toDouble()];
    return QaidaComparison(
      compared: j['compared'] == true,
      reason: j['reason'] as String?,
      message: j['message'] as String?,
      similarity: (j['similarity'] as num?)?.toDouble(),
      lettersHeard: (letters?['heard'] as num?)?.toInt(),
      lettersExpected: (letters?['expected'] as num?)?.toInt(),
      passed: j['passed'] == true,
      passMark: (j['pass_mark'] as num?)?.toDouble() ?? qaidaPassMark,
      referenceEnvelope: envelope('reference'),
      attemptEnvelope: envelope('attempt'),
    );
  }
}

/// The Qaida's connection to the backend and the learner's progress.
///
/// Recordings: which items have a Qari recording ([hasAudio]), fetching one
/// ([clip]) and comparing a take with it ([compare]). Nothing is invented: an
/// item whose recording has not been added says so and is not scored.
///
/// Progress is each item's best similarity, kept on the device and, when
/// signed in, in the user's own Firestore document (`qaidaProgress`), the one
/// place the security rules let the app write.
class QaidaService extends ChangeNotifier {
  QaidaService._();
  static final QaidaService instance = QaidaService._();

  static const _client = ApiClient();
  static const _prefsKey = 'qaida.best';
  static const _visitedKey = 'qaida.visited';

  /// item id -> path of its recording on the server, once [refreshAudio] has
  /// answered. Null while unknown (not asked yet, or the server was not reached).
  Map<String, String>? _audio;

  /// The ayahs ("surah:ayah") the server can cut [qaidaWordQari]'s words from.
  /// Null when the server does not say (an older server): every Quran word is
  /// then taken to be there, as before.
  Set<String>? _wordAyahs;
  bool _audioFailed = false;
  double _passMark = qaidaPassMark;

  final Map<String, double> _best = {};
  final Set<String> _visited = {};
  bool _progressLoaded = false;
  Future<void>? _loadingProgress;
  final Map<String, Uint8List> _clips = {};

  /// Puts the service in a known state, without the server or storage.
  @visibleForTesting
  void debugReset({
    Map<String, String>? audio,
    Set<String>? wordAyahs,
    Map<String, double> best = const {},
    Set<String> visited = const {},
  }) {
    _audio = audio;
    _wordAyahs = wordAyahs;
    _audioFailed = false;
    _passMark = qaidaPassMark;
    _best
      ..clear()
      ..addAll(best);
    _visited
      ..clear()
      ..addAll(visited);
  }

  bool get audioKnown => _audio != null;
  bool get audioUnreachable => _audioFailed && _audio == null;
  double get passMark => _passMark;

  /// Whether [item] has a Qari recording to listen to and be compared with.
  /// A Quran word does when the server holds the recitation of its ayah; a
  /// Qaida recording once it is on the server. An item without one is not
  /// scored, so it never holds the next lesson back.
  bool hasAudio(QaidaItem item) {
    if (item.audio == QaidaAudioSource.word) {
      final q = item.quran;
      final ayahs = _wordAyahs;
      return q != null && (ayahs == null || ayahs.contains('${q.surah}:${q.ayah}'));
    }
    return _audio?.containsKey(item.id) ?? false;
  }

  double? best(String itemId) => _best[itemId];
  bool passed(String itemId) => (_best[itemId] ?? 0) >= _passMark;

  /// Items of [lesson] that can be scored.
  List<QaidaItem> scored(QaidaLesson lesson) => [for (final i in lesson.items) if (hasAudio(i)) i];

  /// Share of [lesson]'s scored items that match the Qari, or null when none
  /// can be scored yet.
  double? accuracy(QaidaLesson lesson) {
    final items = scored(lesson);
    if (items.isEmpty) return null;
    return items.where((i) => passed(i.id)).length / items.length;
  }

  /// A lesson that cannot be scored does not hold the next one back.
  bool complete(QaidaLesson lesson) {
    final a = accuracy(lesson);
    // FLOW-QAIDA 13 [Frontend]: Lesson ke 80% items pass hon to agla lesson khulta hai.
    return a == null || a >= qaidaLessonPass;
  }

  /// Lessons open in order: the first, then each one after a complete lesson.
  bool isOpen(QaidaContent content, QaidaLesson lesson) {
    for (final l in content.lessons) {
      if (l == lesson) return true;
      if (!complete(l)) return false;
    }
    return false;
  }

  /// Where "Continue" goes: the first lesson still to do. A scored lesson is
  /// done at 80%; one that cannot be scored yet, once it has been opened.
  QaidaLesson current(QaidaContent content) {
    for (final l in content.lessons) {
      final done = accuracy(l) == null ? _visited.contains(l.id) : complete(l);
      if (!done) return l;
    }
    return content.lessons.last;
  }

  /// Whether the learner has begun: a lesson opened or an item scored.
  bool get started => _best.isNotEmpty || _visited.isNotEmpty;

  /// Remembers that [lesson] was opened, on this device.
  void visit(QaidaLesson lesson) {
    if (!_visited.add(lesson.id)) return;
    notifyListeners();
    unawaited(SharedPreferences.getInstance().then((p) => p.setStringList(_visitedKey, _visited.toList())));
  }

  Future<void> refreshAudio() async {
    try {
      final res = await _client.get('/api/v1/qaida/audio', authRequired: false);
      final items = (res['items'] as Map?) ?? const {};
      _audio = {
        for (final e in items.entries)
          // The server sends full URLs built from the address it was reached
          // at; only the path is kept, and fetched from the current address.
          e.key as String: Uri.parse(e.value as String).path,
      };
      final ayahs = res['word_ayahs'];
      _wordAyahs = ayahs is List && res['word_qari'] == qaidaWordQari ? {for (final a in ayahs) '$a'} : null;
      _passMark = (res['pass_mark'] as num?)?.toDouble() ?? _passMark;
      _audioFailed = false;
    } catch (_) {
      _audioFailed = true;
    }
    notifyListeners();
  }

  /// The Qari's recording of [item], or null when there is none or it could
  /// not be fetched.
  Future<Uint8List?> clip(QaidaItem item) async {
    final cached = _clips[item.id];
    if (cached != null) return cached;
    final String? path;
    if (item.audio == QaidaAudioSource.word) {
      final q = item.quran!;
      path = '/api/v1/rattil/word?surah=${q.surah}&ayah=${q.ayah}&word_index=${q.word}'
          '&word_count=${q.count}&qari_id=$qaidaWordQari';
    } else {
      path = _audio?[item.id];
    }
    if (path == null) return null;
    final bytes = await _client.getBytes(path);
    if (bytes != null) _clips[item.id] = bytes;
    return bytes;
  }

  /// Compares [pcm] (16 kHz mono PCM16) with the Qari's recording of [item].
  /// Throws [AppException] with a message to show when the server refuses.
  Future<QaidaComparison> compare(QaidaItem item, Uint8List pcm) async {
    final q = item.quran;
    final fields = item.audio == QaidaAudioSource.word && q != null
        ? {
            'surah': '${q.surah}',
            'ayah': '${q.ayah}',
            'word_index': '${q.word}',
            'word_count': '${q.count}',
            'qari_id': qaidaWordQari,
          }
        : {'item_id': item.id};
    final Map<String, dynamic> res;
    try {
      // FLOW-QAIDA 04 [Frontend]: User ki awaz server ko bhejna, saath item ka naam.
      //   Agla: 05, qaida.py
      res = await _client.postAudio('/api/v1/qaida/compare', pcm16ToWav(pcm),
          fields: fields, authRequired: false, timeout: const Duration(seconds: 30));
    } on AppException catch (e) {
      if (e.statusCode == 404) {
        throw const AppException("The Qari's recording of this item has not been added yet, so it cannot be checked.");
      }
      if (e.statusCode == 503) {
        throw const AppException('Checking is not available on the server right now.');
      }
      rethrow;
    }
    final result = QaidaComparison.fromJson(res);
    _passMark = result.passMark;
    final similarity = result.similarity;
    if (result.compared && similarity != null && similarity > (_best[item.id] ?? -1)) {
      // FLOW-QAIDA 12 [Frontend]: Sab se behtar score phone aur account mein save.
      //   Agla: 13, qaida_service.dart
      _best[item.id] = similarity;
      notifyListeners();
      unawaited(_save(item.id, similarity));
    }
    return result;
  }

  // ── progress ─────────────────────────────────────────────────────────────

  Future<void> loadProgress() => _loadingProgress ??= _loadProgress();

  Future<void> _loadProgress() async {
    final prefs = await SharedPreferences.getInstance();
    _visited.addAll(prefs.getStringList(_visitedKey) ?? const []);
    final local = prefs.getString(_prefsKey);
    if (local != null) {
      try {
        _merge((jsonDecode(local) as Map).cast<String, dynamic>());
      } catch (_) {
        // A damaged cache is dropped; the account copy below restores it.
      }
    }
    notifyListeners();
    final doc = _doc;
    if (doc != null) {
      try {
        final remote = (await doc.get()).data()?['qaidaProgress'];
        if (remote is Map) {
          _merge(remote.cast<String, dynamic>());
          await prefs.setString(_prefsKey, jsonEncode(_best));
        }
      } catch (_) {
        // Offline or signed out: the device's copy is what there is.
      }
    }
    _progressLoaded = true;
    notifyListeners();
  }

  bool get progressLoaded => _progressLoaded;

  void _merge(Map<String, dynamic> scores) {
    for (final e in scores.entries) {
      final v = (e.value as num?)?.toDouble();
      if (v != null && v > (_best[e.key] ?? -1)) _best[e.key] = v;
    }
  }

  Future<void> _save(String itemId, double similarity) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, jsonEncode(_best));
    try {
      await _doc?.set({
        'qaidaProgress': {itemId: double.parse(similarity.toStringAsFixed(3))},
      }, SetOptions(merge: true));
    } catch (_) {
      // Kept on the device; written to the account with the next best score.
    }
  }

  /// The signed-in user's document, or null when there is no user (or no
  /// Firebase at all): progress then stays on the device.
  DocumentReference<Map<String, dynamic>>? get _doc {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      return uid == null ? null : FirebaseFirestore.instance.collection('users').doc(uid);
    } catch (_) {
      return null;
    }
  }
}
