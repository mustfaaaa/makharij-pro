import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';

/// One short recording at a time, kept in memory: 16 kHz mono PCM16, which is
/// what the server's models hear.
class VoiceTake {
  static const sampleRate = 16000;

  AudioRecorder? _recorder;
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _subscription;
  Timer? _limit;

  /// Starts listening; false when the microphone is not allowed. After [limit]
  /// it calls [onLimit], so a take left running does not go on for minutes.
  Future<bool> start({required Duration limit, required void Function() onLimit}) async {
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission()) return false;
    _pcm.clear();
    final stream = await recorder.startStream(
      const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: sampleRate, numChannels: 1),
    );
    _subscription = stream.listen(_pcm.add);
    _limit = Timer(limit, onLimit);
    return true;
  }

  /// Ends the take and hands it over.
  Future<Uint8List> stop() async {
    _limit?.cancel();
    await _recorder?.stop();
    await _subscription?.cancel();
    _subscription = null;
    return _pcm.takeBytes();
  }

  Future<void> dispose() async {
    _limit?.cancel();
    await _subscription?.cancel();
    await _recorder?.dispose();
  }
}

/// Plays a clip that is already in memory.
class ClipPlayer {
  AudioPlayer? _player;
  Completer<void>? _ended;

  final Stopwatch _since = Stopwatch();
  double _from = 0;
  double _rate = 1;

  /// How far the clip has come, in seconds of it, or null while none is heard.
  /// The player tells its place now and then; between, time is counted on.
  double? get position => _since.isRunning ? _from + _since.elapsedMicroseconds / 1e6 * _rate : null;

  void _at(Duration place) {
    // Not heard yet: it says 0 until the sound has begun.
    if (place == Duration.zero || _ended == null) return;
    final now = position, said = place.inMicroseconds / 1e6;
    // A small difference is taken in slowly, so that what moves with it is smooth.
    _from = now == null || (said - now).abs() > 0.12 ? said : now + (said - now) * 0.15;
    _since
      ..reset()
      ..start();
  }

  /// Completes when the clip has ended or was stopped. [rate] 0.6 plays it slowly.
  Future<void> play(Uint8List clip, {double rate = 1}) async {
    final player = _player ??= AudioPlayer();
    await stop();
    _rate = rate;
    final ended = _ended = Completer<void>();
    final done = player.onPlayerComplete.listen((_) => _finish(ended));
    final places = player.onPositionChanged.listen(_at);
    try {
      await player.setPlaybackRate(rate);
      await player.play(BytesSource(clip));
      await ended.future;
    } finally {
      await done.cancel();
      await places.cancel();
    }
  }

  Future<void> stop() async {
    final ended = _ended;
    if (ended == null) return;
    _finish(ended);
    await _player?.stop();
  }

  void _finish(Completer<void> ended) {
    if (!ended.isCompleted) ended.complete();
    if (!identical(_ended, ended)) return;
    _ended = null;
    _since
      ..stop()
      ..reset();
  }

  Future<void> dispose() async {
    await stop();
    await _player?.dispose();
  }
}
