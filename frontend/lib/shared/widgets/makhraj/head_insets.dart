part of 'makhraj_head.dart';

// The round close-up beside the head. It shows the spot a letter is made at,
// larger, or the same moment from an angle the cut cannot show: the roof of
// the mouth from below, for the sides of the tongue, and the lips from the
// front, for the lips and the vowels.

/// What the close-up shows.
enum _InsetKind { zoom, roof, lips }

class _Inset {
  final _InsetKind kind;

  /// The spot, in the head's units.
  final Offset at;

  /// The makhraj whose patch lights on the roof of the mouth.
  final String id;
  final Color colour;
  final double opacity;

  /// How strongly the spot is lit in the views that draw it themselves.
  final double lit;

  /// 1 covers the view, while one gives way to another.
  final double veil;

  /// The place on the head this enlarges, ringed and joined to it.
  final Offset? callout;
  const _Inset(this.kind, this.at, this.id, this.colour, this.opacity, {this.lit = 0, this.veil = 0, this.callout});
}

// ── the roof of the mouth, from below, the front teeth at the top ───────────

/// The upper teeth's line, from the middle of the front back to the last one,
/// on the right; the left is its mirror.
final ui.PathMetric _archRight =
    _svg('M0 -0.70 C0.27 -0.70 0.43 -0.52 0.52 -0.26 C0.60 -0.02 0.63 0.26 0.60 0.60').computeMetrics().first;

/// Each tooth's width along the line and its depth across it, front to back.
const List<(double, double)> _archTeeth = [
  (0.185, 0.105), (0.150, 0.105), (0.155, 0.135), (0.150, 0.175), (0.150, 0.180), (0.215, 0.215), (0.205, 0.215), (0.175, 0.195), //
];

/// Where the tongue touches, for each makhraj of the tongue.
final Map<String, Path> _roofTouch = {
  'aqsal_lisan_qaf': _svg('M-0.42 0.70 C-0.24 0.58 0.24 0.58 0.42 0.70 C0.40 0.86 0.20 0.90 0 0.90 C-0.20 0.90 -0.40 0.86 -0.42 0.70 Z'),
  'aqsal_lisan_kaf': _svg('M-0.44 0.44 C-0.24 0.32 0.24 0.32 0.44 0.44 C0.44 0.58 0.22 0.62 0 0.62 C-0.22 0.62 -0.44 0.58 -0.44 0.44 Z'),
  'wasat_al_lisan': _svg('M-0.42 -0.08 C-0.20 -0.20 0.20 -0.20 0.42 -0.08 C0.48 0.08 0.46 0.22 0.40 0.26 C0.20 0.18 -0.20 0.18 -0.40 0.26 C-0.46 0.22 -0.48 0.08 -0.42 -0.08 Z'),
  'janib_al_lisan': _svg('M0.42 -0.16 C0.47 -0.02 0.51 0.22 0.50 0.60 C0.44 0.62 0.38 0.60 0.37 0.54 C0.38 0.26 0.37 0.04 0.32 -0.12 C0.34 -0.18 0.39 -0.20 0.42 -0.16 Z '
      'M-0.42 -0.16 C-0.47 -0.02 -0.51 0.22 -0.50 0.60 C-0.44 0.62 -0.38 0.60 -0.37 0.54 C-0.38 0.26 -0.37 0.04 -0.32 -0.12 C-0.34 -0.18 -0.39 -0.20 -0.42 -0.16 Z'),
  'taraf_al_lisan_lam': _svg('M-0.38 -0.24 C-0.33 -0.44 -0.20 -0.58 0 -0.58 C0.20 -0.58 0.33 -0.44 0.38 -0.24 C0.34 -0.18 0.28 -0.20 0.26 -0.26 C0.21 -0.38 0.12 -0.45 0 -0.45 '
      'C-0.12 -0.45 -0.21 -0.38 -0.26 -0.26 C-0.28 -0.20 -0.34 -0.18 -0.38 -0.24 Z'),
  'taraf_al_lisan_noon': _svg('M-0.20 -0.50 C-0.12 -0.60 0.12 -0.60 0.20 -0.50 C0.18 -0.41 0.10 -0.39 0 -0.39 C-0.10 -0.39 -0.18 -0.41 -0.20 -0.50 Z'),
  'taraf_al_lisan_reh': _svg('M-0.15 -0.44 C-0.08 -0.52 0.08 -0.52 0.15 -0.44 C0.13 -0.34 0.07 -0.32 0 -0.32 C-0.07 -0.32 -0.13 -0.34 -0.15 -0.44 Z'),
  'taraf_al_lisan_tdt': _svg('M-0.26 -0.58 C-0.16 -0.66 0.16 -0.66 0.26 -0.58 C0.22 -0.49 0.10 -0.52 0 -0.52 C-0.10 -0.52 -0.22 -0.49 -0.26 -0.58 Z'),
  'taraf_al_lisan_thdhz': _svg('M-0.24 -0.73 C-0.14 -0.79 0.14 -0.79 0.24 -0.73 C0.22 -0.63 0.12 -0.65 0 -0.65 C-0.12 -0.65 -0.22 -0.63 -0.24 -0.73 Z'),
};

final Path _roofArch = _svg('M0 -0.80 C0.32 -0.80 0.52 -0.60 0.62 -0.30 C0.70 0 0.74 0.30 0.71 0.70 C0.50 0.76 0.30 0.98 0 0.98 '
    'C-0.30 0.98 -0.50 0.76 -0.71 0.70 C-0.74 0.30 -0.70 0 -0.62 -0.30 C-0.52 -0.60 -0.32 -0.80 0 -0.80 Z');
final Path _roofSoft = _svg('M-0.52 0.50 C-0.24 0.38 0.24 0.38 0.52 0.50 L0.60 0.74 C0.40 0.80 0.24 0.98 0 0.98 C-0.24 0.98 -0.40 0.80 -0.60 0.74 Z');

extension _Insets on _Anatomy {
  /// The roof of the mouth in a circle of radius 1 about the origin, with the
  /// spot of [id] lit by [lit].
  void roof(Canvas canvas, String id, Color colour, double lit) {
    canvas.drawRect(const Rect.fromLTRB(-1.1, -1.1, 1.1, 1.1), _p..color = const Color(0xFF000000)..shader = ui.Gradient.radial(Offset.zero, 1.1, [c.cavity, c.cavityDeep]));
    canvas.save();
    canvas.translate(0, -0.04);
    // The gum the teeth stand in, and the palate within it, vaulted.
    _shade(canvas, _roofArch, const Offset(0, -0.8), const Offset(0, 0.9), [c.gum, Color.lerp(c.gum, c.gumDeep, 0.4)!]);
    canvas.drawPath(
        _roofArch,
        _p
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(const Offset(0, 0.05), 0.62, [c.gumDeep.withValues(alpha: 0.75), c.gumDeep.withValues(alpha: 0.28), c.gumDeep.withValues(alpha: 0)], const [0, 0.6, 1]));
    canvas.save();
    canvas.clipPath(_roofArch);
    _shade(canvas, _roofSoft, const Offset(0, 0.42), const Offset(0, 0.98), [c.lining.withValues(alpha: 0), c.lining, c.liningDeep], const [0, 0.35, 1]);
    // The seam down the middle, and the ridges behind the front teeth.
    _line(canvas, _svg('M0 -0.50 C0.01 -0.20 0 0.30 0 0.86'), c.gumDeep.withValues(alpha: 0.7), 0.022);
    _line(canvas, _svg('M0.012 -0.50 C0.022 -0.20 0.012 0.30 0.012 0.86'), Colors.white.withValues(alpha: 0.22), 0.012);
    for (final (y, w, b) in const [(-0.42, 0.20, 0.05), (-0.34, 0.27, 0.06), (-0.25, 0.32, 0.05)]) {
      for (final side in const [1.0, -1.0]) {
        final ridge = Path()
          ..moveTo(0.035 * side, y)
          ..cubicTo(w * 0.4 * side, y - b, w * 0.7 * side, y + b * 0.7, w * side, y + b * 0.4);
        _line(canvas, ridge.shift(const Offset(0, 0.016)), c.gumDeep.withValues(alpha: 0.5), 0.034);
        _line(canvas, ridge, Color.lerp(c.gum, Colors.white, 0.28)!, 0.022);
      }
    }
    canvas.restore();
    // The teeth.
    final total = _archTeeth.fold<double>(0, (a, w) => a + w.$1);
    final fit = _archRight.length / total;
    for (final side in const [1.0, -1.0]) {
      var at = 0.0;
      for (final (i, (w, d)) in _archTeeth.indexed) {
        final t = _archRight.getTangentForOffset((at + w / 2) * fit)!;
        at += w;
        canvas.save();
        if (side < 0) canvas.scale(-1, 1);
        canvas.translate(t.position.dx, t.position.dy);
        canvas.rotate(math.atan2(t.vector.dy, t.vector.dx));
        final r = Rect.fromCenter(center: Offset.zero, width: w * fit * 0.95, height: d);
        final shape = RRect.fromRectAndRadius(r, Radius.circular(i < 3 ? 0.045 : 0.07));
        canvas.drawRRect(shape.shift(const Offset(0, 0.018)), _p..shader = null..color = c.cavityDeep.withValues(alpha: 0.35));
        canvas.drawRRect(shape, _p..color = const Color(0xFF000000)..shader = ui.Gradient.radial(const Offset(-0.02, -0.02), 0.16, [c.enamel, c.enamel, c.enamelShade], const [0, 0.5, 1]));
        canvas.drawRRect(shape, _s..color = Color.lerp(c.enamelShade, c.boneEdge, 0.5)!..strokeWidth = 0.012);
        if (i >= 3) {
          // The grooves between the cusps.
          _line(canvas, Path()..moveTo(-r.width * 0.32, 0)..quadraticBezierTo(0, 0.022, r.width * 0.32, 0), c.boneEdge.withValues(alpha: 0.75), 0.014);
          if (i >= 5) _line(canvas, Path()..moveTo(0, -d * 0.30)..quadraticBezierTo(0.018, 0, 0, d * 0.30), c.boneEdge.withValues(alpha: 0.65), 0.012);
        } else {
          _line(canvas, Path()..moveTo(-r.width * 0.36, d * 0.12)..lineTo(r.width * 0.36, d * 0.12), c.enamelShade, 0.014);
        }
        canvas.restore();
      }
    }
    final patch = _roofTouch[id];
    if (patch != null && lit > 0.01) {
      _line(canvas, patch, colour.withValues(alpha: 0.25 * lit), 0.13);
      _line(canvas, patch, colour.withValues(alpha: 0.30 * lit), 0.07);
      _fill(canvas, patch, colour.withValues(alpha: 0.72 * lit));
      _line(canvas, patch, Color.lerp(colour, Colors.white, 0.65)!.withValues(alpha: lit), 0.022);
    }
    canvas.restore();
  }

  /// The lips from the front, in a circle of radius 1 about the origin.
  /// [open] parts them, [round] draws them together and forward, [press] shuts
  /// them tight, and [bite] sets the upper teeth on the lower one.
  void lipsFront(Canvas canvas, {required double open, required double round, required double press, required double bite, required double lit, required Color colour}) {
    canvas.drawRect(
        const Rect.fromLTRB(-1.1, -1.1, 1.1, 1.1),
        _p
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(const Offset(-0.2, -0.35), 1.5, [Color.lerp(c.skin, Colors.white, 0.30)!, c.skin, Color.lerp(c.skin, c.skinEdge, 0.65)!], const [0, 0.45, 1]));
    final w = _lerp(0.56, 0.24, round) * (1 - 0.05 * press) - 0.05 * open * (1 - round);
    final h = math.max(0.0, (_lerp(0.40, 0.17, round) * open + 0.07 * round) * (1 - press)) + 0.10 * bite;
    final thick = _lerp(0.19, 0.24, round) * (1 - 0.22 * press) * (1 - 0.10 * open);
    final wide = w + _lerp(0.13, 0.19, round);
    final up = -h * 0.62, down = h * 1.12;
    final top = up - thick, bottom = down + thick * 1.35;
    // The groove under the nose, and the shadow under the lower lip.
    for (final x in const [-0.085, 0.085]) {
      _line(canvas, Path()..moveTo(x * 0.75, -1.0)..quadraticBezierTo(x * 1.1, (top - 1) / 2, x * 1.25, top - 0.03), c.skinEdge.withValues(alpha: 0.22), 0.05);
    }
    canvas.drawOval(
        Rect.fromCenter(center: Offset(0, bottom + 0.07), width: wide * 1.25, height: 0.17),
        _p
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(Offset(0, bottom + 0.07), wide * 0.62, [c.skinEdge.withValues(alpha: 0.45), c.skinEdge.withValues(alpha: 0)], null, TileMode.clamp));

    final outer = Path()
      ..moveTo(-wide, 0.01)
      ..cubicTo(-wide * 0.66, top * 0.55, -wide * 0.40, top * 1.02, -wide * 0.19, top * 1.04)
      ..cubicTo(-wide * 0.10, top * 1.04, -wide * 0.06, top + 0.055, 0, top + 0.06)
      ..cubicTo(wide * 0.06, top + 0.055, wide * 0.10, top * 1.04, wide * 0.19, top * 1.04)
      ..cubicTo(wide * 0.40, top * 1.02, wide * 0.66, top * 0.55, wide, 0.01)
      ..cubicTo(wide * 0.74, bottom * 0.72, wide * 0.42, bottom, 0, bottom)
      ..cubicTo(-wide * 0.42, bottom, -wide * 0.74, bottom * 0.72, -wide, 0.01)
      ..close();
    final inner = Path()
      ..moveTo(-w, 0.0)
      ..cubicTo(-w * 0.62, up * 1.12, -w * 0.28, up * 1.22, 0, up * 1.05 + 0.012)
      ..cubicTo(w * 0.28, up * 1.22, w * 0.62, up * 1.12, w, 0.0)
      ..cubicTo(w * 0.66, down * 1.12, w * 0.30, down * 1.22, 0, down * 1.18)
      ..cubicTo(-w * 0.30, down * 1.22, -w * 0.66, down * 1.12, -w, 0.0)
      ..close();
    _shade(canvas, outer, Offset(0, top), Offset(0, bottom), [
      Color.lerp(c.lip, c.lipDeep, 0.45)!,
      c.lip,
      Color.lerp(c.lipDeep, c.lip, 0.2)!,
      Color.lerp(c.lip, Colors.white, 0.18)!,
      Color.lerp(c.lip, c.lipDeep, 0.5)!,
    ], [0, 0.25, ((0 - top) / (bottom - top)).clamp(0.3, 0.6), 0.76, 1]);
    // The fine creases of the lips.
    canvas.save();
    canvas.clipPath(outer);
    for (var i = -7; i <= 7; i++) {
      final x = i / 7.5 * wide * 0.92;
      _line(canvas, Path()..moveTo(x * 0.92, down + 0.02)..quadraticBezierTo(x, (down + bottom) / 2, x * 1.03, bottom - 0.02), c.lipDeep.withValues(alpha: 0.22), 0.012);
      _line(canvas, Path()..moveTo(x * 0.92, up - 0.01)..quadraticBezierTo(x, (up + top) / 2, x * 1.02, top + 0.04), c.lipDeep.withValues(alpha: 0.20), 0.012);
    }
    canvas.drawOval(
        Rect.fromCenter(center: Offset(-wide * 0.10, down + thick * 0.62), width: wide * 0.95, height: thick * 0.42),
        _p
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(Offset(-wide * 0.10, down + thick * 0.62), wide * 0.48, [Colors.white.withValues(alpha: 0.42), Colors.white.withValues(alpha: 0)]));
    if (lit > 0.01) canvas.drawRect(const Rect.fromLTRB(-1, -1, 1, 1), _p..shader = null..color = colour.withValues(alpha: 0.30 * lit));
    canvas.restore();
    if (h > 0.012) {
      _shade(canvas, inner, Offset(0, up), Offset(0, down), [c.cavityDeep, c.cavityDeep, c.cavity], const [0, 0.45, 1]);
      canvas.save();
      canvas.clipPath(inner);
      // The tongue lying low, and the edges of the upper teeth.
      if (open > 0.25 && round < 0.5) {
        final y = down * 0.98;
        canvas.drawOval(Rect.fromCenter(center: Offset(0, y + 0.05), width: w * 1.25, height: h * 0.85), _p..color = const Color(0xFF000000)..shader = ui.Gradient.radial(Offset(0, y - 0.08), w * 0.7, [c.tongueTop, c.tongue, c.tongueDeep], const [0, 0.5, 1]));
        _line(canvas, Path()..moveTo(0, y - h * 0.30)..lineTo(0, y + 0.1), c.tongueDeep.withValues(alpha: 0.55), 0.014);
      }
      _teethFront(canvas, bite > 0.05 ? down * 1.02 : up + 0.055 + 0.085 * (1 - round * 0.7), w);
      canvas.restore();
      _line(canvas, inner, c.lipDeep, 0.018);
    } else {
      _line(canvas, Path()..moveTo(-w * 1.05, 0)..cubicTo(-w * 0.5, -0.045, -w * 0.18, 0.02, 0, 0.018)..cubicTo(w * 0.18, 0.02, w * 0.5, -0.045, w * 1.05, 0),
          Color.lerp(c.lipDeep, c.cavityDeep, 0.6)!, 0.03);
    }
    _line(canvas, outer, Color.lerp(c.lipDeep, c.skinEdge, 0.4)!.withValues(alpha: 0.6), 0.016);
    if (lit > 0.01) _line(canvas, outer, colour.withValues(alpha: 0.9 * lit), 0.030);
  }

  /// The upper front teeth hanging to [edge].
  void _teethFront(Canvas canvas, double edge, double w) {
    const widths = [0.150, 0.118, 0.122, 0.11, 0.10];
    for (final side in const [1.0, -1.0]) {
      var x = 0.004;
      for (final (i, tw) in widths.indexed) {
        if (x > w) break;
        final y = edge - const [0.0, 0.018, 0.004, 0.02, 0.03][i];
        final rect = Rect.fromLTRB(math.min(x * side, (x + tw - 0.008) * side), y - 0.34, math.max(x * side, (x + tw - 0.008) * side), y);
        canvas.drawRRect(RRect.fromRectAndCorners(rect, bottomLeft: const Radius.circular(0.035), bottomRight: const Radius.circular(0.035)),
            _p..color = const Color(0xFF000000)..shader = ui.Gradient.linear(Offset(0, y - 0.22), Offset(0, y), [Color.lerp(c.enamelShade, c.cavity, 0.35 + i * 0.08)!, Color.lerp(c.enamel, c.cavity, i * 0.09)!]));
        x += tw;
      }
    }
  }
}
