import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

/// The phone's player: remembers what it was told, and is silent.
class SilentPlayer implements AudioPlayer {
  final List<String> did = [];
  final ended = StreamController<void>.broadcast();
  final places = StreamController<Duration>.broadcast();

  /// Set to keep a clip loading until the test lets it.
  Completer<void>? loading;
  bool broken = false;
  Source? last;

  @override
  PlayerState state = PlayerState.stopped;
  @override
  Stream<PlayerState> get onPlayerStateChanged => const Stream.empty();
  @override
  Stream<void> get onPlayerComplete => ended.stream;
  @override
  Stream<Duration> get onPositionChanged => places.stream;
  @override
  Stream<Duration> get onDurationChanged => const Stream.empty();

  @override
  Future<void> play(Source source,
      {double? volume, double? balance, AudioContext? ctx, Duration? position, PlayerMode? mode}) async {
    await loading?.future;
    if (broken) throw Exception('no such recording');
    last = source;
    did.add('play ${source is UrlSource ? source.url : 'clip'}');
  }

  @override
  Future<void> pause() async => did.add('pause');
  @override
  Future<void> resume() async => did.add('resume');
  @override
  Future<void> stop() async {}
  @override
  Future<void> setPlaybackRate(double playbackRate) async {}
  @override
  Future<void> dispose() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  List<String> get played => [for (final d in did) if (d.startsWith('play ')) d.substring(5)];
}
