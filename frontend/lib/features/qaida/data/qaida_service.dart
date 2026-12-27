import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/audio/wav_encoder.dart';
import '../../../core/errors/app_exception.dart';
import '../../../models/sound_time.dart';
import '../../../services/api_client.dart';
import 'qaida_content.dart';

/// The one Qari who reads the whole Qaida (credited in full on the About page).
const String qaidaQari = 'Mufti Mohammed Ghiyas Mohiuddin';

/// A take matches the Qari at this similarity. The server sends its own value
/// with every comparison; this is only the fallback before the first one.
const double qaidaPassMark = 0.70;

/// A lesson opens the next one when this share of its scored items match.
const double qaidaLessonPass = 0.80;

/// The result of checking one take of an item.
class QaidaComparison {
  final bool compared;

  /// Why the take was not scored: no_speech, too_quiet, too_long, clipped, more
  /// (other things were said too) or unsure (a sound could not be told).
  final String? reason;

  /// What to tell the learner: why the take was not scored, or which sound was
  /// heard as another ("ص was heard as س.").
  final String? message;
  final double? similarity;
  final bool passed;
  final double passMark;

  /// How many of the item's sounds were heard, and how many it has; letters
  /// rather than sounds for the Muqatta'aat ([countsLetters]). Null when the
  /// server could only compare the take with the Qari's recording by sound.
  final int? lettersHeard;
  final int? lettersExpected;
  final bool countsLetters;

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
    this.countsLetters = true,
    this.referenceEnvelope = const [],
    this.attemptEnvelope = const [],
  });

  /// Checked sound by sound: a share of them says little, and [message] says
  /// which was wrong.
  bool get bySounds => lettersHeard != null && !countsLetters;

  /// What the result rests on, for the line under it.
  String get basis {
    final heard = lettersHeard, expected = lettersExpected;
    if (heard == null || expected == null) return "Compared with the Qari's recording";
    final what = countsLetters ? 'letter' : 'sound';
    return 'Heard $heard of $expected $what${expected == 1 ? '' : 's'}';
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
      countsLetters: letters?['of'] != 'sounds',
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

  ApiClient _client = const ApiClient();
  static const _prefsKey = 'qaida.best';
  static const _visitedKey = 'qaida.visited';
  static const _audioKey = 'qaida.audio';

  /// item id -> path of its recording on the server, as [refreshAudio] last
  /// heard it, on this visit or an earlier one. Null while it never has.
  Map<String, String>? _audio;

  bool _audioFailed = false;
  double _passMark = qaidaPassMark;

  final Map<String, double> _best = {};
  final Set<String> _visited = {};
  bool _progressLoaded = false;
  Future<void>? _loadingProgress;

  /// Whose progress [_best] and [_visited] are; null for nobody signed in.
  String? _owner;
  final Map<String, Uint8List> _clips = {};
  final Map<String, List<SoundTime>> _times = {};

  /// Puts the service in a known state, without the server or storage.
  @visibleForTesting
  void debugReset({
    Map<String, String>? audio,
    Map<String, double> best = const {},
    Set<String> visited = const {},
    ApiClient client = const ApiClient(),
  }) {
    _client = client;
    _clips.clear();
    _audio = audio;
    _audioFailed = false;
    _loadingProgress = null;
    _owner = null;
    _passMark = qaidaPassMark;
    _best
      ..clear()
      ..addAll(best);
    _visited
      ..clear()
      ..addAll(visited);
  }

  bool get audioKnown => _audio != null;

  /// The server did not answer when it was last asked.
  bool get audioUnreachable => _audioFailed;

  /// It is being asked for the first time.
  bool get audioLoading => _audio == null && !_audioFailed;
  double get passMark => _passMark;

  /// Whether the server has the Qari's recording of [item]. An item without
  /// one is not scored, so it never holds the next lesson back.
  bool hasAudio(QaidaItem item) => _audio?.containsKey(item.id) ?? false;

  double? best(String itemId) => _best[itemId];
  bool passed(String itemId) => (_best[itemId] ?? 0) >= _passMark;

  /// Items of [lesson] that can be scored. All of them as long as the server has
  /// never said which recordings it has: with none, every lesson was open and
  /// "Continue" led to the wrong one whenever it was off.
  List<QaidaItem> scored(QaidaLesson lesson) =>
      _audio == null ? lesson.items : [for (final i in lesson.items) if (hasAudio(i)) i];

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
    final key = _keyOf(_visitedKey), visited = _visited.toList();
    unawaited(SharedPreferences.getInstance().then((p) => p.setStringList(key, visited)));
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
      _passMark = (res['pass_mark'] as num?)?.toDouble() ?? _passMark;
      _audioFailed = false;
      final known = jsonEncode(_audio);
      unawaited(SharedPreferences.getInstance().then((p) => p.setString(_audioKey, known)));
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
    // Not heard from the server yet, or it was away: a tap asks again.
    if (_audio?[item.id] == null && (_audio == null || _audioFailed)) await refreshAudio();
    final path = _audio?[item.id];
    if (path == null) return null;
    final bytes = await _client.getBytes(path);
    if (bytes != null) _clips[item.id] = bytes;
    return bytes;
  }

  /// When each sound of [item] is said in its recording, for the drawing to
  /// move with; empty when that is not known.
  Future<List<SoundTime>> times(QaidaItem item) async {
    try {
      return _times[item.id] ??= SoundTime.listFrom(
          await _client.get('/api/v1/qaida/sounds?item_id=${Uri.encodeQueryComponent(item.id)}', authRequired: false));
    } on AppException {
      return const [];
    }
  }

  /// Compares [pcm] (16 kHz mono PCM16) with the Qari's recording of [item].
  /// Throws [AppException] with a message to show when the server refuses.
  Future<QaidaComparison> compare(QaidaItem item, Uint8List pcm) async {
    final Map<String, dynamic> res;
    final owner = _uid;
    try {
      // FLOW-QAIDA 04 [Frontend]: User ki awaz server ko bhejna, saath item ka naam.
      //   Agla: 05, qaida.py
      res = await _client.postAudio('/api/v1/qaida/compare', pcm16ToWav(pcm),
          fields: {'item_id': item.id}, authRequired: false, timeout: const Duration(seconds: 30));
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
    if (owner == _uid && result.compared && similarity != null && similarity > (_best[item.id] ?? -1)) {
      // FLOW-QAIDA 12 [Frontend]: Sab se behtar score phone aur account mein save.
      //   Agla: 13, qaida_service.dart
      _best[item.id] = similarity;
      notifyListeners();
      unawaited(_save(item.id, similarity));
    }
    return result;
  }

  // ── progress ─────────────────────────────────────────────────────────────

  /// Reads the progress of whoever is signed in. Called again after another
  /// learner has signed in, it starts from theirs.
  Future<void> loadProgress() {
    final uid = _uid;
    if (_loadingProgress case final loading? when uid == _owner) return loading;
    if (uid != _owner) {
      _best.clear();
      _visited.clear();
      _progressLoaded = false;
      _owner = uid;
    }
    return _loadingProgress = _loadProgress(uid);
  }

  /// Progress is kept on the device for each account by itself.
  String _keyOf(String key, [String? uid]) {
    final whose = uid ?? _owner;
    return whose == null ? key : '$key.$whose';
  }

  Future<void> _loadProgress(String? uid) async {
    final prefs = await SharedPreferences.getInstance();
    if (_audio == null) {
      try {
        final known = prefs.getString(_audioKey);
        if (known != null) _audio = (jsonDecode(known) as Map).cast<String, String>();
      } catch (_) {
        // Asked for again when the Qaida is opened.
      }
    }
    if (uid != null) {
      // From before each account had its own: it was this phone's one learner's.
      for (final key in const [_prefsKey, _visitedKey]) {
        final old = prefs.get(key);
        if (old == null) continue;
        if (prefs.get('$key.$uid') == null) {
          old is String ? await prefs.setString('$key.$uid', old) : await prefs.setStringList('$key.$uid', prefs.getStringList(key)!);
        }
        await prefs.remove(key);
      }
    }
    if (uid != _owner) return;
    _visited.addAll(prefs.getStringList(_keyOf(_visitedKey)) ?? const []);
    final local = prefs.getString(_keyOf(_prefsKey));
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
        if (uid != _owner) return;                     // another learner signed in meanwhile
        if (remote is Map) {
          _merge(remote.cast<String, dynamic>());
          await prefs.setString(_keyOf(_prefsKey, uid), jsonEncode(_best));
        }
      } catch (_) {
        // Offline or signed out: the device's copy is what there is.
      }
    }
    if (uid != _owner) return;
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
    final doc = _doc, key = _keyOf(_prefsKey), best = jsonEncode(_best);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, best);
    try {
      await doc?.set({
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
      final uid = _uid;
      return uid == null ? null : FirebaseFirestore.instance.collection('users').doc(uid);
    } catch (_) {
      return null;
    }
  }

  String? get _uid {
    if (debugUid case final uid?) return uid();
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// Tests say who is signed in.
  @visibleForTesting
  String? Function()? debugUid;
}
