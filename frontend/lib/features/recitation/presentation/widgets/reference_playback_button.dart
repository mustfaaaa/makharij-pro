import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../../services/api_client.dart';
import '../../../../shared/ui/action_styles.dart';

/// Plays a reference Qari saying the same word the reciter was marked on.
///
/// Being told an elongation was short is worth far more beside the sound of it
/// done properly, and it is what turns a verdict into something the reciter can
/// check rather than take on trust. Paired with "Hear yourself", the screen
/// stops arguing and simply shows both.
///
/// The server holds a few surahs and fetches any other ayah when it is first
/// asked for. When that fails the button stays and says so: one that vanished
/// under the finger looked like a fault, and could not be tried again.
class ReferencePlaybackButton extends StatefulWidget {
  final int surahNumber;
  final int ayahNumber;
  final int wordIndex;
  final String qariId;

  const ReferencePlaybackButton({
    super.key,
    required this.surahNumber,
    required this.ayahNumber,
    required this.wordIndex,
    // Not As-Sudais, whom the Qaida uses: he reads the madd before the next
    // word's hamza with two counts, as he may, while this app asks for four.
    this.qariId = 'alafasy',
    this.fetch,
  });

  /// Gets the clip, or null when it cannot be had. Tests supply their own.
  final Future<Uint8List?> Function(String path)? fetch;

  @override
  State<ReferencePlaybackButton> createState() => _ReferencePlaybackButtonState();
}

class _ReferencePlaybackButtonState extends State<ReferencePlaybackButton> {
  final AudioPlayer _player = AudioPlayer();
  static const _client = ApiClient();

  Uint8List? _audio;
  bool _loading = false;
  bool _playing = false;
  bool _failed = false;

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _play() async {
    setState(() => _playing = true);

    // Fetched on first press, not on build: a results screen can list a dozen
    // flagged words, and pre-loading a clip for each would be a dozen requests
    // for audio the reciter may never ask to hear.
    if (_audio == null) {
      setState(() => _loading = true);
      final bytes = await (widget.fetch ?? _client.getBytes)(
        '/api/v1/rattil/word?surah=${widget.surahNumber}&ayah=${widget.ayahNumber}'
        '&word_index=${widget.wordIndex}&index_base=display&qari_id=${widget.qariId}',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _audio = bytes;
        _failed = bytes == null;
      });
      if (bytes == null) {
        setState(() => _playing = false);
        return;
      }
    }

    try {
      await _player.play(BytesSource(_audio!));
      await _player.onPlayerComplete.first;
    } catch (_) {
      // Playback is a convenience; a device that refuses it must not break the
      // results screen.
    }
    if (mounted) setState(() => _playing = false);
  }

  @override
  Widget build(BuildContext context) {
    final label = _loading
        ? 'Loading…'
        : _playing
            ? 'Playing…'
            : _failed
                ? 'Qari not loaded. Try again'
                : 'Hear the Qari';
    return TextButton.icon(
      onPressed: _playing || _loading ? null : _play,
      icon: Icon(
        _playing
            ? Icons.graphic_eq_rounded
            : _failed
                ? Icons.refresh_rounded
                : Icons.record_voice_over_outlined,
        size: 18,
      ),
      label: Text(label),
      style: ActionStyles.listen,
    );
  }
}
