import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../models/coach.dart';
import '../../../../models/tajweed_error.dart';
import '../../../../routes/route_names.dart';
import '../../../../services/coach_service.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/ui/mushaf_text.dart';
import '../../../../shared/widgets/buttons/outlined_app_button.dart';
import '../../../../shared/widgets/buttons/primary_button.dart';
import '../../../../shared/widgets/loading/shimmer_placeholder.dart';
import '../../../../shared/widgets/states/error_state_widget.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import 'coach_parts.dart';
import 'practice.dart';

/// How a lesson opens: what the teacher remembers, and what comes now.
String greetingFor(TeacherLesson lesson) {
  final n = lesson.words.length;
  switch (lesson.kind) {
    case LessonKind.starter:
      return 'None of your recitations has a word to put right yet, so we start with ${n == 1 ? '1 word' : '$n words'} whose letters are easy to mix up.';
    case LessonKind.cleared:
      return 'You have put right every word that was flagged. Here ${n == 1 ? 'is 1 word' : 'are $n words'} with hard letters, to keep them sharp.';
    case LessonKind.mistakes:
      final words = lesson.left == 1 ? '1 word' : '${lesson.left} words';
      final waiting = lesson.left == 1 ? 'is' : 'are';
      final rule = lesson.rule;
      final most = rule == null || lesson.ruleCount < 2 ? '' : ', ${lesson.ruleCount} of them for ${rule.label.toLowerCase()}';
      return '$words from your recitations $waiting still to put right$most.'
          '${lesson.left > n ? ' We take $n now.' : ''}';
  }
}

/// Why this word: what went wrong, and how often.
String? reasonFor(LessonWord w) {
  if (w.times == 0) return w.letter.isEmpty ? null : 'For the letter ${w.letter}';
  final often = w.times == 1 ? 'Flagged once' : 'Flagged ${w.times} times';
  if (w.letter.isNotEmpty && w.said.isNotEmpty) return '$often: ${w.letter} was heard as ${w.said}';
  final rule = w.rule;
  return rule == null ? often : '$often for ${rule.label.toLowerCase()}';
}

/// Rattil's teacher: takes the learner's own flagged words one at a time, plays
/// the Qari, shows where it is said, and listens until it is right.
class TeacherScreen extends StatefulWidget {
  /// Tests bring their own.
  final CoachService? service;
  final VoiceTake? mic;
  final ClipPlayer? player;
  const TeacherScreen({super.key, this.service, this.mic, this.player});

  @override
  State<TeacherScreen> createState() => _TeacherScreenState();
}

class _TeacherScreenState extends State<TeacherScreen> {
  late final CoachService _service = widget.service ?? Services.coach;
  TeacherLesson? _lesson;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _lesson = null;
      _failure = null;
    });
    try {
      // FLOW-RATTIL U1 [Frontend]: Ustad ka safha khulte hi server se sabaq mangna.
      //   Agla: U2, teacher.py
      final lesson = await _service.lesson();
      if (mounted) setState(() => _lesson = lesson);
    } on AppException catch (e) {
      if (mounted) setState(() => _failure = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lesson = _lesson;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Ustad')),
      body: _failure != null
          ? ErrorStateWidget(title: 'The lesson could not be opened', message: _failure!, onRetry: _load)
          : lesson == null
              ? const ShimmerCoachPage()
              : PractisePages(
                  key: ObjectKey(lesson),
                  steps: [
                    for (final w in lesson.words)
                      WordStep(w, _service,
                          caption: [?reasonFor(w), '${surahName(w.surah)} ${w.surah}:${w.ayah}'].join('  ·  ')),
                  ],
                  opening: greetingFor(lesson),
                  summary: (right) => _summary(lesson, right),
                  onBuildUp: (step, letter) =>
                      context.push(RoutePaths.letterStepsPath(letter), extra: (step as WordStep).word),
                  onCompare: (letter, heard) => context.push(RoutePaths.letterPairPath(letter, heard)),
                  mic: widget.mic,
                  player: widget.player,
                ),
    );
  }

  Widget _summary(TeacherLesson lesson, Set<int> right) {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.screenPadding),
      children: [
        Text('${right.length} of ${lesson.words.length} words right', style: textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          right.length == lesson.words.length
              ? 'I will not ask for these again unless they are flagged in a new recitation.'
              : 'The rest will come back in your next lesson.',
          style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.5),
        ),
        const SizedBox(height: AppSpacing.lg),
        for (final (i, w) in lesson.words.indexed)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.divider))),
            child: Row(
              children: [
                Icon(
                  right.contains(i) ? Icons.check_circle_outline_rounded : Icons.replay_rounded,
                  color: right.contains(i) ? AppColors.success : AppColors.goldInk,
                  size: 20,
                  semanticLabel: right.contains(i) ? 'Right' : 'To practise',
                ),
                const SizedBox(width: 12),
                Expanded(child: Text('${surahName(w.surah)} ${w.surah}:${w.ayah}', style: textTheme.bodyMedium)),
                Text(mushaf(w.word), textDirection: TextDirection.rtl, style: AppTypography.quran(fontSize: 24, height: 1.7)),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: 'Another round', onPressed: _load),
        const SizedBox(height: 10),
        OutlinedAppButton(label: 'Done', onPressed: () => Navigator.of(context).maybePop()),
      ],
    );
  }
}
