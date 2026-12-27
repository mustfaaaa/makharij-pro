import 'package:flutter/material.dart';

import '../../../../routes/growing_card.dart';
import '../../../../routes/route_names.dart';
import '../../../../shared/ui/geometric_pattern.dart';
import '../../../../shared/widgets/section_header.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../data/qaida_content.dart';
import '../../data/qaida_service.dart';

/// Home's way into the Noorani Qaida: "Start lesson 1" for someone new, and
/// the lesson they are on once they have begun.
class QaidaHomeCard extends StatefulWidget {
  const QaidaHomeCard({super.key});

  @override
  State<QaidaHomeCard> createState() => _QaidaHomeCardState();
}

class _QaidaHomeCardState extends State<QaidaHomeCard> {
  final _service = QaidaService.instance;
  late final Future<QaidaContent> _content = QaidaContent.load();

  @override
  void initState() {
    super.initState();
    _service.loadProgress();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: 'Learn to read', subtitle: 'Start from the letters'),
        const SizedBox(height: AppSpacing.md),
        FutureBuilder<QaidaContent>(
          future: _content,
          builder: (context, snap) => ListenableBuilder(
            listenable: _service,
            builder: (context, _) {
              final content = snap.data;
              final current = content == null ? null : _service.current(content);
              final started = _service.started && current != null;
              final action = !started
                  ? 'Start lesson 1'
                  : current.number != null
                      ? 'Continue lesson ${current.number}'
                      : 'Continue the mashq';
              return GrowingCard(
                builder: (context) => Semantics(
                  button: true,
                  label: 'Noorani Qaida. From single letters to Tajweed, in the order of the book. $action',
                  excludeSemantics: true,
                  child: Material(
                    color: AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadii.lgRadius,
                      side: BorderSide(color: AppColors.gold.withValues(alpha: 0.6)),
                    ),
                    child: InkWell(
                      borderRadius: AppRadii.lgRadius,
                      onTap: () => context.openFromCard(RoutePaths.qaida),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 84,
                                  height: 84,
                                  clipBehavior: Clip.antiAlias,
                                  decoration: BoxDecoration(
                                    color: AppColors.goldWash,
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(color: AppColors.gold.withValues(alpha: 0.45)),
                                  ),
                                  child: Stack(
                                    children: [
                                      Positioned.fill(child: GeometricPattern(color: AppColors.gold, opacity: 0.2, cellSize: 28)),
                                      Center(
                                        child: Text('ا ب ت',
                                            // A picture of three letters, not text to enlarge.
                                            textScaler: TextScaler.noScaling,
                                            textDirection: TextDirection.rtl,
                                            style: AppTypography.arabicWord(fontSize: 26, color: AppColors.goldInk, weight: FontWeight.w700)
                                                .copyWith(height: 1.2)),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Noorani Qaida', style: AppTypography.displayText(fontSize: 22, height: 1.25)),
                                      const SizedBox(height: 2),
                                      Text('From single letters to Tajweed, in the order of the book.',
                                          style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    content == null ? '' : '${content.stages.length} stages · Mashq after each',
                                    style: textTheme.labelMedium?.copyWith(color: AppColors.textSecondary),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 190),
                                  child: Container(
                                    constraints: const BoxConstraints(minHeight: 38),
                                    padding: const EdgeInsets.symmetric(horizontal: 14),
                                    decoration: BoxDecoration(color: AppColors.primary, borderRadius: AppRadii.pillRadius),
                                    child: Center(
                                      widthFactor: 1,
                                      heightFactor: 1,
                                      child: Text(action,
                                          maxLines: 2,
                                          textAlign: TextAlign.center,
                                          overflow: TextOverflow.ellipsis,
                                          style: textTheme.labelLarge?.copyWith(color: AppColors.textOnPrimary)),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
