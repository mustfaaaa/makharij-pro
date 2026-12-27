import 'package:flutter/material.dart';

import '../../../../dummy/dummy_surahs.dart';
import '../../../../models/qari.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../shared/ui/mixed_text.dart';
import '../../../../shared/ui/photo.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';

String surahName(int number) => dummySurahs[number - 1].nameEnglish;

/// Said when a take could not be judged for a reason nobody can act on.
const couldNotCheck = 'That could not be checked just now. Say it once more.';

enum TakePhase { idle, recording, checking }

/// The one button of a coach's page: tap, speak, tap when done.
class TakeButton extends StatelessWidget {
  final TakePhase phase;
  final String idleLabel;
  final VoidCallback onTap;
  const TakeButton({super.key, required this.phase, required this.idleLabel, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final recording = phase == TakePhase.recording;
    final checking = phase == TakePhase.checking;
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: checking ? null : onTap,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(56),
          backgroundColor: recording ? AppColors.error : AppColors.primary,
          foregroundColor: recording ? AppColors.textOnAccent : AppColors.textOnPrimary,
          disabledBackgroundColor: AppColors.container,
          disabledForegroundColor: AppColors.textSecondary,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (checking)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: AppColors.textSecondary),
              )
            else
              Icon(recording ? Icons.stop_rounded : Icons.mic_rounded, size: 22),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                checking
                    ? 'Listening to your take'
                    : recording
                        ? 'Tap when done'
                        : idleLabel,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum LineTone { plain, good, again }

/// What the coach says, above the button. Announced to screen readers.
class CoachLine extends StatelessWidget {
  final String text;
  final LineTone tone;
  const CoachLine(this.text, {super.key, this.tone = LineTone.plain});

  @override
  Widget build(BuildContext context) {
    final (background, ink, icon) = switch (tone) {
      LineTone.plain => (AppColors.surfaceAlt, AppColors.textPrimary, null),
      LineTone.good => (AppColors.successLight, AppColors.success, Icons.check_circle_outline_rounded),
      LineTone.again => (AppColors.goldWash, AppColors.goldInk, Icons.replay_rounded),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: background, borderRadius: AppRadii.mdRadius),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null) ...[Icon(icon, size: 20, color: ink), const SizedBox(width: 10)],
            Expanded(
              child: Text(inWrittenOrder(text), style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: ink, height: 1.45)),
            ),
          ],
        ),
      ),
    );
  }
}

/// The part of a coach's page that stays at its foot, within reach of a thumb.
class CoachDock extends StatelessWidget {
  final List<Widget> children;
  const CoachDock({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: AppColors.background, border: Border(top: BorderSide(color: AppColors.divider))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 12, AppSpacing.screenPadding, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

/// How far a round has come: one short bar for each of its parts.
class RoundProgress extends StatelessWidget {
  final int total;
  final int current;
  const RoundProgress({super.key, required this.total, required this.current});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '${current + 1} of $total',
      child: Row(
        children: [
          for (var i = 0; i < total; i++)
            Expanded(
              child: Container(
                height: 4,
                margin: EdgeInsets.only(right: i == total - 1 ? 0 : 6),
                decoration: BoxDecoration(
                  color: i < current
                      ? AppColors.emerald
                      : i == current
                          ? AppColors.gold
                          : AppColors.container,
                  borderRadius: AppRadii.pillRadius,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A reciter's portrait, or, where there is none that may be used, the first
/// letter of his name as it is written.
class QariPortrait extends StatelessWidget {
  final Qari qari;
  final double size;
  final bool selected;
  const QariPortrait({super.key, required this.qari, this.size = 60, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final photo = AppPhotos.reciters[qari.qariId];
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? AppColors.primary : AppColors.border, width: selected ? 2 : 1),
      ),
      child: ClipOval(
        child: photo != null
            ? AppPhoto(photo, alignment: Alignment.topCenter)
            : ColoredBox(
                color: AppColors.goldWash,
                child: Center(
                  child: Text(
                    qari.nameArabic.characters.first,
                    textDirection: TextDirection.rtl,
                    style: AppTypography.arabicWord(fontSize: size * 0.42, color: AppColors.goldInk),
                  ),
                ),
              ),
      ),
    );
  }
}

/// "Hear the Qari", at his own pace or slowly. Null callbacks: not now.
class ListenRow extends StatelessWidget {
  final bool playing;
  final bool slow;
  final bool failed;
  final VoidCallback? onHear;
  final VoidCallback? onSlow;
  const ListenRow({
    super.key,
    required this.playing,
    required this.slow,
    required this.failed,
    required this.onHear,
    required this.onSlow,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      children: [
        TextButton.icon(
          onPressed: playing ? null : onHear,
          icon: Icon(
            playing
                ? Icons.graphic_eq_rounded
                : failed
                    ? Icons.refresh_rounded
                    : Icons.record_voice_over_outlined,
            size: 18,
          ),
          label: Text(playing
              ? (slow ? 'The Qari says it, slowly' : 'The Qari says it')
              : failed
                  ? 'Qari not loaded. Try again'
                  : 'Hear the Qari again'),
          style: ActionStyles.listen,
        ),
        if (!playing && !failed)
          TextButton.icon(
            onPressed: onSlow,
            icon: const Icon(Icons.slow_motion_video_rounded, size: 18),
            label: const Text('Slowly'),
            style: ActionStyles.listen,
          ),
      ],
    );
  }
}
