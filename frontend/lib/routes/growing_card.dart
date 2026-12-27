import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../shared/ui/photo.dart';
import '../theme/app_colors.dart';
import '../theme/app_radii.dart';
import 'page_transitions.dart';

/// A card that grows into the page it opens, and which the page goes back
/// into. [GrowingCardContext.openFromCard] from inside it opens the page.
class GrowingCard extends StatelessWidget {
  /// The card's photograph, when it is one: it is what is seen to grow.
  final String? photo;
  final Alignment photoAlignment;

  /// Given a context inside the card, to open the page from.
  final WidgetBuilder builder;
  const GrowingCard({super.key, this.photo, this.photoAlignment = Alignment.center, required this.builder});

  @override
  Widget build(BuildContext context) => Builder(builder: builder);
}

extension GrowingCardContext on BuildContext {
  /// Opens [path] out of the [GrowingCard] round this context. Without one it
  /// is an ordinary push.
  void openFromCard(String path) {
    Element? card;
    visitAncestorElements((e) {
      if (e.widget is GrowingCard) card = e;
      return card == null;
    });
    final box = card?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) {
      push(path);
      return;
    }
    final widget = card!.widget as GrowingCard;
    final at = box.localToGlobal(Offset.zero) & box.size;
    // Plain values: the browser keeps a page's extra with its address.
    push(path, extra: <String, Object?>{
      'card': [at.left, at.top, at.width, at.height],
      'photo': widget.photo,
      'photoAt': [widget.photoAlignment.x, widget.photoAlignment.y],
    });
  }
}

/// The growing of the page round [context] out of its card, or null when it is
/// open. A page heavy to build waits for it: built meanwhile, it would hold the
/// growing up.
Animation<double>? growingOf(BuildContext context) {
  final route = ModalRoute.of(context);
  if (route is! _GrownRoute || MediaQuery.disableAnimationsOf(context)) return null;
  final animation = route.animation;
  return animation == null || animation.isCompleted ? null : animation;
}

/// The page for [state]: grown out of the card it was opened from, or else
/// [fadeSlidePage]. On iOS always the latter, which has the swipe back.
Page<void> pageFromCard(GoRouterState state, Widget child) {
  final extra = state.extra;
  final card = extra is Map ? extra['card'] : null;
  final apple = defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS;
  if (apple || card is! List || card.length != 4) return fadeSlidePage(key: state.pageKey, child: child);
  double n(Object? v) => (v as num).toDouble();
  final at = (extra as Map)['photoAt'];
  return _GrownPage(
    key: state.pageKey,
    from: Rect.fromLTWH(n(card[0]), n(card[1]), n(card[2]), n(card[3])),
    photo: extra['photo'] as String?,
    photoAlignment: at is List && at.length == 2 ? Alignment(n(at[0]), n(at[1])) : Alignment.center,
    child: child,
  );
}

class _GrownPage extends Page<void> {
  final Rect from;
  final String? photo;
  final Alignment photoAlignment;
  final Widget child;
  const _GrownPage({
    required LocalKey super.key,
    required this.from,
    required this.photo,
    required this.photoAlignment,
    required this.child,
  });

  @override
  Route<void> createRoute(BuildContext context) => _GrownRoute(this);
}

class _GrownRoute extends PageRoute<void> {
  _GrownRoute(_GrownPage page) : super(settings: page);

  _GrownPage get _page => settings as _GrownPage;

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 320);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      Semantics(scopesRoute: true, explicitChildNodes: true, child: _page.child);

  @override
  Widget buildTransitions(
      BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return _Growing(progress: animation, page: _page, child: child);
  }
}

class _Growing extends StatefulWidget {
  final Animation<double> progress;
  final _GrownPage page;
  final Widget child;
  const _Growing({required this.progress, required this.page, required this.child});

  @override
  State<_Growing> createState() => _GrowingState();
}

class _GrowingState extends State<_Growing> {
  /// Slowing down both ways: into the page, and back into the card.
  late final _progress =
      CurvedAnimation(parent: widget.progress, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);

  /// While it grows the page is one picture of itself: its text would be drawn
  /// anew at each size, which a phone cannot do sixty times a second.
  final _picture = SnapshotController();

  void _still([AnimationStatus? _]) => _picture.allowSnapshotting = widget.progress.isAnimating;

  @override
  void initState() {
    super.initState();
    widget.progress.addStatusListener(_still);
    _still();
  }

  @override
  void dispose() {
    widget.progress.removeStatusListener(_still);
    _picture.dispose();
    _progress.dispose();
    super.dispose();
  }

  static double _part(double t, double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final photo = page.photo;
    // Laid out once, at the card's own size, and only enlarged after that: a
    // photograph laid out anew each frame would be decoded anew each frame.
    final cover = photo == null
        ? ColoredBox(color: AppColors.surface)
        : FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox.fromSize(
              size: page.from.size,
              child: Stack(fit: StackFit.expand, children: [
                AppPhoto(photo, alignment: page.photoAlignment),
                const PhotoBannerScrim(),
              ]),
            ),
          );
    return LayoutBuilder(builder: (context, box) {
      final whole = Offset.zero & box.biggest;
      return AnimatedBuilder(
        animation: _progress,
        child: SnapshotWidget(controller: _picture, mode: SnapshotMode.permissive, child: widget.child),
        builder: (context, child) {
          final t = _progress.value;
          final done = t >= 1;
          final now = Rect.lerp(page.from, whole, t)!;
          // First the card's words give way to its ground, then the ground to
          // the page. Going back the words wait until the two are one size, or
          // the card would be seen twice.
          final back = _progress.status == AnimationStatus.reverse;
          final shown = _part(t, 0, back ? 0.03 : 0.12), left = 1 - _part(t, 0.3, 0.75);
          return ClipRRect(
            clipper: _Within(RRect.fromRectAndRadius(now, Radius.circular(AppRadii.lg * (1 - t)))),
            clipBehavior: done ? Clip.none : Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Not drawn until the ground hides it; no layer once it is.
                Opacity(
                  opacity: shown < 1 ? 0 : 1,
                  child: Transform(
                    transform: Matrix4.translationValues(now.left, now.top, 0)
                      ..scaleByDouble(now.width / whole.width, now.width / whole.width, 1, 1),
                    child: child,
                  ),
                ),
                if (!done && left > 0)
                  Positioned.fromRect(
                    rect: now,
                    child: IgnorePointer(child: Opacity(opacity: shown * left, child: cover)),
                  ),
                // The page and what it grows over are one ivory: an edge.
                if (!done)
                  Positioned.fromRect(
                    rect: now,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(AppRadii.lg * (1 - t)),
                          border: Border.all(color: AppColors.border.withValues(alpha: shown * (1 - t))),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      );
    });
  }
}

class _Within extends CustomClipper<RRect> {
  final RRect shape;
  const _Within(this.shape);

  @override
  RRect getClip(Size size) => shape;

  @override
  bool shouldReclip(_Within old) => old.shape != shape;
}
