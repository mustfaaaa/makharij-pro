import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../data/makharij.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/app_typography.dart';

/// What the head in profile shows.
///
/// [letter] lights the makhraj of one letter (or cycles through several); the
/// others act out a rule: where the sound goes and what moves.
enum MakhrajScene { areas, letter, qalqalah, madd, ghunnah, ikhfa, idgham, iqlab, izhar }

extension MakhrajSceneCaption on MakhrajScene {
  /// One line under the drawing. [letter] has none: the screen names the makhraj.
  String get caption => switch (this) {
        MakhrajScene.areas => 'Five areas; the throat in three.',
        MakhrajScene.letter => '',
        MakhrajScene.qalqalah => 'A small bounce as the letter is released.',
        MakhrajScene.madd => 'The voice runs on through the open mouth.',
        MakhrajScene.ghunnah => 'The sound leaves through the nose.',
        MakhrajScene.ikhfa => 'The tongue does not quite touch; the noon is hidden in the nose.',
        MakhrajScene.idgham => 'The noon merges into the letter after it.',
        MakhrajScene.iqlab => 'Noon turns to meem; the lips close.',
        MakhrajScene.izhar => 'The noon is said clearly, then the throat letter, with no ghunnah.',
      };

  /// The scene for a lesson item's `rule`, or null when the rule has none.
  static MakhrajScene? forRule(String? rule) => switch (rule) {
        'madd' => MakhrajScene.madd,
        'ghunnah' => MakhrajScene.ghunnah,
        'qalqalah' => MakhrajScene.qalqalah,
        'ikhfa' => MakhrajScene.ikhfa,
        'idgham' => MakhrajScene.idgham,
        'iqlab' => MakhrajScene.iqlab,
        'izhar' => MakhrajScene.izhar,
        _ => null,
      };
}

/// A Tajweed diagram of the head in profile, facing left (the way Arabic is
/// read), with the five areas where letters are made: the jawf (the open
/// mouth), the throat in three bands, the tongue, the lips and the nose.
///
/// It is drawn on the launch screen's geometry (`MakharijLaunch`) and animates
/// on its own ticker. With animations turned off in the system it shows one
/// still, representative frame. [counts], for madd and ghunnah, adds a row of
/// beats that fills as the sound is held; [legend] names the five areas.
class MakhrajHead extends StatefulWidget {
  final MakhrajScene scene;

  /// Makhraj ids (see `makharij`) for [MakhrajScene.letter]. Several are
  /// shown in turn, a few seconds each.
  final List<String> makhraj;
  final int? counts;
  final bool legend;
  const MakhrajHead({super.key, required this.scene, this.makhraj = const [], this.counts, this.legend = false});

  @override
  State<MakhrajHead> createState() => _MakhrajHeadState();
}

class _MakhrajHeadState extends State<MakhrajHead> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<double> _t = ValueNotifier(0);
  Duration _base = Duration.zero;
  Duration _last = Duration.zero;
  bool _still = false;

  void _tick(Duration elapsed) {
    _last = elapsed;
    _t.value = (elapsed - _base).inMicroseconds / 1e6;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still == _still && (_ticker.isActive || still)) return;
    _still = still;
    if (still) {
      _ticker.stop();
      _t.value = _stillTime(widget.scene);
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(MakhrajHead old) {
    super.didUpdateWidget(old);
    if (old.scene != widget.scene || !listEquals(old.makhraj, widget.makhraj) || old.counts != widget.counts) {
      // A new scene starts from its beginning.
      _base = _last;
      _t.value = _still ? _stillTime(widget.scene) : 0;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = dark ? MakhrajPalette.dark : MakhrajPalette.light;
    final makhraj = [for (final id in widget.makhraj) if (makharij[id] != null) makharij[id]!];
    final head = AspectRatio(
      aspectRatio: MakhrajHeadPainter.box.width / MakhrajHeadPainter.box.height,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: MakhrajHeadPainter(
            scene: widget.scene,
            makhraj: makhraj,
            time: _t,
            palette: palette,
            still: _still,
          ),
        ),
      ),
    );
    final counts = widget.counts;
    return Semantics(
      image: true,
      label: _semantics(makhraj),
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: head),
            if (counts != null && counts > 0) ...[
              const SizedBox(height: 12),
              ValueListenableBuilder<double>(
                valueListenable: _t,
                builder: (context, t, _) => _CountRow(
                  counts: counts,
                  fill: [
                    for (var i = 0; i < counts; i++)
                      _still ? 1.0 : MakhrajHeadPainter.countFill(widget.scene, counts, t, i),
                  ],
                  colour: widget.scene == MakhrajScene.ghunnah ? palette.khayshum : palette.jawf,
                ),
              ),
            ],
            if (widget.legend) ...[
              const SizedBox(height: 12),
              ValueListenableBuilder<double>(
                valueListenable: _t,
                builder: (context, t, _) => _Legend(
                  palette: palette,
                  current: widget.scene == MakhrajScene.areas && !_still ? MakhrajHeadPainter.currentArea(t) : null,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _semantics(List<Makhraj> makhraj) {
    if (widget.scene == MakhrajScene.letter && makhraj.isNotEmpty) {
      return 'Diagram of the head: ${makhraj.map((m) => m.name.toLowerCase()).join(', then ')}';
    }
    return 'Diagram of the head. ${widget.scene.caption}';
  }

  static double _stillTime(MakhrajScene scene) => switch (scene) {
        MakhrajScene.areas => 0,
        // Halfway through a letter's cycle: the tongue (or lip) is at its place.
        MakhrajScene.letter => 1.0,
        MakhrajScene.qalqalah => 0.25,
        MakhrajScene.madd => 2,
        MakhrajScene.ghunnah => 0.6,
        MakhrajScene.ikhfa => 1,
        MakhrajScene.idgham => 0.62 * 2.8,
        MakhrajScene.iqlab => 0.6 * 2.4,
        MakhrajScene.izhar => 0.2 * 2.6,
      };
}

class _CountRow extends StatelessWidget {
  final int counts;
  final List<double> fill;
  final Color colour;
  const _CountRow({required this.counts, required this.fill, required this.colour});

  @override
  Widget build(BuildContext context) {
    final held = fill.where((f) => f >= 0.5).length;
    return Row(
      children: [
        Text('Hold for $counts counts', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: AppColors.textSecondary)),
        const SizedBox(width: 12),
        Expanded(
          child: Row(
            children: [
              for (var i = 0; i < counts; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: SizedBox(
                      height: 6,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ColoredBox(color: AppColors.border),
                          FractionallySizedBox(
                            alignment: AlignmentDirectional.centerStart,
                            widthFactor: fill[i].clamp(0.0, 1.0),
                            child: ColoredBox(color: colour),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 16,
          child: Text('$held', textAlign: TextAlign.end, style: AppTypography.numeric(fontSize: 14, color: AppColors.textPrimary)),
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  final MakhrajPalette palette;
  final MakhrajArea? current;
  const _Legend({required this.palette, required this.current});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 14,
      runSpacing: 6,
      children: [
        for (final (area, name) in makhrajLegend)
          Builder(builder: (context) {
            final colour = palette.of(area);
            final on = current != null && _sameArea(current!, area);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: on ? 11 : 8,
                  height: on ? 11 : 8,
                  decoration: BoxDecoration(
                    color: colour,
                    shape: BoxShape.circle,
                    boxShadow: on ? [BoxShadow(color: colour.withValues(alpha: 0.6), blurRadius: 8)] : null,
                  ),
                ),
                const SizedBox(width: 6),
                Text(name, style: style?.copyWith(color: on ? AppColors.textPrimary : AppColors.textSecondary)),
              ],
            );
          }),
      ],
    );
  }

  static bool _sameArea(MakhrajArea a, MakhrajArea b) => a == b || (_isHalq(a) && _isHalq(b));
}

bool _isHalq(MakhrajArea a) => a == MakhrajArea.halqDeep || a == MakhrajArea.halqMiddle || a == MakhrajArea.halqNear;

/// The diagram's colours: one per area, its own set in each theme.
///
/// These are a legend's colours, not brand or Tajweed-rule colours: five
/// areas need five hues that tell apart at a glance, in both themes.
class MakhrajPalette {
  final Color skin;
  final Color line;
  final double lineOpacity;
  final double innerOpacity;
  final double idle;
  final Color jawf;
  final Color halq;
  final Color lisaan;
  final Color shafatain;
  final Color khayshum;
  final Color spark;
  final Color flow;
  final Color nasalFlow;
  final Color halqText;

  /// The teeth, and the gums they stand in: not areas of their own, but what
  /// the tongue and lips press on.
  final Color tooth;
  final Color gum;
  const MakhrajPalette({
    required this.skin,
    required this.line,
    required this.lineOpacity,
    required this.innerOpacity,
    required this.idle,
    required this.jawf,
    required this.halq,
    required this.lisaan,
    required this.shafatain,
    required this.khayshum,
    required this.spark,
    required this.flow,
    required this.nasalFlow,
    required this.halqText,
    required this.tooth,
    required this.gum,
  });

  Color of(MakhrajArea area) => switch (area) {
        MakhrajArea.jawf => jawf,
        MakhrajArea.halqDeep || MakhrajArea.halqMiddle || MakhrajArea.halqNear => halq,
        MakhrajArea.lisaan => lisaan,
        MakhrajArea.shafatain => shafatain,
        MakhrajArea.khayshum => khayshum,
      };

  static const dark = MakhrajPalette(
    skin: Color(0x0FFBF7EE),
    line: Color(0xFFDCD5C6),
    lineOpacity: 0.7,
    innerOpacity: 0.35,
    idle: 0.16,
    jawf: Color(0xFFEFA556),
    halq: Color(0xFFDD6FA2),
    lisaan: Color(0xFF75A3E8),
    shafatain: Color(0xFFEF7166),
    khayshum: Color(0xFF3FC7B2),
    spark: Color(0xFFFFF3D1),
    flow: Color(0xFFF4D797),
    nasalFlow: Color(0xFF8FE6D7),
    halqText: Color(0xFFF6C7DC),
    tooth: Color(0xFFD9D2C3),
    gum: Color(0xFFB0646C),
  );

  static const light = MakhrajPalette(
    skin: Color(0xFFF6E7D8),
    line: Color(0xFF8C6A55),
    lineOpacity: 0.9,
    innerOpacity: 0.45,
    idle: 0.14,
    jawf: Color(0xFFE08E3C),
    halq: Color(0xFFB3477A),
    lisaan: Color(0xFF3A6FB8),
    shafatain: Color(0xFFC8413F),
    khayshum: Color(0xFF1F8A7E),
    spark: Color(0xFFFFFBF0),
    flow: Color(0xFFC9852F),
    nasalFlow: Color(0xFF1F8A7E),
    halqText: Color(0xFF8E2F5C),
    tooth: Color(0xFFFFFCF6),
    gum: Color(0xFFE2A097),
  );
}

// ── geometry ────────────────────────────────────────────────────────────────

/// Absolute M / C / L / Z path data, the subset the diagram is written in.
Path _svg(String d) {
  final path = Path();
  final tokens = RegExp(r'[MCLZ]|-?\d+(?:\.\d+)?').allMatches(d).map((m) => m.group(0)!).toList();
  var i = 0;
  double n() => double.parse(tokens[i++]);
  String command = 'M';
  while (i < tokens.length) {
    final token = tokens[i];
    if (token.length == 1 && 'MCLZ'.contains(token)) {
      command = token;
      i++;
      if (command == 'Z') {
        path.close();
        continue;
      }
    }
    switch (command) {
      case 'M':
        path.moveTo(n(), n());
        command = 'L';
      case 'L':
        path.lineTo(n(), n());
      case 'C':
        path.cubicTo(n(), n(), n(), n(), n(), n());
    }
  }
  return path;
}

const String _dHead = 'M190 382 C190 350 196 322 212 300 C232 272 240 234 232 196 C222 146 180 116 132 118 '
    'C94 120 70 144 64 176 C62 188 58 196 50 206 C44 214 42 222 48 226 C54 229 60 230 60 236 '
    'C60 240 56 243 57 247 C58 252 64 252 63 257 C62 262 57 264 60 270 C64 278 76 280 84 286 '
    'C96 294 118 296 128 304 C134 312 134 340 132 382';
const String _dNasal = 'M60 222 C80 208 112 202 142 208 C156 211 164 222 162 236';
const String _dThroat = 'M166 240 C170 262 170 300 168 330 C167 350 166 366 164 382';

/// The roof of the mouth, front to back: the gum ridge behind the upper front
/// teeth, the hard palate, the soft palate, and the uvula hanging from it.
const String _dPalate = 'M73.5 240 C76 239.6 78.5 238.6 81 236.6 C86 232.6 94 229.6 106 229 '
    'C116 228.5 126 229.5 133 232 C140 234.5 147 239 151 246 C152.2 248.4 152.4 250.6 151.6 252.4';

/// [_dPalate] drawn back to front, to close the nasal cavity above it.
const String _dPalateBack = 'L151.6 252.4 C152.4 250.6 152.2 248.4 151 246 C147 239 140 234.5 133 232 '
    'C126 229.5 116 228.5 106 229 C94 229.6 86 232.6 81 236.6 C78.5 238.6 76 239.6 73.5 240';

/// The soft palate's upper side: what lifts to close the nose off.
const String _dVelum = 'M133 230.4 C141 229.8 149 233.4 155 242 C156.4 245 155 250 151.6 252.4';
const String _dEpiglottis = 'M152.4 300 C154.6 296.4 157.2 293.2 160.2 291.6';
const String _dGlottis = 'M152.8 348 C156 347 159.6 346 163 345';
const String _dUpperIncisor = 'M65.6 239 C64.8 243 64.8 247.5 65.4 252.2 C66.4 252.9 67.6 252.9 68.7 252.5 '
    'C70.2 248.5 71.8 244 73.6 240 C71 239.2 68 238.8 65.6 239 Z';
const String _dLowerIncisor = 'M67.4 267 C66.9 262.5 67.2 258 68 254.6 C68.9 254.1 70 254.1 70.9 254.5 '
    'C71.8 258.5 73 262.8 74.4 267 C72 267.6 69.6 267.6 67.4 267 Z';
const String _dUpperGum = 'M65.2 240.4 C64.6 236.6 65 233 66.2 230 C69.6 231 73 233.4 76.2 236.4 '
    'C77.4 237.4 78.2 238.2 78.5 238.6 C76 239.6 75 240 73.6 240 C71 239.2 68 238.8 65.6 239 Z';
/// The lips in section: each runs from the face's outline back to the front
/// teeth, and they meet where the outline turns in.
const String _dUpperLip = 'M60 236 C60 240 56 243 57 247 C57.5 249.5 59.25 250.75 60.75 252 '
    'C62.4 252.7 63.9 252.6 65.3 251.4 C65 247.6 65 243.6 65.6 239.4 C63.8 238.4 61.8 237.2 60 236 Z';
const String _dLowerLip = 'M60.75 252 C62.25 253.25 63.5 254.5 63 257 C62 262 57 264 60 270 '
    'C62.6 270.8 65.6 270.4 67.2 268.2 C66.8 263.6 67.1 259 67.9 255.2 C65.6 254.4 63 253.4 60.75 252 Z';
const String _dLowerGum ='M66.8 266.2 C66.2 270 66.8 274 68.2 277 C71.2 276 74.2 273 77 270 '
    'C76 268.8 75.2 267.6 74.4 267 C72 267.6 69.6 267.6 67.4 267 Z';

/// The voice's way out: up the throat, over the tongue, between the front
/// teeth and out through the lips.
const String _dSound = 'M160 360 C160 330 160 300 160 280 C160 266 156 258 151 255.2 C146 252 140 247 130 242 '
    'C120 237 100 236 88 239.5 C80 242 74 247 69.8 253.4 L60 253.8 L22 254';

/// Up the throat, behind the soft palate, along the nose and out.
const String _dNasalRoute = 'M160 360 C160 330 160 300 160 270 C160 252 160 240 152 230 C142 220 122 216 100 216.5 '
    'C84 217 70 220 56 223 L24 222';

/// The narrow stream of ص ز س: over the tongue's tip, out between the teeth.
const String _dWhistle = 'M94 241.2 C86 240.8 80 241.4 76 244.4 C72.8 247 70.8 251 69.8 253.4 L58 253.8';

/// Tongue shapes, as 17 points: the tip; then five curves (three points each)
/// along its top, from the tip back to the root; then the last control point
/// of the curve back up its underside to the tip. Every shape has the same
/// structure, so the tongue moves by moving between them.
const List<double> _restTongue = [
  74.6, 257.6, //
  76.5, 253.6, 80.5, 250.6, 87, 249, //
  95, 247, 105, 245, 117, 244.5, //
  129, 244.4, 139, 247, 144.6, 252.6, //
  150.4, 258, 152.6, 266, 152.5, 279, //
  152, 292, 151, 304, 153, 316, //
  74.8, 260.6,
];

/// Where the tongue goes for each makhraj it makes. Shapes not listed keep it
/// at rest (the throat, the lips, the open mouth).
const Map<String, List<double>> _tonguePoses = {
  // The back of the tongue rises to the soft palate, by the uvula.
  'aqsal_lisan_qaf': [
    74.6, 257.6, 76.5, 253.6, 80.5, 250.6, 87, 249, 95, 247, 105, 245, 117, 243.6, //
    128.6, 242.6, 138.4, 238.2, 145.4, 239.8, 150.2, 240.6, 153, 257, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 74.8, 260.6,
  ],
  // A little further forward: where the hard palate turns soft.
  'aqsal_lisan_kaf': [
    74.6, 257.6, 76.5, 253.6, 80.5, 250.6, 87, 248.6, 95, 246.4, 106, 242.6, 117, 239.6, //
    124, 237.2, 128.4, 232.8, 133.4, 232.8, 140.6, 234.6, 152.6, 252, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 74.8, 260.6,
  ],
  // The middle of the tongue to the middle of the hard palate.
  'wasat_al_lisan': [
    74.6, 257.6, 76.4, 253.4, 79.6, 249.2, 85.6, 245, 92, 236.6, 99.4, 230.6, 109, 229.6, //
    121, 229.4, 136, 235.6, 145, 247, 150, 253, 153, 264, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 74.8, 260.6,
  ],
  // The side of the tongue to the upper back teeth.
  'janib_al_lisan': [
    74.6, 257.6, 76.5, 253, 80.5, 249.6, 87, 247, 94, 243.4, 103, 240.8, 115, 240.6, //
    127, 240.4, 138, 243.4, 145, 249.6, 151, 255, 152.6, 265, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 74.8, 260.6,
  ],
  // The edge of the tip along the gum ridge.
  'taraf_al_lisan_lam': [
    75.8, 240.9, 76.7, 239.2, 79.4, 238.2, 83.6, 236.9, 92, 235.8, 104, 242, 117, 244.3, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 75.5, 245,
  ],
  // The tip on the gums, just above the teeth.
  'taraf_al_lisan_noon': [
    74.4, 241.5, 75.2, 240.1, 77.6, 239.4, 81.6, 239.4, 90, 239.8, 103, 243, 116.5, 244.3, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 74.4, 246,
  ],
  // The top of the tip on the gums, a little further in than noon.
  'taraf_al_lisan_reh': [
    76.4, 241, 76.9, 239.6, 78.6, 238.8, 82.6, 238.2, 91, 238, 103.5, 242.6, 117, 244.3, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 76.2, 245.4,
  ],
  // The tip against the back of the upper front teeth, where they meet the gum.
  'taraf_al_lisan_tdt': [
    71.9, 242.9, 72.5, 241.1, 75.4, 240.5, 80, 240.9, 88, 241.4, 102, 243, 116, 244.3, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 72.4, 247,
  ],
  // The tip down by the lower front teeth, the blade close under the gums.
  'taraf_al_lisan_szs': [
    71.7, 255.9, 72.6, 252.6, 74.6, 246.8, 78.6, 243.2, 86, 242.2, 101, 244.2, 116.5, 244.5, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 72.6, 258.5,
  ],
  // The tip forward, touching the edges of the upper front teeth.
  'taraf_al_lisan_thdhz': [
    65.3, 253.5, 66.2, 252.9, 69.4, 253.1, 73.8, 252.4, 84, 250.6, 100, 246.6, 116, 244.6, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 67.6, 255.9,
  ],
};

/// The teeth and gums a makhraj presses on, which light with it.
enum _Part { upperTooth, lowerTooth, gum, molars }

const Map<String, _Part> _touches = {
  'taraf_al_lisan_tdt': _Part.upperTooth,
  'taraf_al_lisan_thdhz': _Part.upperTooth,
  'batn_ush_shafah': _Part.upperTooth,
  'taraf_al_lisan_szs': _Part.lowerTooth,
  'taraf_al_lisan_lam': _Part.gum,
  'taraf_al_lisan_noon': _Part.gum,
  'taraf_al_lisan_reh': _Part.gum,
  'janib_al_lisan': _Part.molars,
};

Path _tongueLine(List<double> p) => Path()
  ..moveTo(p[0], p[1])
  ..cubicTo(p[2], p[3], p[4], p[5], p[6], p[7])
  ..cubicTo(p[8], p[9], p[10], p[11], p[12], p[13])
  ..cubicTo(p[14], p[15], p[16], p[17], p[18], p[19])
  ..cubicTo(p[20], p[21], p[22], p[23], p[24], p[25])
  ..cubicTo(p[26], p[27], p[28], p[29], p[30], p[31]);

/// The whole tongue: its top, then along the floor of the mouth and up its
/// underside to the tip.
Path _tongueBody(List<double> p) => _tongueLine(p)
  ..lineTo(139, 315)
  ..cubicTo(120, 305, 97, 291, 84, 279)
  ..cubicTo(79, 274.5, 76, 270, 75.5, 266)
  ..cubicTo(75.2, 262, p[32], p[33], p[0], p[1])
  ..close();

List<double> _lerpPose(List<double> a, List<double> b, double t) => [for (var i = 0; i < a.length; i++) a[i] + (b[i] - a[i]) * t];

class _Dot {
  final Offset at;
  final double radius;
  final double opacity;
  const _Dot(this.at, this.radius, this.opacity);
}

class _Ring {
  final Offset at;
  final double radius;
  final double opacity;
  final Color? colour;
  const _Ring(this.at, this.radius, this.opacity, [this.colour]);
}

class _Flow {
  final ui.PathMetric route;
  final int count;
  final double speed;
  final double amount;
  final Color colour;
  const _Flow(this.route, this.count, this.speed, this.amount, this.colour);
}

class _Text {
  final String text;
  final Offset at;
  final double size;
  final double opacity;
  final Color colour;
  final bool arabic;
  const _Text(this.text, this.at, this.size, this.opacity, this.colour, {this.arabic = true});
}

/// The name of the spot a letter is made at, written above it with a line down to it.
class _Label {
  final String text;
  final Offset point;
  final Color colour;
  final double opacity;
  const _Label(this.text, this.point, this.colour, this.opacity);
}

/// Everything that changes from frame to frame.
class _Frame {
  final Map<MakhrajArea, double> lit = {};
  final Map<MakhrajArea, double> glow = {};
  double lipClose = 0;
  bool lowerLipOnly = false;

  /// How far the lower lip has risen to the upper front teeth, for ف.
  double lowerLipUp = 0;
  double tongueDy = 0;

  /// The tongue's shape is [_restTongue] moved [contact] of the way to [pose].
  List<double>? pose;
  double contact = 0;
  final Map<_Part, double> touched = {};
  Color? touchColour;
  final List<_Dot> dots = [];
  final List<_Ring> rings = [];
  final List<_Flow> flows = [];
  final List<_Text> texts = [];
  (Offset, Offset, Color)? leader;
  _Label? label;
}

double _seg(double t, double start, double dur) => ((t - start) / dur).clamp(0.0, 1.0);
double _eOut(double x) => Curves.easeOutCubic.transform(x.clamp(0.0, 1.0));
double _eIO(double x) => Curves.easeInOutCubic.transform(x.clamp(0.0, 1.0));
double _frac(double x) => x - x.floorToDouble();

class MakhrajHeadPainter extends CustomPainter {
  final MakhrajScene scene;
  final List<Makhraj> makhraj;
  final ValueListenable<double> time;
  final MakhrajPalette palette;
  final bool still;

  MakhrajHeadPainter({
    required this.scene,
    required this.makhraj,
    required this.time,
    required this.palette,
    required this.still,
  }) : super(repaint: time);

  /// The design box the geometry is drawn in.
  static const Rect box = Rect.fromLTWH(14, 110, 236, 266);

  /// The mouth and upper throat, at [box]'s proportions: a letter made there
  /// is shown closer, where its point is not lost in the whole head.
  static const Rect mouth = Rect.fromLTWH(26, 150, 168, 189.4);

  /// The lips, the front teeth and the gums behind them, closer still: the
  /// letters of the tongue's tip and of the lips differ by a tooth's width.
  static const Rect front = Rect.fromLTWH(34, 196, 92, 103.7);

  static const Set<String> _frontMakharij = {
    'taraf_al_lisan_lam',
    'taraf_al_lisan_noon',
    'taraf_al_lisan_reh',
    'taraf_al_lisan_tdt',
    'taraf_al_lisan_szs',
    'taraf_al_lisan_thdhz',
    'batn_ush_shafah',
    'ash_shafatain',
  };

  Rect get _view {
    if (scene != MakhrajScene.letter || makhraj.isEmpty) return box;
    if (makhraj.any((m) => m.area == MakhrajArea.halqDeep || m.area == MakhrajArea.jawf)) return box;
    if (makhraj.every((m) => _frontMakharij.contains(m.id))) return front;
    return mouth;
  }

  static final Path _head = _svg(_dHead);
  static final Path _skin = _svg('$_dHead Z');
  static final Path _palate = _svg(_dPalate);
  static final Path _velum = _svg(_dVelum);
  static final Path _nasal = _svg(_dNasal);
  static final Path _throat = _svg(_dThroat);
  static final Path _epiglottis = _svg(_dEpiglottis);
  static final Path _glottis = _svg(_dGlottis);
  static final Path _upperIncisor = _svg(_dUpperIncisor);
  static final Path _lowerIncisor = _svg(_dLowerIncisor);
  static final Path _upperGum = _svg(_dUpperGum);
  static final Path _lowerGum = _svg(_dLowerGum);

  /// The upper back teeth. They are at the sides of the mouth, not on the
  /// middle line the rest is cut along, so they are drawn faint.
  static final Path _molars = () {
    final path = Path();
    for (final x in const [93.0, 105.5, 118.0]) {
      path.addPath(
        _svg('M$x 235.5 C${x - 0.5} 238 $x 240.6 ${x + 2} 241.2 C${x + 4} 241.6 ${x + 7} 241.6 ${x + 9} 241.2 '
            'C${x + 11} 240.6 ${x + 11.5} 238 ${x + 11} 235.5 C${x + 7.5} 234.6 ${x + 3.5} 234.6 $x 235.5 Z'),
        Offset.zero,
      );
    }
    return path;
  }();
  static final Path _khayshum = _svg('$_dNasal L157 244 $_dPalateBack L66 232 Z');

  /// The mouth's open space, down into the tongue: the tongue is cut out of it
  /// each frame, so what is left is the air above it, however it moves.
  static final Path _cavity = _svg('$_dPalate L152.6 282 L140 290 L110 276 L84 266 L74 261 L70.9 254.5 L68.7 252.5 Z');
  static final Path _halq = _svg('$_dThroat L150 382 L153 316 C151 304 152 292 152.5 279 C152.6 268 154.4 260 156.6 254 Z');
  static final Path _restLine = _tongueLine(_restTongue);
  static final Path _restBody = _tongueBody(_restTongue);
  static final Path _jawfAtRest = Path.combine(PathOperation.difference, _cavity, _restBody);
  static final ui.PathMetric _soundRoute = _svg(_dSound).computeMetrics().first;
  static final ui.PathMetric _nasalRoute = _svg(_dNasalRoute).computeMetrics().first;
  static final ui.PathMetric _whistleRoute = _svg(_dWhistle).computeMetrics().first;
  static const Map<MakhrajArea, Rect> _halqBands = {
    MakhrajArea.halqNear: Rect.fromLTRB(130, 228, 190, 292),
    MakhrajArea.halqMiddle: Rect.fromLTRB(130, 292, 190, 336),
    MakhrajArea.halqDeep: Rect.fromLTRB(130, 336, 190, 392),
  };

  /// The throat cut into its three bands as paths of their own, so a band's
  /// glow can spread past its edge instead of being cut square by a clip.
  static final Map<MakhrajArea, Path> _halqBandPaths = {
    for (final band in _halqBands.entries)
      band.key: Path.combine(PathOperation.intersect, _halq, Path()..addRect(band.value)),
  };
  static final Path _upperLip = _svg(_dUpperLip);
  static final Path _lowerLip = _svg(_dLowerLip);
  static const Offset _letterSlot = Offset(38, 150);
  static const Offset _noonPoint = Offset(75, 240);
  static const Offset _lipsPoint = Offset(61.4, 252.6);

  /// Qalqalah's five letters, where each bounces, and the tongue shape it
  /// bounces from (none for ب, which is the lips).
  static const List<(String, Offset, String?)> _qalqalah = [
    ('ق', Offset(145.4, 239.4), 'aqsal_lisan_qaf'),
    ('ط', Offset(72.7, 241.6), 'taraf_al_lisan_tdt'),
    ('ب', Offset(61.4, 252.6), null),
    ('ج', Offset(108, 229.4), 'wasat_al_lisan'),
    ('د', Offset(72.7, 241.6), 'taraf_al_lisan_tdt'),
  ];

  static const List<MakhrajArea> _areaCycle = [
    MakhrajArea.shafatain,
    MakhrajArea.lisaan,
    MakhrajArea.jawf,
    MakhrajArea.khayshum,
    MakhrajArea.halqNear,
    MakhrajArea.halqMiddle,
    MakhrajArea.halqDeep,
  ];
  static const double _areaStart = 0.6;
  static const double _areaPeriod = 1.1;
  static const double _qalqalahPeriod = 1.2;
  static const double _letterPeriod = 2.0;
  static const double _letterHold = 4.0;

  /// The part of a letter's cycle the tongue (or lip) takes to reach its place.
  static const double _reach = 0.22;
  static const double _countLead = 0.4;

  /// The area [MakhrajScene.areas] is lighting at [t], for the legend.
  static MakhrajArea? currentArea(double t) {
    if (t < _areaStart) return null;
    return _areaCycle[((t - _areaStart) / _areaPeriod).floor() % _areaCycle.length];
  }

  static double _countDuration(MakhrajScene scene) => scene == MakhrajScene.ghunnah ? 0.8 : 0.55;
  static double _countCycle(MakhrajScene scene, int counts) => _countLead + counts * _countDuration(scene) + 1.1;

  /// How far beat [i] of [counts] has filled at [t], 0..1, for the count row.
  static double countFill(MakhrajScene scene, int counts, double t, int i) {
    final dur = _countDuration(scene);
    final f = t % _countCycle(scene, counts);
    return _seg(f, _countLead + i * dur, dur);
  }

  // Paints are made once; only colours change per frame.
  final Paint _fill = Paint();
  final Paint _glow = Paint();
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final Map<String, TextPainter> _textCache = {};

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final f = _frame(t);
    final view = _view;
    final k = math.min(size.width / view.width, size.height / view.height);
    // Closer views keep lines and marks near the size they are in the whole
    // head, rather than growing with the zoom.
    final zoom = box.width / view.width;
    final lw = 1 / math.pow(zoom, 0.7);
    final mark = 1 / math.pow(zoom, 0.6);
    canvas.save();
    canvas.translate((size.width - view.width * k) / 2, (size.height - view.height * k) / 2);
    canvas.scale(k);
    canvas.translate(-view.left, -view.top);
    // A close-up is a crop of the head: rounded, like a tile, rather than cut square.
    canvas.clipRRect(RRect.fromRectAndRadius(view, Radius.circular(view == box ? 0 : 10 * view.width / mouth.width)));

    _fill.color = palette.skin;
    canvas.drawPath(_skin, _fill);

    final pose = f.pose;
    final tongue = pose != null && f.contact > 0.001 ? _lerpPose(_restTongue, pose, f.contact.clamp(0.0, 1.0)) : null;
    final moved = tongue != null;
    final shift = Offset(0, f.tongueDy);
    var tongueBody = tongue != null ? _tongueBody(tongue) : _restBody;
    var tongueLine = tongue != null ? _tongueLine(tongue) : _restLine;
    if (f.tongueDy != 0) {
      tongueBody = tongueBody.shift(shift);
      tongueLine = tongueLine.shift(shift);
    }
    final jawf = moved || f.tongueDy != 0 ? Path.combine(PathOperation.difference, _cavity, tongueBody) : _jawfAtRest;

    _region(canvas, _khayshum, MakhrajArea.khayshum, f);
    _region(canvas, jawf, MakhrajArea.jawf, f);
    for (final band in _halqBandPaths.entries) {
      _region(canvas, band.value, band.key, f);
    }
    _region(canvas, tongueBody, MakhrajArea.lisaan, f);
    _line(canvas, tongueLine, palette.innerOpacity + 0.15, 1.2 * lw);

    final touch = f.touchColour ?? palette.lisaan;
    _tooth(canvas, _molars, f.touched[_Part.molars] ?? 0, touch, lw, faint: true);
    _gum(canvas, _upperGum, f.touched[_Part.gum] ?? 0, touch, lw);
    _gum(canvas, _lowerGum, 0, touch, lw);
    _lips(canvas, f);
    // The front teeth over the lips: for ف the upper teeth rest on the lower lip.
    _tooth(canvas, _upperIncisor, f.touched[_Part.upperTooth] ?? 0, touch, lw);
    _tooth(canvas, _lowerIncisor, f.touched[_Part.lowerTooth] ?? 0, touch, lw);

    _line(canvas, _head, palette.lineOpacity, 1.4 * lw);
    for (final p in [_palate, _nasal, _throat]) {
      _line(canvas, p, palette.innerOpacity, 1.1 * lw);
    }
    for (final p in [_velum, _epiglottis, _glottis]) {
      _line(canvas, p, palette.innerOpacity * 0.8, 0.9 * lw);
    }

    for (final flow in f.flows) {
      _drawFlow(canvas, flow, t, lw, mark);
    }
    for (final ring in f.rings) {
      if (ring.opacity <= 0.01) continue;
      _stroke
        ..color = (ring.colour ?? palette.flow).withValues(alpha: ring.opacity.clamp(0.0, 1.0))
        ..strokeWidth = 1.2 * lw
        ..maskFilter = null;
      canvas.drawCircle(ring.at, ring.radius * mark, _stroke);
    }
    for (final dot in f.dots) {
      if (dot.opacity <= 0.01) continue;
      _glow
        ..color = palette.flow.withValues(alpha: (0.85 * dot.opacity).clamp(0.0, 1.0))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * mark);
      canvas.drawCircle(dot.at, dot.radius * 2.3 * mark, _glow);
      _fill.color = palette.spark.withValues(alpha: dot.opacity.clamp(0.0, 1.0));
      canvas.drawCircle(dot.at, dot.radius * mark, _fill);
    }
    final leader = f.leader;
    if (leader != null) {
      _stroke
        ..color = leader.$3.withValues(alpha: 0.7)
        ..strokeWidth = 0.8 * lw
        ..maskFilter = null;
      canvas.drawLine(leader.$1, leader.$2, _stroke);
    }
    for (final text in f.texts) {
      if (text.opacity > 0.02) _paintText(canvas, text);
    }
    final label = f.label;
    if (label != null && view != box && label.opacity > 0.02) _paintLabel(canvas, label, view, k, lw, mark);
    canvas.restore();
  }

  void _region(Canvas canvas, Path path, MakhrajArea area, _Frame f) {
    final colour = palette.of(area);
    final a = (f.lit[area] ?? 0).clamp(0.0, 1.0);
    final g = (f.glow[area] ?? 0).clamp(0.0, 1.0);
    if (g > 0.01) {
      _glow
        ..color = colour.withValues(alpha: 0.9 * g)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawPath(path, _glow);
    }
    _fill.color = colour.withValues(alpha: palette.idle + (0.9 - palette.idle) * a);
    canvas.drawPath(path, _fill);
  }

  void _tooth(Canvas canvas, Path path, double lit, Color colour, double lw, {bool faint = false}) {
    final base = faint ? 0.55 : 1.0;
    _fill.color = palette.tooth.withValues(alpha: base);
    canvas.drawPath(path, _fill);
    if (lit > 0.01) {
      _fill.color = colour.withValues(alpha: (0.38 * lit * base).clamp(0.0, 1.0));
      canvas.drawPath(path, _fill);
    }
    _stroke
      ..color = palette.line.withValues(alpha: (palette.innerOpacity + 0.25) * base)
      ..strokeWidth = 0.7 * lw
      ..maskFilter = null;
    canvas.drawPath(path, _stroke);
  }

  void _gum(Canvas canvas, Path path, double lit, Color colour, double lw) {
    _fill.color = palette.gum.withValues(alpha: 0.6);
    canvas.drawPath(path, _fill);
    if (lit > 0.01) {
      _fill.color = colour.withValues(alpha: (0.6 * lit).clamp(0.0, 1.0));
      canvas.drawPath(path, _fill);
    }
  }

  void _lips(Canvas canvas, _Frame f) {
    final colour = palette.shafatain;
    final a = (f.lit[MakhrajArea.shafatain] ?? 0).clamp(0.0, 1.0);
    final g = (f.glow[MakhrajArea.shafatain] ?? 0).clamp(0.0, 1.0);
    final base = palette.idle * 2;
    final c = f.lipClose.clamp(0.0, 1.0);
    final up = f.lowerLipUp.clamp(0.0, 1.0);
    // For ب م the lips press together; for ف the lower lip rises and tucks
    // under the upper front teeth, and the upper lip lifts out of its way.
    final upper = Offset(0, 0.7 * c - 1.2 * up);
    final lower = Offset(1.4 * up, -0.9 * c - 2.4 * up);
    for (final (path, shift, isLower) in [(_upperLip, upper, false), (_lowerLip, lower, true)]) {
      final on = !f.lowerLipOnly || isLower;
      final lip = shift == Offset.zero ? path : path.shift(shift);
      if (on && g > 0.01) {
        _glow
          ..color = colour.withValues(alpha: 0.9 * g)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
        canvas.drawPath(lip, _glow);
      }
      _fill.color = colour.withValues(alpha: base + (0.95 - base) * (on ? a : 0));
      canvas.drawPath(lip, _fill);
    }
  }

  void _line(Canvas canvas, Path path, double opacity, double width) {
    _stroke
      ..color = palette.line.withValues(alpha: opacity)
      ..strokeWidth = width
      ..maskFilter = null;
    canvas.drawPath(path, _stroke);
  }

  void _drawFlow(Canvas canvas, _Flow flow, double t, double lw, double mark) {
    if (flow.amount <= 0.01) return;
    // The route as a dotted line, so the path the air takes stays readable
    // between particles.
    _stroke
      ..color = flow.colour.withValues(alpha: 0.25 * flow.amount)
      ..strokeWidth = 1.5 * lw
      ..maskFilter = null;
    final length = flow.route.length;
    final step = 5.5 * mark;
    for (var d = 0.0; d < length; d += step) {
      canvas.drawPath(flow.route.extractPath(d, math.min(d + 1.5 * mark, length)), _stroke);
    }
    for (var i = 0; i < flow.count; i++) {
      final phase = _frac(t * flow.speed + i / flow.count);
      final at = flow.route.getTangentForOffset(length * phase)?.position;
      if (at == null) continue;
      final a = flow.amount * (phase < 0.08 ? phase / 0.08 : phase > 0.86 ? (1 - phase) / 0.14 : 1);
      _glow
        ..color = flow.colour.withValues(alpha: 0.8 * a)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * mark);
      canvas.drawCircle(at, 4.2 * mark, _glow);
      _fill.color = palette.spark.withValues(alpha: a);
      canvas.drawCircle(at, 1.9 * mark, _fill);
    }
  }

  void _paintText(Canvas canvas, _Text text) {
    final level = (text.opacity * 10).round().clamp(1, 10);
    final key = '${text.text}|${text.size}|${text.colour.toARGB32()}|$level|${text.arabic}';
    final painter = _textCache[key] ??= TextPainter(
      text: TextSpan(
        text: text.text,
        style: text.arabic
            ? AppTypography.arabicWord(fontSize: text.size, color: text.colour.withValues(alpha: level / 10), weight: FontWeight.w700)
            : TextStyle(
                fontFamily: AppTypography.ui,
                fontSize: text.size,
                fontWeight: FontWeight.w600,
                color: text.colour.withValues(alpha: level / 10),
              ),
      ),
      textDirection: text.arabic ? TextDirection.rtl : TextDirection.ltr,
    )..layout();
    // Positions are the text's left edge at its baseline.
    final top = text.at.dy - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    painter.paint(canvas, Offset(text.at.dx, top));
  }

  /// [label]'s text near the top of the close-up, over its point, with a
  /// line straight down to it. Written at a fixed size on screen, whatever
  /// the zoom.
  void _paintLabel(Canvas canvas, _Label label, Rect view, double k, double lw, double mark) {
    final level = (label.opacity * 10).round().clamp(1, 10);
    final size = 10.5 / k;
    final key = 'label|${label.text}|${size.toStringAsFixed(3)}|${label.colour.toARGB32()}|$level';
    final painter = _textCache[key] ??= TextPainter(
      text: TextSpan(
        text: label.text,
        style: TextStyle(
          fontFamily: AppTypography.ui,
          fontSize: size,
          fontWeight: FontWeight.w600,
          color: palette.line.withValues(alpha: level / 10),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final baseline = view == front ? 203.0 : 172.0;
    final x = math.max(view.left + 3 / k, math.min(label.point.dx - 6, view.right - painter.width - 3 / k));
    final top = baseline - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    painter.paint(canvas, Offset(x, top));
    _stroke
      ..color = label.colour.withValues(alpha: 0.75 * label.opacity)
      ..strokeWidth = 0.8 * lw
      ..maskFilter = null;
    canvas.drawLine(Offset(label.point.dx, baseline + 2.5 / k), Offset(label.point.dx, label.point.dy - 4.5 * mark), _stroke);
  }

  // ── scenes ────────────────────────────────────────────────────────────────

  _Frame _frame(double t) {
    final f = _Frame();
    switch (scene) {
      case MakhrajScene.areas:
        _areas(f, t);
      case MakhrajScene.letter:
        _letter(f, t);
      case MakhrajScene.qalqalah:
        _qalqalahScene(f, t);
      case MakhrajScene.madd:
        _madd(f, t);
      case MakhrajScene.ghunnah:
        _ghunnah(f, t);
      case MakhrajScene.ikhfa:
        _ikhfa(f, t);
      case MakhrajScene.idgham:
        _idgham(f, t);
      case MakhrajScene.iqlab:
        _iqlab(f, t);
      case MakhrajScene.izhar:
        _izhar(f, t);
    }
    return f;
  }

  void _set(_Frame f, MakhrajArea area, double lit, [double glow = 0]) {
    f.lit[area] = lit;
    f.glow[area] = glow;
  }

  void _areas(_Frame f, double t) {
    const bandLetters = [('غ خ', 266.0), ('ع ح', 316.0), ('ء ه', 362.0)];
    if (still) {
      for (final area in _areaCycle) {
        _set(f, area, 0.75);
      }
      for (final (letters, y) in bandLetters) {
        f.texts.add(_Text(letters, Offset(175, y), 13, 0.8, palette.halqText));
      }
      return;
    }
    final current = currentArea(t);
    final cf = t >= _areaStart ? _frac((t - _areaStart) / _areaPeriod) : 0.0;
    for (var i = 0; i < _areaCycle.length; i++) {
      final area = _areaCycle[i];
      final base = 0.5 * _eOut(_seg(t, 0.15 + math.min(i, 4) * 0.07, 0.35));
      final on = area == current ? 1 - 0.5 * cf : 0.0;
      _set(f, area, base + 0.5 * on, on);
    }
    for (var b = 0; b < bandLetters.length; b++) {
      final band = _areaCycle[4 + b];
      final opacity = band == current ? 1 - 0.3 * cf : 0.3 * _eOut(_seg(t, 0.45, 0.3));
      f.texts.add(_Text(bandLetters[b].$1, Offset(175, bandLetters[b].$2), 13, opacity, palette.halqText));
    }
  }

  void _letter(_Frame f, double t) {
    if (makhraj.isEmpty) return _areas(f, t);
    final index = (t / _letterHold).floor() % makhraj.length;
    final m = makhraj[index];
    final local = t % _letterHold;
    final on = _eOut(_seg(local, 0.05, 0.4));
    final phase = _frac(local / _letterPeriod);
    // The tongue (or lip) moves to its place, holds there, and eases off a
    // little before the next time.
    final reach = phase < _reach
        ? _eIO(phase / _reach)
        : phase < 0.72
            ? 1.0
            : 1 - 0.6 * _eIO((phase - 0.72) / 0.28);
    final contact = on * reach;
    final hit = phase < _reach ? 0.0 : math.exp(-(phase - _reach) * 3);
    final ring = _seg(phase, _reach, 0.6);

    switch (m.id) {
      case 'jawf':
        _set(f, MakhrajArea.jawf, on * (0.7 + 0.2 * hit), on * (0.45 + 0.3 * hit));
        for (final band in _halqBands.keys) {
          _set(f, band, 0.3 * on);
        }
        f.flows.add(_Flow(_soundRoute, 10, 0.35, on, palette.flow));
        return;
      case 'ash_shafatain':
        // The lips close and open, as for ب م; the air leaves as a ring.
        final c = phase < 0.3 ? _eIO(phase / 0.3) : phase < 0.55 ? 1.0 : phase < 0.72 ? 1 - _eIO((phase - 0.55) / 0.17) : 0.0;
        f.lipClose = c;
        _set(f, MakhrajArea.shafatain, on * (0.55 + 0.45 * c), on * (0.45 + 0.55 * c));
        final rf = _frac(phase - 0.55);
        if (rf < 0.6) f.rings.add(_Ring(const Offset(57, 252.8), 3 + 12 * _eOut(rf / 0.6), 0.8 * (1 - rf / 0.6) * on, palette.shafatain));
        f.label = _Label(m.part ?? m.name, _lipsPoint, palette.shafatain, on);
        return;
      case 'batn_ush_shafah':
        // The lower lip rises to the edges of the upper front teeth.
        f.lowerLipOnly = true;
        f.lowerLipUp = contact;
        _set(f, MakhrajArea.shafatain, on * (0.6 + 0.4 * hit), on * (0.4 + 0.6 * hit));
      default:
        _set(f, m.area, on * (0.6 + 0.4 * hit), on * (0.35 + 0.65 * hit));
    }
    final pose = _tonguePoses[m.id];
    if (pose != null) {
      f.pose = pose;
      f.contact = contact;
    }
    final part = _touches[m.id];
    if (part != null) {
      f.touched[part] = contact;
      f.touchColour = palette.of(m.area);
    }
    if (m.id == 'taraf_al_lisan_szs') {
      // The whistle: a narrow stream over the tip and out between the teeth.
      f.flows.add(_Flow(_whistleRoute, 5, 0.9, contact, palette.flow));
    }
    final point = m.point;
    if (point != null) {
      f.dots.add(_Dot(point, 2.4 + 1.2 * hit, on * (0.35 + 0.65 * reach)));
      if (phase >= _reach && ring < 1) f.rings.add(_Ring(point, 3 + 14 * _eOut(ring), 0.8 * (1 - ring) * on));
      if (m.part != null && !_isHalq(m.area)) f.label = _Label(m.part!, point, palette.of(m.area), on);
    }
    if (_isHalq(m.area)) {
      final y = switch (m.area) { MakhrajArea.halqNear => 266.0, MakhrajArea.halqMiddle => 316.0, _ => 362.0 };
      f.texts.add(_Text(m.letters, Offset(171, y), 12, on, palette.halqText));
    }
  }

  void _qalqalahScene(_Frame f, double t) {
    final i = (t / _qalqalahPeriod).floor() % _qalqalah.length;
    final phase = _frac(t / _qalqalahPeriod);
    final (letter, at, pose) = _qalqalah[i];
    final tongue = pose != null;
    final hit = math.exp(-phase * 4);
    final bounce = (math.sin(phase * math.pi * 2.2)).abs() * math.exp(-phase * 3.5);
    _set(f, MakhrajArea.lisaan, tongue ? 0.35 + 0.65 * hit : 0.15, tongue ? hit : 0);
    _set(f, MakhrajArea.shafatain, tongue ? 0.15 : 0.35 + 0.65 * hit, tongue ? 0 : hit);
    f.lipClose = tongue ? 0 : math.max(0, 1 - phase * 3);
    if (tongue) {
      // Held at its place, then let go with a bounce.
      f.pose = _tonguePoses[pose];
      f.contact = phase < 0.12 ? 1.0 : 1 - 0.75 * _eOut((phase - 0.12) / 0.35);
    }
    final dy = tongue ? -2.6 * bounce : 0.0;
    f.tongueDy = dy;
    f.dots.add(_Dot(Offset(at.dx, at.dy + dy), 2.6 + 1.6 * hit, 0.4 + 0.6 * hit));
    f.rings.add(_Ring(at, 3 + 16 * _eOut(phase), 0.9 * (1 - phase)));
    final fade = math.min(1.0, phase * 6) * (phase > 0.86 ? (1 - phase) / 0.14 : 1);
    f.texts.add(_Text(letter, Offset(_letterSlot.dx, _letterSlot.dy - 6 * bounce), 30, fade, palette.line));
    for (var j = 0; j < _qalqalah.length; j++) {
      f.texts.add(_Text(_qalqalah[j].$1, Offset(18 + (_qalqalah.length - 1 - j) * 9.0, 172), 10, j == i ? 0.95 : 0.4, j == i ? palette.lisaan : palette.line));
    }
  }

  void _madd(_Frame f, double t) {
    final on = still ? 1.0 : _eOut(_seg(t, 0.1, 0.4));
    _set(f, MakhrajArea.jawf, 0.85 * on, (0.55 + 0.25 * math.sin(t * 2.5)) * on);
    for (final band in _halqBands.keys) {
      _set(f, band, 0.6 * on, 0.3 * on);
    }
    f.flows.add(_Flow(_soundRoute, 10, 0.35, on, palette.flow));
  }

  void _ghunnah(_Frame f, double t) {
    final on = still ? 1.0 : _eOut(_seg(t, 0.1, 0.5));
    final dur = _countDuration(MakhrajScene.ghunnah);
    final local = t >= _countLead ? (t - _countLead) % _countCycle(MakhrajScene.ghunnah, 2) : -1.0;
    final beat = local >= 0 && local < 2 * dur ? math.exp(-((local % dur) / dur) * 2.6) : 0.0;
    _set(f, MakhrajArea.khayshum, on * (0.6 + 0.4 * beat), on * (0.55 + 0.45 * beat));
    for (final band in _halqBands.keys) {
      _set(f, band, 0.35 * on, 0.15 * on);
    }
    _set(f, MakhrajArea.lisaan, 0.2 * on);
    f.flows.add(_Flow(_nasalRoute, 14, 0.3, on, palette.nasalFlow));
    _nasalLabel(f, on);
  }

  void _nasalLabel(_Frame f, double opacity) {
    f.texts.add(_Text('الخيشوم', const Offset(68, 178), 12, opacity, palette.khayshum));
    f.texts.add(_Text('Khayshum', const Offset(68, 190), 7.5, 0.85 * opacity, palette.khayshum, arabic: false));
    f.leader = (const Offset(100, 194), const Offset(106, 209), palette.khayshum);
  }

  void _ikhfa(_Frame f, double t) {
    final on = still ? 1.0 : _eOut(_seg(t, 0.1, 0.5));
    final beat = 0.5 + 0.5 * math.sin(t * 2.4);
    // The tongue rises towards the noon's place but stops short of it.
    f.pose = _tonguePoses['taraf_al_lisan_noon'];
    f.contact = 0.6 * on;
    _set(f, MakhrajArea.lisaan, 0.4 * on, 0.15 * on);
    _set(f, MakhrajArea.khayshum, on * (0.55 + 0.35 * beat), on * (0.4 + 0.4 * beat));
    f.flows.add(_Flow(_nasalRoute, 10, 0.3, on, palette.nasalFlow));
    f.dots.add(_Dot(_noonPoint, 2.2, 0.35 * on));
    f.texts.add(_Text('ن', _letterSlot, 30, (0.3 + 0.15 * beat) * on, palette.line));
    _nasalLabel(f, 0.8 * on);
  }

  void _idgham(_Frame f, double t) {
    const period = 2.8;
    final p = _frac(t / period);
    final move = _eIO(_seg(p, 0.25, 0.2));
    final close = _eIO(_seg(p, 0.42, 0.08)) * (1 - _eIO(_seg(p, 0.86, 0.1)));
    final at = Offset.lerp(_noonPoint, _lipsPoint, move)!;
    f.pose = _tonguePoses['taraf_al_lisan_noon'];
    f.contact = (1 - move) * _eIO(_seg(p, 0, 0.15));
    _set(f, MakhrajArea.lisaan, 0.7 * (1 - move) + 0.15, (1 - move) * 0.6);
    f.lipClose = close;
    _set(f, MakhrajArea.shafatain, 0.3 + 0.7 * close, close);
    _set(f, MakhrajArea.khayshum, 0.1 + 0.7 * close, 0.75 * close);
    final dotFade = 1 - _seg(p, 0.5, 0.15);
    f.dots.add(_Dot(at, 2.6 + 1.4 * close, dotFade));
    final noon = 1 - _eIO(_seg(p, 0.25, 0.2));
    final meem = _eIO(_seg(p, 0.4, 0.15)) * (1 - _seg(p, 0.9, 0.1));
    f.texts.add(_Text('ن', _letterSlot, 30, noon, palette.line));
    f.texts.add(_Text('مّ', _letterSlot, 30, meem, palette.shafatain));
  }

  void _iqlab(_Frame f, double t) {
    const period = 2.4;
    final p = _frac(t / period);
    final c = p < 0.28 ? 0.0 : p < 0.42 ? _eIO((p - 0.28) / 0.14) : p < 0.82 ? 1.0 : p < 0.94 ? 1 - _eIO((p - 0.82) / 0.12) : 0.0;
    f.lipClose = c;
    _set(f, MakhrajArea.shafatain, 0.3 + 0.7 * c, c);
    _set(f, MakhrajArea.khayshum, 0.1 + 0.7 * c, 0.75 * c);
    f.texts.add(_Text('ن', _letterSlot, 30, 1 - c, palette.line));
    f.texts.add(_Text('م', _letterSlot, 30, c, palette.shafatain));
  }

  void _izhar(_Frame f, double t) {
    const period = 2.6;
    final p = _frac(t / period);
    final noon = 1 - _eIO(_seg(p, 0.42, 0.1));
    final throat = _eIO(_seg(p, 0.45, 0.1)) * (1 - _seg(p, 0.9, 0.1));
    f.pose = _tonguePoses['taraf_al_lisan_noon'];
    f.contact = noon * _eIO(_seg(p, 0, 0.12));
    _set(f, MakhrajArea.lisaan, 0.25 + 0.6 * noon, 0.7 * noon);
    _set(f, MakhrajArea.halqMiddle, 0.2 + 0.7 * throat, 0.8 * throat);
    final ring = _seg(p, 0, 0.35);
    f.dots.add(_Dot(_noonPoint, 2.6, noon));
    if (ring < 1) f.rings.add(_Ring(_noonPoint, 3 + 12 * _eOut(ring), 0.8 * (1 - ring)));
    f.dots.add(_Dot(const Offset(159, 314), 2.6, throat));
    f.texts.add(_Text('ن', _letterSlot, 30, noon, palette.line));
    f.texts.add(_Text('ع', _letterSlot, 30, throat, palette.halq));
    f.texts.add(_Text('ع ح', const Offset(175, 316), 13, throat, palette.halqText));
  }

  @override
  bool shouldRepaint(MakhrajHeadPainter old) =>
      old.scene != scene || !listEquals(old.makhraj, makhraj) || old.palette != palette || old.still != still || old.time != time;
}
