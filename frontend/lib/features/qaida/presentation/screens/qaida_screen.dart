import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../routes/route_names.dart';
import '../../../../shared/ui/ornaments.dart';
import '../../../../shared/widgets/animated/arriving.dart';
import '../../../../shared/widgets/feedback/app_snackbar.dart';
import '../../../../shared/widgets/loading/shimmer_placeholder.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../data/qaida_content.dart';
import '../../data/qaida_service.dart';
import 'qaida_lesson_screen.dart' show readyDrawings;

/// The Noorani Qaida: its lessons in the order of the book, stage by stage,
/// each opening when the one before it reaches 80%.
class QaidaScreen extends StatefulWidget {
  const QaidaScreen({super.key});

  @override
  State<QaidaScreen> createState() => _QaidaScreenState();
}

class _QaidaScreenState extends State<QaidaScreen> {
  final _service = QaidaService.instance;
  late final Future<QaidaContent> _content = QaidaContent.load();

  @override
  void initState() {
    super.initState();
    readyDrawings(context);
    _service.loadProgress();
    _service.refreshAudio();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Noorani Qaida')),
      body: FutureBuilder<QaidaContent>(
        future: _content,
        builder: (context, snap) {
          final content = snap.data;
          if (content == null) return const ShimmerSurahList(itemCount: 7);
          return ListenableBuilder(
            listenable: _service,
            builder: (context, _) {
              final current = _service.current(content);
              final waiting = content.lessons.where((l) => _service.audioKnown && _service.scored(l).isEmpty).length;
              return ArrivingList(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, AppSpacing.xs, AppSpacing.screenPadding, AppSpacing.xl),
                  children: [
                    Text('Lessons in the order of the book. Pass one at 80% to open the next.',
                        style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary)),
                    if (_service.audioUnreachable) ...[
                      const SizedBox(height: AppSpacing.md),
                      _Note(
                        icon: Icons.cloud_off_rounded,
                        text: "The server could not be reached, so the Qari's recordings cannot play and nothing can be "
                            'checked. The lessons and visuals still work.',
                      ),
                    ] else if (waiting > 0) ...[
                      const SizedBox(height: AppSpacing.md),
                      _Note(
                        icon: Icons.mic_none_rounded,
                        text: "The Qari's recordings for $waiting lesson${waiting == 1 ? '' : 's'} have not been added yet. "
                            "Those lessons can be read and seen, but not checked, and they don't hold the next one back.",
                      ),
                    ],
                    for (final stage in content.stages) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.xs),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Expanded(child: Text(stage.title, style: textTheme.titleMedium?.copyWith(color: AppColors.goldInk))),
                            Text(stage.label, style: textTheme.labelMedium?.copyWith(color: AppColors.textSecondary)),
                          ],
                        ),
                      ),
                      for (final lesson in stage.lessons)
                        Arriving(
                          index: content.lessons.indexOf(lesson),
                          child: _LessonRow(
                            lesson: lesson,
                            open: _service.isOpen(content, lesson),
                            isCurrent: lesson == current,
                            accuracy: _service.accuracy(lesson),
                            scored: _service.scored(lesson).length,
                            onTap: () {
                              if (_service.isOpen(content, lesson)) {
                                context.push(RoutePaths.qaidaLessonPath(lesson.id));
                              } else {
                                final before = content.lessons[content.lessons.indexOf(lesson) - 1];
                                AppSnackbar.show(context, 'Opens when ${before.title} reaches 80%.');
                              }
                            },
                          ),
                        ),
                    ],
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Note({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.mdRadius,
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary))),
        ],
      ),
    );
  }
}

class _LessonRow extends StatelessWidget {
  final QaidaLesson lesson;
  final bool open;
  final bool isCurrent;
  final double? accuracy;
  final int scored;
  final VoidCallback onTap;
  const _LessonRow({
    required this.lesson,
    required this.open,
    required this.isCurrent,
    required this.accuracy,
    required this.scored,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final a = accuracy;
    final done = a != null && a >= qaidaLessonPass;
    final status = !open
        ? null
        : a == null
            ? 'Not checked yet'
            : '${(a * scored).round()} of $scored matched';
    final number = lesson.number;
    return Semantics(
      button: true,
      label: '${lesson.title}. ${lesson.subtitle}.${open ? '' : ' Locked.'}${status == null ? '' : ' $status.'}',
      excludeSemantics: true,
      child: Material(
        color: isCurrent && open ? AppColors.primarySurface : Colors.transparent,
        borderRadius: AppRadii.mdRadius,
        child: InkWell(
          borderRadius: AppRadii.mdRadius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                RosetteBadge(
                  size: 34,
                  stroke: open ? AppColors.gold : AppColors.border,
                  fill: open && (isCurrent || done) ? AppColors.goldWash : AppColors.surface,
                  child: Text(
                    number == null ? 'م' : '$number',
                    style: number == null
                        ? AppTypography.arabicWord(fontSize: 15, color: open ? AppColors.goldInk : AppColors.textMuted, weight: FontWeight.w700)
                            .copyWith(height: 1.1)
                        : AppTypography.numeric(fontSize: 13, color: open ? AppColors.goldInk : AppColors.textMuted),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(lesson.title,
                          style: textTheme.titleSmall?.copyWith(color: open ? AppColors.textPrimary : AppColors.textSecondary)),
                      Text(
                        status == null ? lesson.subtitle : '${lesson.subtitle} · $status',
                        style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (!open)
                  Icon(Icons.lock_outline_rounded, size: 20, color: AppColors.textMuted)
                else if (isCurrent)
                  Container(
                    height: 32,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: AppColors.primary, borderRadius: AppRadii.pillRadius),
                    child: Text(a == null && !QaidaService.instance.started ? 'Start' : 'Continue',
                        style: textTheme.labelMedium?.copyWith(color: AppColors.textOnPrimary)),
                  )
                else if (done)
                  Icon(Icons.check_circle_rounded, size: 22, color: AppColors.emerald)
                else
                  Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
