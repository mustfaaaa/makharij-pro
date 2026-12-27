import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../dummy/dummy_surahs.dart';
import '../../../../models/coach.dart';
import '../../../../services/coach_service.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../shared/ui/mushaf_text.dart';
import '../../../../shared/widgets/buttons/outlined_app_button.dart';
import '../../../../shared/widgets/buttons/primary_button.dart';
import '../../../../shared/widgets/feedback/app_bottom_sheet.dart';
import '../../../../shared/widgets/loading/shimmer_placeholder.dart';
import '../../../../shared/widgets/states/error_state_widget.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import 'coach_parts.dart';

/// The second recogniser hears at most 28.9 s at once.
const _longestTake = Duration(seconds: 28);

/// Questions in one round.
const _round = 5;

/// What was made of an answer, in a sentence. Only words that were clearly not
/// heard are called missing; how well they were said is not judged here.
(String, LineTone) remarkOn(List<Recalled> marks, List<String> words) {
  String list(Recalled r) => [for (final (i, m) in marks.indexed) if (m == r) words[i]].join(' ، ');
  final said = marks.where((m) => m == Recalled.said).length;
  final missed = marks.where((m) => m == Recalled.missed).length;
  final unclear = marks.length - said - missed;
  if (said == marks.length) return ('Every word was there.', LineTone.good);
  if (said * 3 < marks.length) {
    return ('I could not match that with these words. Listen to the Qari, then try again.', LineTone.again);
  }
  if (missed > 0) {
    return ('${missed == 1 ? 'One word was' : '$missed words were'} not heard: \u2068${list(Recalled.missed)}\u2069', LineTone.again);
  }
  return ('Nothing was left out. ${unclear == 1 ? 'One word was' : '$unclear words were'} not clear: \u2068${list(Recalled.unclear)}\u2069',
      LineTone.plain);
}

/// Rattil's examiner, for what is known by heart: the Qari begins an ayah, the
/// learner goes on, and the words left out are shown.
class ExaminerScreen extends StatefulWidget {
  /// Who recites the beginning.
  final String qariId;

  /// Tests bring their own.
  final CoachService? service;
  final VoiceTake? mic;
  final ClipPlayer? player;
  const ExaminerScreen({super.key, this.qariId = 'alafasy', this.service, this.mic, this.player});

  @override
  State<ExaminerScreen> createState() => _ExaminerScreenState();
}

class _ExaminerScreenState extends State<ExaminerScreen> {
  late final CoachService _service = widget.service ?? Services.coach;
  late final VoiceTake _mic = widget.mic ?? VoiceTake();
  late final ClipPlayer _player = widget.player ?? ClipPlayer();

  int? _surah;
  bool _loading = false;
  String? _failure;
  ExamQuestion? _question;
  int _total = 0;
  final Set<int> _asked = {};
  bool _over = false;

  TakePhase _phase = TakePhase.idle;
  List<Recalled>? _marks;
  bool _shown = false;
  String? _trouble;
  bool _playing = false;

  /// Which recital is the last one asked for: the one of the question before is
  /// still ending as the next question is up, and used to silence it.
  int _recital = 0;
  bool _opening = false;

  /// First answers only: a second try after hearing the words is practice.
  int _words = 0;
  int _wordsSaid = 0;
  bool _counted = false;

  @override
  void dispose() {
    _mic.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _begin(int surah) async {
    _surah = surah;
    _asked.clear();
    _words = _wordsSaid = 0;
    _over = false;
    await _next();
  }

  Future<void> _next() async {
    _recital++;
    _playing = false;
    await _player.stop();
    if (!mounted) return;
    if (_asked.length >= _round) return setState(() => _over = true);
    setState(() {
      _loading = true;
      _failure = null;
      _question = null;
    });
    try {
      // FLOW-RATTIL M1 [Frontend]: Mumtahin ka sawal mangna: Qari kahan tak parhega, user kahan se.
      //   Agla: M2, examiner.py
      final turn = await _service.question(_surah!, asked: _asked);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _total = turn.total < _round ? turn.total : _round;
        _question = turn.question;
        _over = turn.question == null;
        _marks = null;
        _shown = _counted = false;
        _trouble = null;
        _phase = TakePhase.idle;
        if (turn.question != null) _asked.add(turn.question!.rest.ayah);
      });
      if (turn.question != null) _recite(turn.question!.cue);
    } on AppException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failure = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failure = 'Try again in a moment.';
        });
      }
    }
  }

  Future<void> _recite(AyahPart part) async {
    if (_playing || _opening || _phase != TakePhase.idle) return;
    final recital = ++_recital;
    setState(() => _playing = true);
    final clip = await _service.qari(widget.qariId, _surah!, part.ayah, part.first, count: part.words.length);
    if (!mounted || recital != _recital) return;
    if (clip == null) {
      _trouble = 'The Qari could not be loaded. The words are above, so you can go on from them.';
    } else if (!_opening && _phase == TakePhase.idle) {
      try {
        await _player.play(clip);
      } catch (_) {
        // The words are on the page too.
      }
    }
    if (mounted && recital == _recital) setState(() => _playing = false);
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
      if (!started) return;
      _phase = TakePhase.recording;
      // From memory: what an earlier answer uncovered is covered again.
      _marks = null;
      _shown = false;
    });
  }

  Future<void> _send() async {
    if (_phase != TakePhase.recording) return;
    setState(() => _phase = TakePhase.checking);
    final pcm = await _mic.stop();
    ExamAnswer? answer;
    String? trouble;
    if (pcm.length < VoiceTake.sampleRate) {
      trouble = 'That was too short to hear. Recite the rest, then tap when done.';
    } else {
      try {
        // FLOW-RATTIL M3 [Frontend]: User ne yaad se jo parha, woh check ke liye bhejna.
        //   Agla: M4, examiner.py
        answer = await _service.answer(_surah!, _question!.rest, pcm);
        if (answer.words == null) trouble = answer.message;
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
      final marks = answer?.words;
      if (marks == null) return;
      _marks = marks;
      _count(marks.where((m) => m == Recalled.said).length);
    });
    if (_marks != null && _marks!.every((m) => m == Recalled.said)) HapticFeedback.lightImpact();
  }

  void _count(int said) {
    if (_counted) return;
    _counted = true;
    _words += _question!.rest.words.length;
    _wordsSaid += said;
  }

  void _show() => setState(() {
        _shown = true;
        _count(0);
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text(_surah == null ? 'Mumtahin' : surahName(_surah!))),
      body: _failure != null
          ? ErrorStateWidget(title: 'The question could not be loaded', message: _failure!, onRetry: _next)
          : _surah == null
              ? _choose()
              : _loading
                  ? const ShimmerCoachPage()
                  : _over
                      ? _summary()
                      : _questionPage(_question!),
    );
  }

  // ── What is known by heart ────────────────────────────────────────────────

  static const _known = [1, 114, 113, 112, 111, 110, 109, 108, 107, 106, 105, 103, 97, 95, 93, 67];

  Widget _choose() {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.screenPadding),
      children: [
        Text('Which surah do you know by heart?', style: textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          'The Qari begins an ayah and stops. You go on from memory, and see which words were left out.',
          style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.5),
        ),
        const SizedBox(height: AppSpacing.lg),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final n in _known)
              ActionChip(label: Text(surahName(n)), onPressed: () => _begin(n), materialTapTargetSize: MaterialTapTargetSize.padded),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        OutlinedAppButton(label: 'Another surah', icon: Icons.menu_book_outlined, onPressed: _another),
      ],
    );
  }

  Future<void> _another() async {
    final picked = await AppBottomSheet.show<int>(
      context,
      title: 'Choose a surah',
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: ListView.builder(
          itemCount: dummySurahs.length,
          itemBuilder: (context, i) {
            final s = dummySurahs[i];
            return ListTile(
              contentPadding: EdgeInsets.zero,
              leading: SizedBox(width: 28, child: Text('${s.number}', style: Theme.of(context).textTheme.bodySmall)),
              title: Text(s.nameEnglish),
              trailing: Text(s.nameArabic, textDirection: TextDirection.rtl, style: AppTypography.arabicWord(fontSize: 18)),
              onTap: () => Navigator.of(context).pop(s.number),
            );
          },
        ),
      ),
    );
    if (picked != null) await _begin(picked);
  }

  // ── A question ────────────────────────────────────────────────────────────

  Widget _questionPage(ExamQuestion q) {
    final textTheme = Theme.of(context).textTheme;
    final marks = _marks;
    final answered = marks != null || _shown;
    final (line, tone) = _trouble != null
        ? (_trouble!, LineTone.plain)
        : marks != null
            ? remarkOn(marks, q.rest.words)
            : (null, LineTone.plain);
    final sameAyah = q.cue.ayah == q.rest.ayah;
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: ValueKey(_asked.length),
            padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 8, AppSpacing.screenPadding, AppSpacing.lg),
            children: [
              RoundProgress(total: _total, current: _asked.length - 1),
              const SizedBox(height: AppSpacing.lg),
              Text(sameAyah ? 'Ayah ${q.cue.ayah}' : 'Ayah ${q.cue.ayah}, then ${q.rest.ayah}', style: textTheme.titleSmall),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: AppRadii.lgRadius,
                  border: Border.all(color: AppColors.border),
                ),
                child: Wrap(
                  textDirection: TextDirection.rtl,
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 2,
                  children: [
                    for (final word in q.cue.words) Text(mushaf(word), textDirection: TextDirection.rtl, style: AppTypography.quran(fontSize: 28)),
                    for (final (i, word) in q.rest.words.indexed)
                      _RecalledWord(
                        word: word,
                        mark: marks?[i],
                        shown: _shown || marks != null,
                        // Read out once for all of them.
                        coverLabel: i == 0 ? '${q.rest.words.length} covered words' : null,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: _playing || _phase != TakePhase.idle ? null : () => _recite(answered ? q.rest : q.cue),
                    icon: Icon(_playing ? Icons.graphic_eq_rounded : Icons.record_voice_over_outlined, size: 18),
                    label: Text(_playing
                        ? 'The Qari recites'
                        : answered
                            ? 'Hear the rest'
                            : 'Hear it again'),
                    style: ActionStyles.listen,
                  ),
                  if (!answered && _phase == TakePhase.idle)
                    TextButton(onPressed: _show, style: ActionStyles.quiet, child: const Text('Show me the words')),
                ],
              ),
            ],
          ),
        ),
        CoachDock(
          children: [
            if (line != null) ...[CoachLine(line, tone: tone), const SizedBox(height: 10)],
            if (answered && _phase == TakePhase.idle) ...[
              PrimaryButton(label: _asked.length >= _total ? 'Finish' : 'Next', onPressed: _next),
              TextButton(onPressed: _tapMic, style: ActionStyles.quiet, child: const Text('Say it again from memory')),
            ] else
              TakeButton(phase: _phase, idleLabel: 'Go on from here', onTap: _tapMic),
          ],
        ),
      ],
    );
  }

  Widget _summary() {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.screenPadding),
      children: [
        Text(_total == 0 ? 'No questions here' : '$_wordsSaid of $_words words remembered', style: textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          _total == 0
              ? 'The ayat of ${surahName(_surah!)} are too long to be asked in halves. Choose another surah.'
              : 'Counted on your first try at each ayah. Only whether a word was said is checked here; for how it was said, recite the surah from the Quran page.',
          style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.5),
        ),
        const SizedBox(height: AppSpacing.lg),
        if (_total > 0) ...[
          PrimaryButton(label: 'Another round', onPressed: () => _begin(_surah!)),
          const SizedBox(height: 10),
        ],
        OutlinedAppButton(label: 'Choose another surah', onPressed: () => setState(() => _surah = null)),
      ],
    );
  }
}

/// A word the learner has to bring: covered until the answer is in.
class _RecalledWord extends StatelessWidget {
  final String word;
  final Recalled? mark;
  final bool shown;
  final String? coverLabel;
  const _RecalledWord({required this.word, required this.mark, required this.shown, this.coverLabel});

  @override
  Widget build(BuildContext context) {
    if (!shown) {
      return Semantics(
        container: coverLabel != null,
        label: coverLabel,
        child: Container(
          width: 40,
          height: 10,
          margin: const EdgeInsets.symmetric(vertical: 26),
          decoration: BoxDecoration(color: AppColors.goldWash, borderRadius: AppRadii.pillRadius),
        ),
      );
    }
    final (ink, under) = switch (mark) {
      Recalled.missed => (AppColors.error, AppColors.error),
      Recalled.unclear => (AppColors.textSecondary, AppColors.borderStrong),
      Recalled.said => (AppColors.success, null),
      null => (AppColors.textPrimary, null),
    };
    return Semantics(
      container: true,
      label: switch (mark) {
        Recalled.missed => '$word, not heard',
        Recalled.unclear => '$word, not clear',
        _ => word,
      },
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(border: under == null ? null : Border(bottom: BorderSide(color: under, width: 2))),
        child: Text(mushaf(word), textDirection: TextDirection.rtl, style: AppTypography.quran(fontSize: 28, color: ink)),
      ),
    );
  }
}
