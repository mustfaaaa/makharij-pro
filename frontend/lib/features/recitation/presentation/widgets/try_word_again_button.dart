import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../models/reattempt_outcome.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_spacing.dart';

/// Long enough for one word with a breath either side; short enough that a
/// forgotten recording stops on its own rather than running until the screen
/// is closed.
const _maxTake = Duration(seconds: 8);

/// FR-8/BR-5: another go at one word the analysis flagged.
///
/// This sits beside "I said it right", and the pair is deliberate. One says
/// *the app was wrong*; this one says *let me show you*. The reciter should
/// never have to pick the first just because the second is unavailable.
///
/// Trying again cannot cost anything. The backend only lets words that were
/// already flagged change, so a retake can lower the session's mistake count
/// and never raise it -- if this take is worse than the last, nothing happens.
/// That is not politeness, it is what makes the button safe to press: at a
/// measured 41.9% false-alarm rate, the person being asked to prove themselves
/// is often right.
class TryWordAgainButton extends StatefulWidget {
  final String? sessionId;
  final int surahNumber;
  final int ayahNumber;
  final int wordIndex;

  /// Called after every judged retake so the result screen immediately shows
  /// either the cleared flag or the latest rule/explanation.
  final ValueChanged<ReattemptOutcome>? onCompleted;

  const TryWordAgainButton({
    super.key,
    required this.sessionId,
    required this.surahNumber,
    required this.ayahNumber,
    required this.wordIndex,
    this.onCompleted,
  });

  @override
  State<TryWordAgainButton> createState() => _TryWordAgainButtonState();
}

enum _Phase { idle, opening, recording, sending, done }

class _TryWordAgainButtonState extends State<TryWordAgainButton> {
  final VoiceTake _take = VoiceTake();

  _Phase _phase = _Phase.idle;
  String? _message;
  bool _corrected = false;

  /// A take that never reached the server, to send again.
  Uint8List? _unsent;

  @override
  void dispose() {
    _take.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_phase != _Phase.idle) return;
    setState(() {
      _phase = _Phase.opening;
      _message = null;
      _unsent = null;
    });
    String? problem;
    try {
      // Stops itself, so a take left running does not silently become a
      // minute-long upload.
      if (!await _take.start(limit: _maxTake, onLimit: _stopAndSend)) {
        problem = 'Microphone permission is needed to try again.';
      }
    } catch (_) {
      problem = 'The microphone could not be opened. Close any app that is using it, and try again.';
    }
    if (!mounted) return;
    setState(() {
      _phase = problem == null ? _Phase.recording : _Phase.idle;
      _message = problem;
    });
  }

  Future<void> _stopAndSend() async {
    if (_phase != _Phase.recording) return;
    setState(() => _phase = _Phase.sending);
    final pcm = await _take.stop();
    // Half a second of PCM16 at 16 kHz. Below this there is nothing to hear,
    // and sending it would return a verdict drawn from silence.
    if (pcm.length < VoiceTake.sampleRate) {
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _message = 'That was too short to hear. Recite the whole word, then tap when done.';
        });
      }
      return;
    }

    await _send(pcm);
  }

  Future<void> _send(Uint8List pcm) async {
    final sessionId = widget.sessionId;
    if (!mounted || sessionId == null) return;
    setState(() {
      _phase = _Phase.sending;
      _message = null;
      _unsent = null;
    });
    try {
      final outcome = await Services.session.reattempt(
        sessionId: sessionId,
        surahNumber: widget.surahNumber,
        ayahNumber: widget.ayahNumber,
        wordIndex: widget.wordIndex,
        audioPcm: pcm,
      );
      if (!mounted) return;
      setState(() {
        _corrected = outcome.corrected.isNotEmpty;
        _phase = _corrected ? _Phase.done : _Phase.idle;
        _message = _outcomeMessage(outcome);
      });
      widget.onCompleted?.call(outcome);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.idle;
        // Not an answer about the take: the take itself is still good.
        if (e is! AppException || e.statusCode == null || e.statusCode! >= 500) _unsent = pcm;
        // What went wrong, when the server said: a take it could not hear was
        // blamed on the connection.
        _message =
            e is AppException ? e.message : 'That take could not be sent. Check your connection and try again.';
      });
    }
  }

  String _outcomeMessage(ReattemptOutcome outcome) {
    if (outcome.corrected.isNotEmpty) return 'That sounded right. The flag is cleared.';
    if (outcome.notReached.isNotEmpty) {
      // Not a verdict. Saying "still wrong" here would be the app inventing a
      // judgement out of a word it never heard.
      return 'That could not be judged. Say just this word, clearly, and try once more.';
    }
    return 'Not quite yet. Listen to the Qari, then try once more.';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.sessionId == null) return const SizedBox.shrink();

    final text = Theme.of(context).textTheme;
    final unsent = _unsent;
    final label = switch (_phase) {
      _Phase.idle => 'Try this word',
      _Phase.opening => 'Opening…',
      _Phase.recording => 'Tap when done',
      _Phase.sending => 'Checking…',
      _Phase.done => 'Cleared',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton.icon(
          onPressed: switch (_phase) {
            _Phase.idle => _start,
            _Phase.recording => _stopAndSend,
            _ => null,
          },
          icon: Icon(
            switch (_phase) {
              _Phase.recording => Icons.stop_circle_outlined,
              _Phase.done => Icons.check_circle_outline,
              _ => Icons.mic_none,
            },
            size: 18,
          ),
          label: Text(label),
          style: switch (_phase) {
            _Phase.opening => ActionStyles.pill(background: AppColors.container, foreground: AppColors.textSecondary),
            _Phase.recording => ActionStyles.pill(background: AppColors.error, foreground: AppColors.textOnAccent),
            _Phase.sending => ActionStyles.pill(background: AppColors.container, foreground: AppColors.textSecondary),
            _Phase.done => ActionStyles.pill(background: AppColors.successLight, foreground: AppColors.success),
            _ => ActionStyles.pill(background: AppColors.primary, foreground: AppColors.textOnPrimary),
          },
        ),
        if (unsent != null && _phase == _Phase.idle)
          TextButton.icon(
            onPressed: () => _send(unsent),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Send that take again'),
            style: ActionStyles.quiet,
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: AppSpacing.xs),
            child: Text(
              _message!,
              style: text.bodySmall?.copyWith(
                color: _corrected ? AppColors.success : AppColors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}
