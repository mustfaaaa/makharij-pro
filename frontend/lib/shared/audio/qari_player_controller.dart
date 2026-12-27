import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../../core/audio/voice_take.dart' show OneSound;
import '../../models/after_clip.dart';
import '../../models/qari.dart';

/// Playback speeds offered wherever a Qari plays. 0.75 and 1.0 are what
/// Rattil's typed commands have always used ("slower", "normal speed"); 1.25
/// is the "fast" option, for revision.
enum QariSpeed {
  slow(0.75, 'Slow'),
  normal(1.0, 'Normal'),
  fast(1.25, 'Fast');

  final double rate;
  final String label;
  const QariSpeed(this.rate, this.label);
}

/// Plays one reference recitation -- a list of per-ayah clips from
/// `/api/v1/rattil/recitation` -- with the same "after this clip" modes as
/// Rattil's player (stop, play on, repeat the ayah) and three speeds.
///
/// A [ChangeNotifier] so a docked mini-player and the page it sits on (which
/// highlights the ayah being recited) can both listen to one source of truth.
class QariPlayerController extends ChangeNotifier {
  final AudioPlayer _player;
  StreamSubscription<void>? _completeSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;

  RecitationResult? _recitation;
  int _index = 0;
  bool _playing = false;

  /// Stopped part-way through a clip, to go on from there.
  bool _paused = false;
  bool _loading = false;

  /// A clip is on its way: asked for, and not heard yet.
  bool _opening = false;

  /// Which clip was asked for last. One that was still on its way when it was
  /// paused, or another was asked for, is not started any more.
  int _turn = 0;

  /// How many more times it is to be heard, this time included; null when no
  /// number was asked for.
  int? _timesLeft;
  String? _error;
  QariSpeed _speed = QariSpeed.normal;
  AfterClip _afterClip = AfterClip.continueOn;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  /// Set while stopping on purpose: some platforms deliver a completion event
  /// for a stop we asked for, which would look exactly like a clip ending.
  bool _stoppingOurselves = false;
  bool _disposed = false;

  /// Tests bring their own [player].
  QariPlayerController({AudioPlayer? player}) : _player = player ?? AudioPlayer() {
    _completeSub = _player.onPlayerComplete.listen((_) => _onClipEnded());
    _positionSub = _player.onPositionChanged.listen((p) {
      _position = p;
      _notify();
    });
    _durationSub = _player.onDurationChanged.listen((d) {
      _duration = d;
      _notify();
    });
  }

  RecitationResult? get recitation => _recitation;
  bool get hasRecitation => _recitation != null && _recitation!.clips.isNotEmpty;
  int get index => _index;
  bool get playing => _playing;
  bool get loading => _loading || _opening;
  int? get timesLeft => _timesLeft;
  String? get error => _error;
  QariSpeed get speed => _speed;
  AfterClip get afterClip => _afterClip;

  /// The ayah number now playing, or null when nothing is loaded.
  int? get currentAyah => hasRecitation ? _recitation!.clips[_index].ayah : null;

  /// Real playback progress through the current clip, 0..1.
  double get clipProgress {
    final total = _duration.inMilliseconds;
    if (total <= 0) return 0;
    return (_position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Loads a fetched recitation and starts it from its first clip (or from
  /// the clip for [startAyah]).
  Future<void> start(RecitationResult recitation, {int? startAyah}) async {
    open(recitation, startAyah: startAyah);
    await _playCurrent();
  }

  /// Puts a recitation in the player without starting it.
  void open(RecitationResult recitation, {int? startAyah}) {
    _recitation = recitation;
    _error = null;
    _paused = false;
    _timesLeft = null;
    final i = startAyah == null ? 0 : recitation.clips.indexWhere((c) => c.ayah == startAyah);
    _index = i < 0 ? 0 : i;
  }

  /// This ayah once more, from its beginning.
  Future<void> replay() => _playCurrent();

  /// To be heard [times] times and then stop: this ayah, or the [whole] of what
  /// is in the player.
  void repeatFor(int times, {bool whole = false}) {
    _afterClip = whole && (_recitation?.clips.length ?? 0) > 1 ? AfterClip.continueOn : AfterClip.repeatOne;
    _timesLeft = times;
    _notify();
  }

  void setLoading(bool value, {String? error}) {
    _loading = value;
    _error = error;
    _notify();
  }

  Future<void> _playCurrent() async {
    final r = _recitation;
    if (r == null || r.clips.isEmpty) return;
    final turn = ++_turn;
    _position = Duration.zero;
    _duration = Duration.zero;
    _paused = false;
    _opening = true;
    _error = null;
    _notify();
    String? failure;
    try {
      await OneSound.begin(this, _pause);
      _stoppingOurselves = true;
      await _player.stop();
      _stoppingOurselves = false;
      if (turn != _turn || _disposed) return;
      await _player.setPlaybackRate(_speed.rate);
      await _player.play(UrlSource(r.clips[_index].url));
    } catch (_) {
      _stoppingOurselves = false;
      failure = 'This recitation could not be played. Check your connection.';
    }
    if (_disposed) return;
    if (turn != _turn) {
      // Paused while it was on its way.
      if (!_opening && !_playing) await _player.stop();
      return;
    }
    _opening = false;
    _playing = failure == null;
    _error = failure;
    _notify();
  }

  Future<void> _onClipEnded() async {
    if (_disposed || _stoppingOurselves) return;
    final r = _recitation;
    if (r == null) return;
    switch (_afterClip) {
      case AfterClip.repeatOne:
        if (_onceMore()) return _playCurrent();
      case AfterClip.continueOn:
        if (_index < r.clips.length - 1) {
          _index += 1;
          return _playCurrent();
        }
        if (_timesLeft != null && _onceMore()) {
          _index = 0;
          return _playCurrent();
        }
      case AfterClip.stop:
        break;
    }
    _playing = false;
    _notify();
  }

  /// Whether it is to be heard again, when it was asked for a number of times.
  bool _onceMore() {
    final left = _timesLeft;
    if (left == null) return true;
    if (left > 1) {
      _timesLeft = left - 1;
      return true;
    }
    _timesLeft = null;
    _afterClip = AfterClip.stop;
    return false;
  }

  Future<void> pause() => _pause();

  Future<void> _pause() async {
    if (_opening) {
      _turn++;
      _opening = _playing = false;
      _notify();
      _stoppingOurselves = true;
      await _player.stop();
      _stoppingOurselves = false;
      return;
    }
    if (!_playing) return;
    _playing = false;
    _paused = true;
    await _player.pause();
    _notify();
  }

  Future<void> toggle() async {
    if (!hasRecitation) return;
    if (_playing || _opening) return _pause();
    if (_paused) {
      _paused = false;
      await OneSound.begin(this, _pause);
      await _player.resume();
      _playing = true;
      _notify();
      return;
    }
    await _playCurrent();
  }

  Future<void> next() async {
    final r = _recitation;
    if (r == null || _index >= r.clips.length - 1) return;
    _index += 1;
    await _playCurrent();
  }

  Future<void> previous() async {
    if (!hasRecitation || _index == 0) return;
    _index -= 1;
    await _playCurrent();
  }

  Future<void> setSpeed(QariSpeed speed) async {
    _speed = speed;
    if (_playing) await _player.setPlaybackRate(speed.rate);
    _notify();
  }

  void setAfterClip(AfterClip mode) {
    _afterClip = mode;
    _timesLeft = null;
    _notify();
  }

  /// Stops playback and forgets the recitation, closing any mini-player.
  Future<void> close() async {
    _turn++;
    _opening = false;
    _timesLeft = null;
    _stoppingOurselves = true;
    await _player.stop();
    _stoppingOurselves = false;
    _playing = _paused = false;
    _recitation = null;
    _error = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    OneSound.forget(this);
    _completeSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _player.dispose();
    super.dispose();
  }
}
