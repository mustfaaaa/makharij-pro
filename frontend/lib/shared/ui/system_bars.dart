import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_colors.dart';

/// How the phone's own bars look over the app: the clock and battery at the
/// top, and the navigation buttons at the bottom.
///
/// The whole app is given [page]; a page with a photograph or a dark header at
/// the top says [photo], or its clock is dark on dark.
abstract class SystemBars {
  static SystemUiOverlayStyle get page => _style(lightClock: AppColors.brightness == Brightness.dark);
  static SystemUiOverlayStyle get photo => _style(lightClock: true);

  /// A page that is dark from top to bottom in both themes.
  static SystemUiOverlayStyle dark(Color ground) => _style(lightClock: true).copyWith(
        systemNavigationBarColor: ground,
        systemNavigationBarIconBrightness: Brightness.light,
      );

  static SystemUiOverlayStyle _style({required bool lightClock}) => SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: lightClock ? Brightness.light : Brightness.dark,
        // iOS names the ground, not the icons.
        statusBarBrightness: lightClock ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: AppColors.background,
        systemNavigationBarIconBrightness:
            AppColors.brightness == Brightness.dark ? Brightness.light : Brightness.dark,
      );
}

/// Keeps the clock readable on a page that scrolls underneath it: a strip in
/// the header's colour once the page has moved, and in the page's own colour
/// once the header has gone by.
class StatusBarShade extends StatefulWidget {
  final Widget child;

  /// How far the page scrolls before its header has left the status bar.
  final double headerExtent;
  final Color headerColor;

  /// The header is dark in both themes, so the clock over it is light.
  final bool darkHeader;

  const StatusBarShade({
    super.key,
    required this.child,
    required this.headerExtent,
    required this.headerColor,
    this.darkHeader = false,
  });

  @override
  State<StatusBarShade> createState() => _StatusBarShadeState();
}

enum _Over { nothing, header, page }

class _StatusBarShadeState extends State<StatusBarShade> {
  _Over _over = _Over.nothing;

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final at = n.metrics.pixels;
    final over = at <= 4
        ? _Over.nothing
        : at < widget.headerExtent
            ? _Over.header
            : _Over.page;
    if (over != _over) setState(() => _over = over);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final color = switch (_over) {
      _Over.nothing => widget.headerColor.withValues(alpha: 0),
      _Over.header => widget.headerColor.withValues(alpha: 0.88),
      _Over.page => AppColors.background,
    };
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: widget.darkHeader && _over != _Over.page ? SystemBars.photo : SystemBars.page,
      child: Stack(
        children: [
          NotificationListener<ScrollNotification>(onNotification: _onScroll, child: widget.child),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: MediaQuery.paddingOf(context).top,
            child: IgnorePointer(
              child: AnimatedContainer(
                key: const ValueKey('status-bar-shade'),
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 160),
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
