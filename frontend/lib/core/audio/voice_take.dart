import 'dart:async';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:record/record.dart';

/// One thing sounds at a time, and nothing while the microphone listens: two
/// clips over each other cannot be made out, and a Qari still playing as a take
/// begins is recorded with it.
class OneSound {
  OneSound._();

  static Object? _owner;
  static Future<void> Function()? _stop;

  /// [owner] is about to be heard: whatever else is, stops. [stop] ends [owner].
  static Future<void> begin(Object owner, Future<void> Function() stop) async {
    final before = identical(_owner, owner) ? null : _stop;
    _owner = owner;
    _stop = stop;
    await before?.call();
  }

  static Future<void> silence() async {
    final stop = _stop;
    _owner = _stop = null;
    await stop?.call();
  }

  /// [owner] is no longer there to be stopped.
  static void forget(Object owner) {
    if (identical(_owner, owner)) _owner = _stop = null;
  }
}

/// One short recording at a time, kept in memory: 16 kHz mono PCM16, which is
/// what the server's models hear.
class VoiceTake {
  static const sampleRate = 16000;

  AudioRecorder? _recorder;
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _subscription;
  Timer? _limit;
  bool _gone = false;

  /// Starts listening; false when the microphone is not allowed. After [limit]
  /// it calls [onLimit], so a take left running does not go on for minutes.
  /// What was playing is stopped first. [onSound] is given each piece as it
  /// comes, for a page that shows how loud it is.
  Future<bool> start({
    required Duration limit,
    required void Function() onLimit,
    void Function(Uint8List chunk)? onSound,
  }) async {
    await OneSound.silence();
    final recorder = _recorder ??= AudioRecorder();
    if (!await recorder.hasPermission() || _gone) return false;
    _pcm.clear();
    final stream = await recorder.startStream(
      const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: sampleRate, numChannels: 1),
    );
    if (_gone) {
      // The page closed while the microphone was opening.
      await recorder.dispose();
      return false;
    }
    _subscription = stream.listen((chunk) {
      _pcm.add(chunk);
      onSound?.call(chunk);
    });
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
    _gone = true;
    _limit?.cancel();
    await _subscription?.cancel();
    await _recorder?.dispose();
  }
}

/// The type of an audio clip, read from its first bytes: a Quran word comes
/// from the server as WAV, a Qaida recording as MP3 or M4A. Players that pick a
/// decoder from the declared type (the web, iOS) fail on a wrong one.
String audioMimeType(List<int> bytes) {
  bool at(int offset, String tag) =>
      bytes.length >= offset + tag.length &&
      List.generate(tag.length, (i) => bytes[offset + i]).every((b) => b < 128) &&
      String.fromCharCodes(bytes.sublist(offset, offset + tag.length)) == tag;
  if (at(0, 'RIFF') && at(8, 'WAVE')) return 'audio/wav';
  if (at(4, 'ftyp')) return 'audio/mp4';
  if (at(0, 'OggS')) return 'audio/ogg';
  if (at(0, 'fLaC')) return 'audio/flac';
  return 'audio/mpeg';
}

/// Plays a clip that is already in memory.
class ClipPlayer {
  AudioPlayer? _player;

  /// Tests bring their own [player].
  ClipPlayer({AudioPlayer? player}) : _player = player;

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
    await OneSound.begin(this, stop);
    final done = player.onPlayerComplete.listen((_) => _finish(ended));
    final places = player.onPositionChanged.listen(_at);
    try {
      await player.setPlaybackRate(rate);
      if (ended.isCompleted) return;                 // stopped before it began
      await player.play(BytesSource(clip, mimeType: audioMimeType(clip)));
      if (ended.isCompleted && _ended == null) await player.stop();
      await ended.future;
    } finally {
      _finish(ended);                                // also when it could not be played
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
    OneSound.forget(this);
    await stop();
    await _player?.dispose();
  }
}
