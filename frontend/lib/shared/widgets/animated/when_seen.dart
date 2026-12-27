import 'package:flutter/material.dart';

/// Calls [onSeen] once, when [child] first comes on screen: at once when the
/// page opens on it, or when it is scrolled to. An animation that ran while
/// its widget was still below the page would never be seen.
class WhenSeen extends StatefulWidget {
  final VoidCallback onSeen;
  final Widget child;
  const WhenSeen({super.key, required this.onSeen, required this.child});

  @override
  State<WhenSeen> createState() => _WhenSeenState();
}

class _WhenSeenState extends State<WhenSeen> {
  ScrollPosition? _position;
  bool _seen = false;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seen) return;
    _position?.removeListener(_lookSoon);
    _position = Scrollable.maybeOf(context)?.position?..addListener(_lookSoon);
    _lookSoon();
  }

  /// Once the frame has been laid out: a scroll is told of before the page has
  /// moved by it.
  void _lookSoon() {
    if (_asked) return;
    _asked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _asked = false;
      _look();
    });
  }

  void _look() {
    if (_seen || !mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final page = MediaQuery.sizeOf(context).height;
    final top = box.localToGlobal(Offset.zero).dy;
    // Its first line well above what lies at the foot of a page.
    if (top > page * 0.78 || top + box.size.height < 0) return;
    _seen = true;
    _position?.removeListener(_lookSoon);
    widget.onSeen();
  }

  @override
  void dispose() {
    _position?.removeListener(_lookSoon);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
