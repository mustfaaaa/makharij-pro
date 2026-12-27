import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../data/letter_facts.dart';
import '../../../../models/coach.dart';
import '../../../../models/sound_time.dart';
import '../../../../services/coach_service.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../shared/ui/mushaf_text.dart';
import '../../../../shared/widgets/buttons/primary_button.dart';
import '../../../../shared/widgets/makhraj/makhraj_head.dart';
import '../../../../shared/widgets/voice_wave.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../../qaida/data/qaida_content.dart';
import '../../../qaida/data/qaida_service.dart';
import 'coach_parts.dart';

/// Whose word the teacher plays: the one the server puts around a take when it
/// judges it (backend/app/one_word.py).
const _qariId = 'alafasy';

/// Something left for another day after this many takes that were not right.
const _tries = 3;

/// Long enough for three syllables with a breath either side.
const _longestTake = Duration(seconds: 10);

/// What the teacher says to a take. Never "wrong" unless the check was sure.
(String, LineTone) replyTo(WordCheck check, {required int misses, String unit = 'word'}) => switch (check.outcome) {
      WordOutcome.right => ('That was right.', LineTone.good),
      WordOutcome.notYet when misses >= _tries => (
          '${check.message.isEmpty ? 'Not yet.' : check.message} We will come back to this $unit another day.',
          LineTone.again,
        ),
      WordOutcome.notYet => (
          '${check.message.isEmpty ? 'Not yet.' : check.message} Listen to the Qari, then say it again.',
          LineTone.again,
        ),
      WordOutcome.unsure when check.isHint && check.message.isNotEmpty => (
          'Almost. ${check.message} Say it once more.',
          LineTone.again,
        ),
      WordOutcome.unsure => ('I could not tell for sure. Say it once more, clearly.', LineTone.plain),
      WordOutcome.another => (
          check.message.isEmpty ? 'That sounded like a different word. Say only this one.' : check.message,
          LineTone.plain,
        ),
      WordOutcome.notHeard => (
          check.message.isEmpty ? 'Nothing was heard. Say it close to the phone.' : check.message,
          LineTone.plain,
        ),
    };

/// One thing to say after the Qari: a word of the Quran, or an item of the Qaida.
abstract class PractiseStep {
  const PractiseStep();
  String get text;

  /// [text] as it is drawn in [style].
  String get shown => mushaf(text);

  String? get caption;

  /// The letter it is practised for; empty when there is none.
  String get letter;
  TextStyle get style => AppTypography.quran(fontSize: 46, height: 1.9);

  Future<Uint8List?> clip();
  Future<WordCheck> check(Uint8List pcm, {required bool again});
}

class WordStep extends PractiseStep {
  final LessonWord word;
  final CoachService service;
  @override
  final String? caption;
  const WordStep(this.word, this.service, {this.caption});

  @override
  String get text => word.word;
  @override
  String get letter => word.letter;
  @override
  Future<Uint8List?> clip() => service.qari(_qariId, word.surah, word.ayah, word.wordIndex, shown: true);
  @override
  Future<WordCheck> check(Uint8List pcm, {required bool again}) => service.checkWord(word, pcm, again: again);
}

/// The only kind with the makhraj drawing: a letter or two at a time can be
/// followed on it, a word of the Quran goes by too fast.
class QaidaStep extends PractiseStep {
  final QaidaItem item;
  final QaidaService service;
  @override
  final String letter;
  @override
  final String? caption;
  const QaidaStep(this.item, this.service, {required this.letter, this.caption});

  @override
  String get text => item.text;
  @override
  String get shown => item.text;
  @override
  TextStyle get style => AppTypography.qaidaItem(standingMarks: item.usesStandingMarks, fontSize: 46);
  @override
  Future<Uint8List?> clip() => service.clip(item);

  /// The Qaida's own check, which also counts in the Qaida's progress.
  @override
  Future<WordCheck> check(Uint8List pcm, {required bool again}) async {
    final c = await service.compare(item, pcm);
    final outcome = c.compared
        ? (c.passed ? WordOutcome.right : WordOutcome.notYet)
        : switch (c.reason) {
            'unsure' => WordOutcome.unsure,
            'more' => WordOutcome.another,
            _ => WordOutcome.notHeard,
          };
    return WordCheck(outcome, message: c.message ?? '');
  }
}

/// Takes [steps] one at a time: the Qari says it, the learner says it, and is
/// told what was heard. For the Qaida's, the drawing moves with the Qari.
class PractisePages extends StatefulWidget {
  final List<PractiseStep> steps;

  /// What is said before the first of them.
  final String opening;

  /// "word", or "step": what "Next" and "Leave" speak of.
  final String unit;

  /// After the last one, with the places of those said right.
  final Widget Function(Set<int> right) summary;

  /// Offered when a letter is not coming: [onBuildUp] takes it from the Qaida,
  /// [onCompare] puts it beside the one that was heard.
  final void Function(PractiseStep step, String letter)? onBuildUp;
  final void Function(String letter, String heard)? onCompare;
  final VoiceTake? mic;
  final ClipPlayer? player;
  const PractisePages({
    super.key,
    required this.steps,
    required this.opening,
    required this.summary,
    this.unit = 'word',
    this.onBuildUp,
    this.onCompare,
    this.mic,
    this.player,
  });

  @override
  State<PractisePages> createState() => _PractisePagesState();
}

class _PractisePagesState extends State<PractisePages> {
  late final VoiceTake _mic = widget.mic ?? VoiceTake();
  late final ClipPlayer _player = widget.player ?? ClipPlayer();

  int _index = 0;
  final Set<int> _right = {};

  TakePhase _phase = TakePhase.idle;
  WordCheck? _check;
  String? _trouble;
  int _misses = 0;

  Uint8List? _clip;
  List<SoundTime> _times = const [];
  bool _playing = false;
  bool _slow = false;
  bool _noClip = false;

  /// The clip's loudness, and how much of it has been heard: for a word of the
  /// Quran, which has this in place of the drawing.
  VoiceShape _shape = VoiceShape.of(null);
  final ValueNotifier<double> _heard = ValueNotifier(0);
  Timer? _clock;

  /// Which hearing is the last one asked for: an earlier one still ending leaves
  /// the page alone.
  int _hearing = 0;

  /// The microphone is being opened, which takes a moment: a second tap then
  /// opened it twice.
  bool _opening = false;

  PractiseStep get _step => widget.steps[_index];
  bool get _finished => _index >= widget.steps.length;
  bool get _over => _check?.outcome == WordOutcome.right || _misses >= _tries;

  @override
  void initState() {
    super.initState();
    _open(0);
  }

  @override
  void dispose() {
    _clock?.cancel();
    _mic.dispose();
    _player.dispose();
    _heard.dispose();
    super.dispose();
  }

  /// Puts a step up and lets the Qari say it.
  void _open(int index) {
    _hearing++;
    _clock?.cancel();
    _heard.value = 0;
    _player.stop();
    setState(() {
      _index = index;
      _check = null;
      _trouble = null;
      _misses = 0;
      _clip = null;
      _times = const [];
      _noClip = _playing = _slow = false;
      _phase = TakePhase.idle;
    });
    if (!_finished) _hear();
  }

  Future<void> _hear({bool slow = false}) async {
    if (_playing || _opening || _phase != TakePhase.idle) return;
    final hearing = ++_hearing;
    setState(() {
      _playing = true;
      _slow = slow;
    });
    var clip = _clip;
    if (clip == null) {
      // FLOW-RATTIL Q1 [Frontend]: Qaida ka harf aur us ki awaz ka waqt ek saath mangna.
      //   Agla: Q2, qaida.py
      final step = _step;
      final (Uint8List? sound, List<SoundTime> times) =
          await (step.clip(), step is QaidaStep ? step.service.times(step.item) : Future.value(const <SoundTime>[])).wait;
      if (!mounted || hearing != _hearing) return;
      clip = sound;
      setState(() {
        _clip = sound;
        _times = times;
        _shape = VoiceShape.of(sound);
        _noClip = sound == null;
      });
    }
    if (clip != null && !_opening && _phase == TakePhase.idle) {
      _clock?.cancel();
      _clock = Timer.periodic(const Duration(milliseconds: 40), (_) {
        final at = _player.position;
        if (at != null && _shape.seconds > 0) _heard.value = (at / _shape.seconds).clamp(0, 1);
      });
      try {
        await _player.play(clip, rate: slow ? 0.6 : 1);
      } catch (_) {
        // A phone that will not play the clip can still take the lesson.
      }
      if (!mounted || hearing != _hearing) return;
      _clock?.cancel();
      _heard.value = 0;
    }
    if (mounted && hearing == _hearing) setState(() => _playing = false);
  }

  Future<void> _tapMic() async {
    if (_phase == TakePhase.recording) return _send();
    if (_opening || _phase != TakePhase.idle) return;
    _opening = true;
    final bool started;
    try {
      await _player.stop();
      started = await _mic.start(limit: _longestTake, onLimit: _send);
    } catch (_) {
      if (mounted) setState(() => _trouble = 'The microphone could not be opened. Try again.');
      return;
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    if (started) HapticFeedback.selectionClick();
    setState(() {
      _trouble = started ? null : 'Allow the microphone for this app, then tap again.';
      if (started) _phase = TakePhase.recording;
    });
  }

  Future<void> _send() async {
    if (_phase != TakePhase.recording) return;
    setState(() => _phase = TakePhase.checking);
    final pcm = await _mic.stop();
    WordCheck? check;
    String? trouble;
    // Under half a second there is nothing to hear.
    if (pcm.length < VoiceTake.sampleRate) {
      check = const WordCheck(WordOutcome.notHeard, message: 'That was too short to hear. Say all of it, then tap when done.');
    } else {
      try {
        // FLOW-RATTIL U3 [Frontend]: User ka bola hua ek lafz check ke liye bhejna.
        //   Agla: U4, one_word.py
        check = await _step.check(pcm, again: _check?.isHint ?? false);
      } on AppException catch (e) {
        trouble = e.message;
      } catch (_) {
        trouble = couldNotCheck;
      }
    }
    if (!mounted) return;
    setState(() {
      _phase = TakePhase.idle;
      _trouble = trouble;
      if (check == null) return;
      _check = check;
      if (check.outcome == WordOutcome.right) _right.add(_index);
      if (check.outcome == WordOutcome.notYet) _misses++;
    });
    if (check?.outcome == WordOutcome.right) HapticFeedback.lightImpact();
    if (check?.outcome == WordOutcome.notYet && !_over) _hear();
  }

  @override
  Widget build(BuildContext context) {
    if (_finished) return widget.summary(_right);
    final textTheme = Theme.of(context).textTheme;
    final step = _step;
    final check = _check;
    final (line, tone) = _trouble != null
        ? (_trouble!, LineTone.plain)
        : check != null
            ? replyTo(check, misses: _misses, unit: widget.unit)
            : (null, LineTone.plain);
    final idle = _phase == TakePhase.idle;
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: ValueKey(_index),
            padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 8, AppSpacing.screenPadding, AppSpacing.lg),
            children: [
              RoundProgress(total: widget.steps.length, current: _index),
              const SizedBox(height: AppSpacing.md),
              if (_index == 0) ...[
                Text(widget.opening, style: textTheme.bodyLarge?.copyWith(height: 1.5)),
                const SizedBox(height: AppSpacing.md),
              ],
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(step.shown, textDirection: TextDirection.rtl, textAlign: TextAlign.center, style: step.style),
                ),
              ),
              if (step.caption != null) ...[
                const SizedBox(height: 6),
                Text(
                  step.caption!,
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              ListenRow(
                playing: _playing,
                slow: _slow,
                failed: _noClip,
                onHear: idle ? _hear : null,
                onSlow: idle ? () => _hear(slow: true) : null,
              ),
              const SizedBox(height: AppSpacing.md),
              if (step is! QaidaStep) ...[
                VoiceWave(shape: _shape, done: _heard, colour: AppColors.primary, height: 72),
                if (letterIds.containsKey(step.letter)) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Text(letterInWords(step.letter), textAlign: TextAlign.center, style: textTheme.bodyLarge?.copyWith(height: 1.6)),
                ],
              ],
              // Still while the learner speaks: the phone has the take to do.
              if (step is QaidaStep)
              TickerMode(
                enabled: _phase != TakePhase.recording,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340, maxHeight: 520),
                    child: Container(
                      decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: AppRadii.mdRadius),
                      padding: const EdgeInsets.all(6),
                      child: MakhrajHead(
                        scene: MakhrajScene.word,
                        word: step.text,
                        quran: step.item.quran != null,
                        reading: step.item.reading,
                        stopping: step.item.quran != null && _stops(_times),
                        voice: HeadVoice(times: _times, position: () => _player.position),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        CoachDock(
          children: [
            if (line != null) ...[CoachLine(line, tone: tone), const SizedBox(height: 10)],
            if (_over)
              PrimaryButton(
                label: _index + 1 == widget.steps.length ? 'Finish' : 'Next ${widget.unit}',
                onPressed: () => _open(_index + 1),
              )
            else
              TakeButton(phase: _phase, idleLabel: check == null ? 'Say it' : 'Say it again', onTap: _tapMic),
            if (check != null && idle) _ways(step, check),
          ],
        ),
      ],
    );
  }

  /// Other ways to the letter once it did not come, and the way past it.
  Widget _ways(PractiseStep step, WordCheck check) {
    final missed = check.outcome == WordOutcome.notYet || check.outcome == WordOutcome.unsure;
    final letter = letterIds.containsKey(check.sound) ? check.sound : step.letter;
    final heard = letterIds.containsKey(check.said) && check.said != letter ? check.said : null;
    final buildUp = widget.onBuildUp, compare = widget.onCompare;
    final ways = [
      if (missed && letter.isNotEmpty) ...[
        if (buildUp != null)
          TextButton(
            onPressed: () => _leaveFor(() => buildUp(step, letter)),
            style: ActionStyles.listen,
            child: Text('$letter from the Qaida'),
          ),
        if (compare != null && heard != null)
          TextButton(
            onPressed: () => _leaveFor(() => compare(letter, heard)),
            style: ActionStyles.listen,
            child: Text('$letter beside $heard'),
          ),
      ],
    ];
    return Padding(
      padding: EdgeInsets.only(top: ways.isEmpty ? 0 : 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        alignment: WrapAlignment.center,
        children: [
          ...ways,
          if (!_over)
            TextButton(
              onPressed: () => _open(_index + 1),
              style: ActionStyles.quiet,
              child: Text(ways.isEmpty ? 'Leave this ${widget.unit} for now' : 'Leave it'),
            ),
        ],
      ),
    );
  }

  void _leaveFor(VoidCallback go) {
    _player.stop();
    go();
  }
}

/// Whether the Qari stopped on the clip's last word: it then ends without the
/// vowel or the tanween that is written.
bool _stops(List<SoundTime> times) => times.isNotEmpty && times.last.vowelAt == null && times.last.letter != 'ن';
