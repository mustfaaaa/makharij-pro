import 'package:flutter/material.dart';

import '../../../../theme/app_colors.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../data/qaida_service.dart';

/// What the server found in a take: said right, which sound was not and what
/// was heard instead, or why the take was not scored.
class QaidaResult extends StatelessWidget {
  final QaidaComparison result;

  /// The best share this item has had, for a server that can only compare sound.
  final double? best;

  const QaidaResult({super.key, required this.result, this.best});

  @override
  Widget build(BuildContext context) {
    final r = result;
    final textTheme = Theme.of(context).textTheme;
    if (!r.compared) {
      return Text(r.message ?? 'That take could not be checked.', style: textTheme.titleSmall);
    }
    final quiet = textTheme.bodySmall?.copyWith(color: AppColors.textSecondary);
    final similarity = r.similarity;
    final best = this.best;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(r.passed ? Icons.check_circle_rounded : Icons.replay_rounded,
              color: r.passed ? AppColors.success : AppColors.textSecondary, size: 22),
          const SizedBox(width: 8),
          Text(!r.passed ? 'Not yet' : (r.bySounds ? 'Said right' : 'Matches the Qari'),
              style: textTheme.titleMedium?.copyWith(color: r.passed ? AppColors.success : null)),
        ]),
        if (!r.passed && r.message != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(r.message!, style: textTheme.titleLarge),
        ],
        const SizedBox(height: AppSpacing.md),
        _EnvelopeRow(label: 'Qari', values: r.referenceEnvelope, colour: AppColors.gold),
        const SizedBox(height: 8),
        _EnvelopeRow(label: 'You', values: r.attemptEnvelope, colour: r.passed ? AppColors.success : AppColors.emerald),
        const SizedBox(height: AppSpacing.md),
        if (similarity != null && !r.bySounds)
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('${(similarity * 100).round()}%', style: AppTypography.numeric(fontSize: 38)),
              const SizedBox(width: 8),
              Text(r.lettersHeard == null ? 'similar' : 'match',
                  style: textTheme.titleSmall?.copyWith(color: AppColors.textSecondary)),
            ],
          ),
        Text(
          "${r.basis}${r.passed || r.bySounds ? '' : '; ${(r.passMark * 100).round()}% matches'}."
          '${!r.bySounds && best != null && similarity != null && best > similarity + 0.005 ? ' Your best: ${(best * 100).round()}%.' : ''}',
          style: quiet,
        ),
        if (!r.passed) ...[
          const SizedBox(height: 4),
          Text('Listen again, then try once more.', style: quiet),
        ],
      ],
    );
  }
}

/// The shape of a recording's loudness, from the server's comparison.
class _EnvelopeRow extends StatelessWidget {
  final String label;
  final List<double> values;
  final Color colour;
  const _EnvelopeRow({required this.label, required this.values, required this.colour});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 36, child: Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AppColors.textSecondary))),
        Expanded(
          child: SizedBox(
            height: 34,
            child: Row(
              children: [
                for (final v in values)
                  Expanded(
                    child: Center(
                      child: Container(
                        width: 3,
                        height: 3 + 30 * v.clamp(0.0, 1.0),
                        decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
