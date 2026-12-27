import 'package:flutter/material.dart';

import '../../../../models/quran_script.dart';
import '../../../../models/tajweed_error.dart';
import '../../../../models/tajweed_word_info.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/ui/mushaf_text.dart';
import '../../../../shared/widgets/loading/shimmer_placeholder.dart';
import '../../../../shared/widgets/makhraj/makhraj_head.dart';
import '../../../../shared/widgets/makhraj/spoken_word.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../../../theme/tajweed_rule_style.dart';

/// What this word is: where it is articulated from, and which Tajweed rules
/// it carries.
///
/// Deliberately says nothing about how the reciter did. The results screen
/// already carries that, hedged as it has to be -- on learner voices the
/// detector wrongly flags roughly two correct recitations in five. This sheet
/// is the other half: reference data that is true no matter who is reciting,
/// so it can be stated plainly.
///
/// Opened from a flagged word on the results screen, and usable from the
/// reading page for any word at all.
class WordTajweedSheet extends StatefulWidget {
  final int surah;
  final int ayah;

  /// The app's own index: 0-based within the ayah, Basmala included.
  final int displayWordIndex;

  /// The word as the mushaf shows it, so the sheet has something to display
  /// while the lookup is in flight.
  final String displayWord;

  /// The script [displayWord] is written in, when it came from the reader's
  /// chosen script rather than the bundled Uthmani text.
  final QuranScript? script;

  const WordTajweedSheet({
    super.key,
    required this.surah,
    required this.ayah,
    required this.displayWordIndex,
    required this.displayWord,
    this.script,
  });

  static Future<void> show(
    BuildContext context, {
    required int surah,
    required int ayah,
    required int displayWordIndex,
    required String displayWord,
    QuranScript? script,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadii.xl)),
      ),
      builder: (_) => WordTajweedSheet(
        surah: surah,
        ayah: ayah,
        displayWordIndex: displayWordIndex,
        displayWord: displayWord,
        script: script,
      ),
    );
  }

  @override
  State<WordTajweedSheet> createState() => _WordTajweedSheetState();
}

class _WordTajweedSheetState extends State<WordTajweedSheet> {
  late Future<TajweedWordInfo?> _lookup = _ask();

  Future<TajweedWordInfo?> _ask() => Services.tajweedReference.word(
        surah: widget.surah,
        ayah: widget.ayah,
        displayWordIndex: widget.displayWordIndex,
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenPadding, AppSpacing.sm, AppSpacing.screenPadding, AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Text(
                widget.script == null ? mushaf(widget.displayWord) : widget.displayWord,
                textDirection: TextDirection.rtl,
                style: widget.script == null
                    ? AppTypography.quran(fontSize: 40, height: 1.9)
                    : AppTypography.quranScript(widget.script!, fontSize: 40, height: 1.9),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            FutureBuilder<TajweedWordInfo?>(
              future: _lookup,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Center(child: ShimmerBox(width: 150, height: 14)),
                      SizedBox(height: AppSpacing.lg),
                      ShimmerBox(width: 110, height: 14),
                      SizedBox(height: 10),
                      ShimmerBox(height: 12),
                      SizedBox(height: 8),
                      ShimmerBox(width: 220, height: 12),
                      SizedBox(height: AppSpacing.md),
                    ],
                  );
                }
                final info = snapshot.data;
                // The bundled text is the one the drawing reads; a word in
                // another script is read from the reference's own copy.
                final say = widget.script == null ? widget.displayWord : info?.wordAr ?? '';
                final how = spokenSounds(say, quran: true).isEmpty ? null : _HowItIsSaid(word: say);
                if (info == null) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ?how,
                      _NoReference(onRetry: snapshot.hasError ? () => setState(() { _lookup = _ask(); }) : null),
                    ],
                  );
                }
                return _Detail(info: info, how: how);
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown for a Basmala word, or, with [onRetry], when the server could not be
/// asked.
class _NoReference extends StatelessWidget {
  final VoidCallback? onRetry;
  const _NoReference({this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      child: Column(
        children: [
          Text(
            onRetry == null ? 'No Tajweed reference for this word.' : 'Could not load the Tajweed of this word.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  final TajweedWordInfo info;
  final Widget? how;
  const _Detail({required this.info, this.how});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (info.wordTransliteration.isNotEmpty)
          Center(
            child: Text(info.wordTransliteration,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontStyle: FontStyle.italic)),
          ),
        const SizedBox(height: AppSpacing.lg),
        if (how != null) ...[how!, const SizedBox(height: AppSpacing.lg)],

        // ── Where it is articulated from ──────────────────────────────
        _Section(label: 'Articulated from'),
        Container(
          padding: const EdgeInsets.all(AppSpacing.cardPadding),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: AppRadii.mdRadius,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(info.makhrajEnglish,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(color: AppColors.primaryDark)),
                    if (info.secondaryMakharij.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Also moves through ${info.secondaryMakharij.length} '
                        'other ${info.secondaryMakharij.length == 1 ? "point" : "points"}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              if (info.makhrajLetters.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: AppColors.primarySurface,
                    borderRadius: AppRadii.pillRadius,
                  ),
                  child: Text(info.makhrajLetters,
                      textDirection: TextDirection.rtl,
                      style: AppTypography.arabicWord(
                          fontSize: 18, color: AppColors.primaryDark)),
                ),
            ],
          ),
        ),

        // ── Which rules it carries ────────────────────────────────────
        const SizedBox(height: AppSpacing.lg),
        _Section(label: 'Tajweed in this word'),
        if (info.rules.isEmpty)
          Text('No special rule applies to this word.',
              style: theme.textTheme.bodyMedium)
        else
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [for (final rule in info.rules) _RuleChip(rule: rule, info: info)],
          ),

        if (info.maddLength > 0) ...[
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Icon(Icons.straighten_rounded, size: 16, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Expanded(
                // "should be held" and not "you held": this number is the
                // prescription from the text, never a measurement of the
                // recording.
                child: Text(
                  'The madd should be held for about ${info.maddLength} counts.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The word said sound by sound in the head: the mouth opening for each
/// vowel, the tongue or lips going to each letter's makhraj in turn.
class _HowItIsSaid extends StatelessWidget {
  final String word;
  const _HowItIsSaid({required this.word});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const _Section(label: 'How it is said'),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360, maxHeight: 540),
            child: Container(
              decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: AppRadii.mdRadius),
              padding: const EdgeInsets.all(6),
              child: MakhrajHead(scene: MakhrajScene.word, word: word, quran: true),
            ),
          ),
        ),
        const SizedBox(height: 6),
        // The same for every reciter: it shows the word, never the recording.
        Text('A drawing of the word itself, sound by sound. It does not show how you said it.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  final String label;
  const _Section({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Text(label, style: Theme.of(context).textTheme.titleSmall),
    );
  }
}

/// A rule the word carries, coloured with the same token the mushaf uses for
/// that rule, so a chip here and a marked word on the page read as one system.
class _RuleChip extends StatelessWidget {
  final String rule;
  final TajweedWordInfo info;
  const _RuleChip({required this.rule, required this.info});

  static const _labels = {
    'ghunnah': 'Ghunnah',
    'shaddah': 'Shaddah',
    'madd': 'Madd',
    'qalqalah': 'Qalqalah',
    'tafkheem': 'Tafkheem',
  };

  /// The kind of the rule, in the words a teacher uses. Null when the rule's
  /// own name says it all.
  String? get _detail => switch ((rule, info.ghunnahType, info.qalqalahClass, info.tafkheemClass)) {
        ('ghunnah', 'mushaddadah', _, _) => 'held, with shaddah',
        ('ghunnah', 'ikhfa', _, _) => 'Ikhfa',
        ('ghunnah', 'iqlab', _, _) => 'Iqlab',
        ('ghunnah', 'idgham', _, _) => 'Idgham',
        ('qalqalah', _, 'sughra', _) => 'light (Sughra)',
        ('qalqalah', _, 'kubra' || 'akbar', _) => 'strong (Kubra)',
        ('tafkheem', _, _, 'low_mofakham') => 'lighter',
        _ => null,
      };

  Color get _color {
    final known = tajweedErrorTypeFromId(rule);
    // tafkheem and qalqalah have no detector counterpart and so no rule
    // colour; the gold ink keeps them legible without implying they belong
    // to the same set as the flagged rules.
    return known == null ? AppColors.primaryDark : TajweedRuleStyle.color(known);
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _color.withValues(alpha: 0.12),
        borderRadius: AppRadii.pillRadius,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_labels[rule] ?? rule,
              style: TextStyle(
                  color: _color, fontWeight: FontWeight.w700, fontSize: 12.5)),
          if (detail != null && detail.isNotEmpty) ...[
            const SizedBox(width: 6),
            Text(detail,
                style: TextStyle(
                    color: _color.withValues(alpha: 0.85), fontSize: 11.5)),
          ],
        ],
      ),
    );
  }
}
