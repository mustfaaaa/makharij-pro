import 'package:flutter/material.dart';

/// Grows and shrinks with its [child]. Only the child when animations are
/// switched off: an [AnimatedSize] with no duration breaks its own layout.
class SmoothSize extends StatelessWidget {
  final Duration duration;
  final Curve curve;
  final AlignmentGeometry alignment;
  final Widget child;
  const SmoothSize({
    super.key,
    this.duration = const Duration(milliseconds: 220),
    this.curve = Curves.easeOutCubic,
    this.alignment = Alignment.topCenter,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => MediaQuery.disableAnimationsOf(context)
      ? child
      : AnimatedSize(duration: duration, curve: curve, alignment: alignment, child: child);
}
