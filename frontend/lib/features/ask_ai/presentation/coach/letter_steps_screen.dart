import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../data/letter_facts.dart';
import '../../../../models/coach.dart';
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
import '../../../qaida/data/qaida_content.dart';
import '../../../qaida/data/qaida_service.dart';
import 'coach_parts.dart';
import 'practice.dart';

/// [letter] in the Qaida's own order: its name, then with zabar, zer and pesh,
/// then with jazm. The Qaida has no lesson for a few of these.
List<(QaidaItem, String)> qaidaStepsFor(QaidaContent content, String letter) {
  final id = letterIds[letter];
  QaidaItem? item(String lesson, List<String> ids) {
    final items = content.lesson(lesson)?.items ?? const <QaidaItem>[];
    for (final wanted in ids) {
      for (final i in items) {
        if (i.id == wanted) return i;
      }
    }
    return null;
  }

  return [
    if (item('mufradaat', ['mufradaat-$id']) case final i?) (i, 'The letter by its name'),
    // The Qaida writes a hamza with its vowels on an alif.
    if (item('harakaat', ['harakaat-$id', if (letter == 'ء') 'harakaat-alif']) case final i?) (i, 'With zabar, zer and pesh'),
    if (item('jazm', ['jazm-$id', 'jazm-word-$id']) case final i?) (i, 'With jazm: no vowel of its own'),
  ];
}

/// One letter from the Qaida up to the Quran: said alone, with its vowels, with
/// jazm, and then in a word of the Quran -- the one it went wrong in, if any.
class LetterStepsScreen extends StatefulWidget {
  final String letter;
  final LessonWord? word;

  /// Tests bring their own.
  final CoachService? service;
  final QaidaService? qaida;
  final QaidaContent? content;
  final VoiceTake? mic;
  final ClipPlayer? player;
  const LetterStepsScreen({
    super.key,
    required this.letter,
    this.word,
    this.service,
    this.qaida,
    this.content,
    this.mic,
    this.player,
  });

  @override
  State<LetterStepsScreen> createState() => _LetterStepsScreenState();
}

class _LetterStepsScreenState extends State<LetterStepsScreen> {
  late final CoachService _service = widget.service ?? Services.coach;
  late final QaidaService _qaida = widget.qaida ?? QaidaService.instance;
  List<PractiseStep>? _steps;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _steps = null;
      _failure = null;
    });
    // FLOW-RATTIL U5 [Frontend]: Harf ki seerhi: Qaida se akela harf, phir harakaat, phir jazm, aur
    //   aakhir mein Quran ka lafz.
    final content = widget.content ?? await QaidaContent.load();
    if (!_qaida.audioKnown) await _qaida.refreshAudio();
    var word = widget.word;
    try {
      word ??= await _service.wordWith(widget.letter);
    } on AppException {
      // The Qaida's steps can be taken without it.
    }
    if (!mounted) return;
    final letter = widget.letter;
    final steps = <PractiseStep>[
      for (final (item, caption) in qaidaStepsFor(content, letter))
        if (_qaida.hasAudio(item)) QaidaStep(item, _qaida, letter: letter, caption: caption),
      if (word != null)
        WordStep(word, _service, caption: 'In the Quran  ·  ${surahName(word.surah)} ${word.surah}:${word.ayah}'),
    ];
    setState(() {
      if (steps.isEmpty) {
        _failure = "The Qari's recordings could not be reached. Check your connection.";
      } else {
        _steps = steps;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    final letter = widget.letter;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text('$letter  ${letterNames[letter] ?? ''}')),
      body: _failure != null
          ? ErrorStateWidget(title: 'The steps could not be opened', message: _failure!, onRetry: _load)
          : steps == null
              ? const ShimmerCoachPage()
              : PractisePages(
                  key: ObjectKey(steps),
                  steps: steps,
                  unit: 'step',
                  opening: steps.length == 1
                      ? 'Listen, then say it.'
                      : '$letter in ${steps.length} steps, from the letter alone to a word of the Quran.',
                  summary: (right) => _summary(steps, right),
                  onCompare: (letter, heard) => context.push(RoutePaths.letterPairPath(letter, heard)),
                  mic: widget.mic,
                  player: widget.player,
                ),
    );
  }

  Widget _summary(List<PractiseStep> steps, Set<int> right) {
    final textTheme = Theme.of(context).textTheme;
    final all = right.length == steps.length;
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.screenPadding),
      children: [
        Text('${right.length} of ${steps.length} steps right', style: textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(
          all
              ? 'You can say ${widget.letter} alone and in a word. Look out for it in your next recitation.'
              : 'Take the steps that are left once more, slowly, after the Qari.',
          style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary, height: 1.5),
        ),
        const SizedBox(height: AppSpacing.lg),
        for (final (i, step) in steps.indexed)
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
                Expanded(child: Text(step.caption ?? '', style: textTheme.bodyMedium)),
                const SizedBox(width: 12),
                Text(mushaf(step.text), textDirection: TextDirection.rtl, style: AppTypography.quran(fontSize: 24, height: 1.7)),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        PrimaryButton(label: all ? 'Done' : 'Take them again', onPressed: all ? () => Navigator.of(context).maybePop() : _load),
        if (!all) ...[
          const SizedBox(height: 10),
          OutlinedAppButton(label: 'Done', onPressed: () => Navigator.of(context).maybePop()),
        ],
      ],
    );
  }
}
