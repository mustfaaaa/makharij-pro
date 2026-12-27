import 'package:flutter/material.dart';

/// Round a list that has just come: the rows laid out with it arrive one after
/// another. A row built later, by scrolling, is simply there -- a reader who
/// flings through 114 surahs is not made to wait for each.
class ArrivingList extends StatefulWidget {
  final Widget child;
  const ArrivingList({super.key, required this.child});

  @override
  State<ArrivingList> createState() => _ArrivingListState();
}

class _ArrivingListState extends State<ArrivingList> {
  bool _new = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _new = false);
  }

  @override
  Widget build(BuildContext context) => _Arrival(state: this, child: widget.child);
}

class _Arrival extends InheritedWidget {
  final _ArrivingListState state;
  const _Arrival({required this.state, required super.child});

  @override
  bool updateShouldNotify(_Arrival old) => false;
}

/// One row of an [ArrivingList]: a short fade and rise, each row a little after
/// the one above it.
class Arriving extends StatefulWidget {
  final int index;
  final Widget child;
  const Arriving({super.key, required this.index, required this.child});

  @override
  State<Arriving> createState() => _ArrivingState();
}

class _ArrivingState extends State<Arriving> with SingleTickerProviderStateMixin {
  static const _each = 260, _after = 35;

  /// Null for a row that is simply there.
  AnimationController? _controller;
  late final Animation<double> _in;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    final list = context.getInheritedWidgetOfExactType<_Arrival>()?.state;
    if (list == null || !list._new || MediaQuery.disableAnimationsOf(context)) return;
    // The last rows on a screen do not wait for all of those above.
    final wait = _after * widget.index.clamp(0, 10);
    final controller = AnimationController(vsync: this, duration: Duration(milliseconds: wait + _each));
    _in = CurvedAnimation(parent: controller, curve: Interval(wait / (wait + _each), 1, curve: Curves.easeOutCubic));
    _controller = controller..forward();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null) return widget.child;
    return FadeTransition(
      opacity: _in,
      child: AnimatedBuilder(
        animation: _in,
        builder: (context, child) => Transform.translate(offset: Offset(0, 14 * (1 - _in.value)), child: child),
        child: widget.child,
      ),
    );
  }
}
