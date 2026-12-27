import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../shared/ui/ornaments.dart';
import '../../../../theme/app_colors.dart';

/// The rosette of the next lesson with its lock. As [passed] runs from 0 to 1
/// gold fills the star from the middle, and then the lock turns and opens.
class LessonStar extends StatelessWidget {
  final double passed;

  /// The mark in it once it is full; before that it is locked.
  final IconData open;
  final double size;
  const LessonStar({super.key, required this.passed, this.open = Icons.lock_open_rounded, this.size = 42});

  static double _part(double t, double from, double to) =>
      Curves.easeOutCubic.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final gold = _part(passed, 0, 0.6), turn = _part(passed, 0.45, 1);
    // The closed lock turns away as the open one comes.
    final closed = turn < 0.5;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RosetteBadge(size: size, stroke: AppColors.border, fill: AppColors.container),
          if (gold > 0)
            ClipPath(
              clipper: _FromMiddle(gold),
              child: RosetteBadge(size: size, stroke: AppColors.gold, fill: AppColors.goldWash),
            ),
          Transform.rotate(
            angle: closed ? -turn * math.pi / 5 : (1 - turn) * math.pi / 5,
            child: Opacity(
              opacity: (closed ? 1 - 2 * turn : 2 * turn - 1).clamp(0.0, 1.0),
              child: Icon(closed ? Icons.lock_outline_rounded : open,
                  size: size * 0.45, color: closed ? AppColors.textMuted : AppColors.goldInk),
            ),
          ),
        ],
      ),
    );
  }
}

class _FromMiddle extends CustomClipper<Path> {
  final double share;
  const _FromMiddle(this.share);

  @override
  Path getClip(Size size) =>
      Path()..addOval(Rect.fromCircle(center: size.center(Offset.zero), radius: size.longestSide * 0.72 * share));

  @override
  bool shouldReclip(_FromMiddle old) => old.share != share;
}
