import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../shared/widgets/animated/when_seen.dart';
import '../../../quran/presentation/widgets/mushaf_paragraph.dart';

/// Shows a passage's verdicts the way they were earned: the recited words take
/// ink one after another, as they were said, and then the marks come under the
/// words to look at. Once, when the passage is first on screen.
class VerdictsReveal extends StatefulWidget {
  /// The words that take ink, and how many of them carry a mark.
  final int words;
  final int marked;
  final Widget Function(ValueListenable<VerdictsShown> shown) builder;
  const VerdictsReveal({super.key, required this.words, required this.marked, required this.builder});

  @override
  State<VerdictsReveal> createState() => _VerdictsRevealState();
}

class _VerdictsRevealState extends State<VerdictsReveal> with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// Scrolled away and back it is not shown a second time.
  @override
  bool get wantKeepAlive => true;

  /// The page has just slid in: it settles first.
  static const _settle = 300;

  /// The text is laid out again for each change of colour, so it changes this
  /// often and no oftener.
  static const _step = 33;

  late final int _ink = (widget.words * 75).clamp(450, 1800);
  late final int _marks = widget.marked == 0 ? 0 : (260 + 140 * widget.marked).clamp(400, 900);
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: Duration(milliseconds: _settle + _ink + _marks))..addListener(_tick);
  final _shown = ValueNotifier(const VerdictsShown(0, 0));

  void _tick() {
    final done = _controller.isCompleted;
    var ms = _controller.value * (_settle + _ink + _marks);
    if (!done) ms = (ms / _step).floorToDouble() * _step;
    _shown.value = done
        ? VerdictsShown.all
        : VerdictsShown(
            ((ms - _settle) / _ink).clamp(0.0, 1.0),
            _marks == 0 ? 1 : ((ms - _settle - _ink) / _marks).clamp(0.0, 1.0),
          );
  }

  void _start() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) _shown.value = VerdictsShown.all;
  }

  @override
  void dispose() {
    _controller.dispose();
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return WhenSeen(onSeen: _start, child: widget.builder(_shown));
  }
}

/// How long after the page a review row's mark is drawn: after the one above
/// it, and never so late that it looks forgotten.
Duration markDelay(int index) => Duration(milliseconds: 500 + 160 * math.min(index, 5));
