part of 'makhraj_head.dart';

/// The head as it has been painted, kept as images.
///
/// An anatomical drawing is hundreds of paths, and a phone needs a tenth of a
/// second to paint them all. So nothing is painted twice: what never moves is
/// one image, each shape the mouth takes is another, and a frame only lays
/// them down and draws the few small things that run on top. The mouth moves
/// in steps of time (see [MakhrajHeadPainter.steps]), so that each round of a
/// scene passes through the same shapes, already painted.
class _HeadPlates {
  static final Map<bool, ui.Picture> _pictures = {};

  /// The fixed parts, as the marks themselves.
  static ui.Picture picture(bool dark) => _pictures[dark] ??= () {
        final recorder = ui.PictureRecorder();
        _Anatomy(dark ? _Tissue.dark : _Tissue.light, 1).fixed(Canvas(recorder));
        return recorder.endRecording();
      }();

  /// Paints for every drawing to come, and not only its own.
  final bool forAll;
  _HeadPlates({this.forAll = false});

  /// What every drawing of a size is made of, kept when the drawing is closed:
  /// painted anew each time one opens, it held a phone up for a second. The
  /// longest unused goes first.
  static final Map<String, ui.Image> _shared = {};
  static int _sharedBytes = 0;
  static const int _sharedBudget = 36 << 20;

  /// The shapes one drawing keeps at one time, in bytes.
  static const int _budget = 88 << 20;
  final Map<String, ui.Image> _images = {};
  int _bytes = 0;

  /// How many images have been painted in all.
  int painted = 0;

  /// What every shape is made of, or what is laid down in every frame. The
  /// rest are shapes, which come round in the same order again and again. When
  /// they do not all fit, the longest unused is the very one that comes next,
  /// so one used a little while ago goes instead, and those that stay are there
  /// in every round.
  static bool _always(String key) => key.startsWith('plate ') || key.startsWith('still ') || key.startsWith('part ');
  static const int _justUsed = 12;

  /// Whether another shape can be had without letting one go.
  bool get full => _bytes > _budget - (4 << 20);

  /// Forgets the shapes of a scene that is no longer shown.
  void forgetShapes() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _bytes = 0;
  }

  static int _size(ui.Image image) => image.width * image.height * 4;

  bool has(String key) => _images.containsKey(key) || _shared.containsKey(key);

  /// Lays down the image called [key] over [area], painting it first if it is
  /// not there: [paint] draws in the head's units, [scale] pixels to each.
  /// With [parts], only those parts of it are laid.
  /// Less than fully there with [opacity] under 1.
  void draw(Canvas canvas, String key, Rect area, double scale, void Function(Canvas canvas) paint, {List<Rect>? parts, double opacity = 1}) {
    final image = _take(key, area, scale, paint);
    final x = image.width / area.width, y = image.height / area.height;
    for (final part in parts ?? [area]) {
      canvas.drawImageRect(image, Rect.fromLTRB((part.left - area.left) * x, (part.top - area.top) * y, (part.right - area.left) * x, (part.bottom - area.top) * y), part,
          _paint..color = Color.fromRGBO(0, 0, 0, opacity));
    }
  }

  /// Paints the image called [key] before it is due, if it is not there.
  void prepare(String key, Rect area, double scale, void Function(Canvas canvas) paint) {
    if (!has(key)) _take(key, area, scale, paint);
  }

  ui.Image _take(String key, Rect area, double scale, void Function(Canvas canvas) paint) {
    // Put back as the latest used.
    final shared = _shared.remove(key);
    if (shared != null) return _shared[key] = shared;
    var image = _images.remove(key);
    if (image == null) {
      image = _painted(area, scale, paint);
      if (forAll || _always(key)) return _share(key, image);
      _bytes += _size(image);
      if (_bytes > _budget) {
        final shapes = [..._images.keys];
        for (var i = shapes.length - 1 - _justUsed; i >= 0 && _bytes > _budget; i--) {
          final gone = _images.remove(shapes[i])!;
          _bytes -= _size(gone);
          gone.dispose();
        }
      }
    }
    return _images[key] = image;
  }

  ui.Image _painted(Rect area, double scale, void Function(Canvas canvas) paint, {ui.Image? over}) {
    final w = (area.width * scale).ceil().clamp(1, 2400), h = (area.height * scale).ceil().clamp(1, 2700);
    final recorder = ui.PictureRecorder();
    final on = Canvas(recorder);
    if (over != null) on.drawImage(over, Offset.zero, Paint());
    on
      ..scale(w / area.width, h / area.height)
      ..translate(-area.left, -area.top)
      ..clipRect(area);
    paint(on);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(w, h);
    picture.dispose();
    painted++;
    return image;
  }

  static ui.Image _share(String key, ui.Image image) {
    _sharedBytes += _size(image);
    while (_sharedBytes > _sharedBudget && _shared.isNotEmpty) {
      final gone = _shared.remove(_shared.keys.first)!;
      _sharedBytes -= _size(gone);
      gone.dispose();
    }
    return _shared[key] = image;
  }

  /// The image called [key], painted one of its [layers] at a time: each call
  /// adds one, and the last puts it with the others.
  Iterable<void Function()> layered(String key, Rect area, double scale, List<void Function(Canvas canvas)> layers) sync* {
    if (has(key)) return;
    ui.Image? soFar;
    for (final layer in layers) {
      yield () {
        final image = _painted(area, scale, layer, over: soFar);
        soFar?.dispose();
        soFar = image;
      };
    }
    yield () => has(key) ? soFar!.dispose() : _share(key, soFar!);
  }

  static final Paint _paint = Paint()..filterQuality = FilterQuality.low;

  void dispose() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _bytes = 0;
  }
}

/// The head at one step of its movement, and the name of its image.
class _Step {
  final int index;
  final _Frame frame;
  final String shape;
  const _Step(this.index, this.frame, this.shape);
}

class MakhrajHeadPainter extends CustomPainter {
  final MakhrajScene scene;
  final List<Makhraj> makhraj;
  final ValueListenable<double> time;
  final MakhrajPalette palette;
  final bool still;

  /// Stopped by the learner on one sound: it is not on its way anywhere.
  final bool held;
  final bool dark;

  /// The word [MakhrajScene.word] says.
  final WordTimeline? timeline;

  /// Screen pixels to a logical one, for the images of the fixed parts.
  final double pixelRatio;
  final _HeadPlates _plates;

  /// The steps of the mouth's movement in a second of the scene's time.
  final int steps;

  MakhrajHeadPainter._({
    required this.scene,
    required this.makhraj,
    required this.time,
    required this.palette,
    required this.still,
    required this.held,
    required this.dark,
    required this.pixelRatio,
    required this._plates,
    required this.steps,
    this.timeline,
  }) : super(repaint: time);

  /// How many images have been painted for it, for tests.
  @visibleForTesting
  int get shapesPainted => _plates.painted;

  /// The work of painting a drawing [size] big for the first time, in parts
  /// short enough not to be felt.
  Iterable<void Function()> _firstWork(Size size) sync* {
    final view = _view;
    final sharp = math.min(size.width / view.width, size.height / view.height) * pixelRatio;
    yield* _plates.layered('plate $dark ${_res(sharp)}', view, sharp, _Anatomy(_tissue, 1).layers);
    yield () {
      final recorder = ui.PictureRecorder();
      paint(Canvas(recorder), size);
      recorder.endRecording().dispose();
    };
  }

  String _res(double sharp) => '${_view.left} ${sharp.toStringAsFixed(2)}';

  _Tissue get _tissue => dark ? _Tissue.dark : _Tissue.light;

  /// The whole head, for the five areas.
  static const Rect box = Rect.fromLTWH(14, 130, 216, 243.5);

  /// The nose, the mouth and the throat down to the voice box, at [box]'s
  /// proportions, with room under the chin for the close-up.
  static const Rect speech = Rect.fromLTWH(24, 182, 164, 184.9);

  Rect get _view {
    if (scene == MakhrajScene.areas || (scene == MakhrajScene.word && timeline == null)) return box;
    return speech;
  }

  /// The close-up's circle, in [speech]'s units, and how much it enlarges.
  static const Offset _insetAt = Offset(53.5, 326.5);
  static const double _insetRadius = 24.5;
  static const double _insetZoom = 2.2;

  static final ui.PathMetric _soundRoute = _svg(_dSound).computeMetrics().first;
  static final ui.PathMetric _nasalRoute = _svg(_dNasalRoute).computeMetrics().first;
  static final ui.PathMetric _whistleRoute = _svg(_dWhistle).computeMetrics().first;
  static final Path _nasalPath = _Flow(_nasalRoute, 0, 0, 0, const Color(0xFF000000)).path;

  /// The throat's three bands, deepest last: its air and the wall behind.
  static final Map<MakhrajArea, Path> _halqBands = () {
    final whole = _svg('M146 238 L167.5 238 L175.6 240 C175.8 262 174.4 292 173.4 322 C173.4 340 174.4 356 175.4 366 '
        'L137.8 366 C138.2 356 139 350 139.4 346 C139.8 340 140.6 334 143 328 C146 321 149 318 150.6 312 L150 280 Z');
    Path band(double top, double bottom) => Path.combine(PathOperation.intersect, whole, Path()..addRect(Rect.fromLTRB(130, top, 180, bottom)));
    return {
      MakhrajArea.halqNear: band(240, 283),
      MakhrajArea.halqMiddle: band(283, 328),
      MakhrajArea.halqDeep: band(328, 366),
    };
  }();

  static const Offset _letterSlot = Offset(29, 205);
  static const Offset _noonPoint = Offset(75, 240);
  static const Offset _lipsPoint = Offset(56.5, 252);
  static const Offset _wasatPoint = Offset(165, 300);
  static const Offset _velumPoint = Offset(158, 239);

  /// Qalqalah's five letters, and the makhraj each bounces from.
  static const List<(String, String)> _qalqalah = [
    ('ق', 'aqsal_lisan_qaf'),
    ('ط', 'taraf_al_lisan_tdt'),
    ('ب', 'ash_shafatain'),
    ('ج', 'wasat_al_lisan'),
    ('د', 'taraf_al_lisan_tdt'),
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

  /// What each area is called on the drawing, and its letters.
  static const Map<MakhrajArea, (String, String)> _areaNames = {
    MakhrajArea.shafatain: ('The lips', 'ب م و ف'),
    MakhrajArea.lisaan: ('The tongue, 18 letters', 'ق ك ج ش ي ض\nل ن ر ط د ت\nص س ز ظ ذ ث'),
    MakhrajArea.jawf: ('The open mouth and throat', 'ا و ي'),
    MakhrajArea.khayshum: ('The nose, for ghunnah', 'نّ مّ'),
    MakhrajArea.halqNear: ('Top of the throat', 'غ خ'),
    MakhrajArea.halqMiddle: ('Middle of the throat', 'ع ح'),
    MakhrajArea.halqDeep: ('Deepest throat', 'ء ه'),
  };
  static const double _areaStart = 0.6;
  static const double _areaPeriod = 1.7;
  static const double _qalqalahPeriod = 1.4;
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
  final Paint _light = Paint();
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final Paint _streak = Paint()..strokeCap = StrokeCap.butt;
  final Map<String, TextPainter> _textCache = {};

  /// The part of [speech] and [box] that changes: the mouth, the throat and
  /// the lower face. Above and behind it the head is one still image.
  static const double _movingTop = 213, _movingRight = 183;

  /// How sharp a shape is painted while it is only passed through.
  static const double _passing = 0.5;

  /// The steps worked out already: each lasts several frames, and is asked for
  /// by the ones before it.
  final Map<int, _Step> _worked = {};

  /// The steps in a word said again and again. After the last comes the first,
  /// so every round has the same shapes.
  late final int? _round = switch (timeline) {
    final tl? when scene == MakhrajScene.word && tl._repeats => (tl.total * steps).ceil(),
    _ => null,
  };

  _Step _stepAt(int index) {
    if (_round case final round?) index %= round;
    if (_worked[index] case final step?) return step;
    final frame = _frame(index / steps);
    if (_worked.length > 200) _worked.remove(_worked.keys.first);
    return _worked[index] = _Step(index, frame, _shapeOf(frame));
  }

  /// Whether the mouth is still on its way at step [index].
  bool _passes(int index) => _stepAt(index + 1).shape != _stepAt(index).shape;

  /// The steps up to which the shapes are painted already: those the mouth
  /// comes to rest in, and those it passes through.
  int _readyRests = -1, _readyPassing = -1;

  /// How far ahead they are painted, in seconds: first the rests.
  static const double _aheadRests = 2, _aheadPassing = 5;

  /// How many steps apart two shapes may be for one to turn into the other
  /// while those between them are not painted yet.
  static const int _apart = 10;

  /// Paints one of the shapes still to come, so that the mouth finds them
  /// there when it moves. A phone needs several frames' time for each: one at a
  /// time, while nothing else waits.
  void _paintAhead(int from, void Function(_Step step, bool passing) prepare) {
    var looked = 0;
    int look(int ready, double seconds, bool passing) {
      final until = from + math.min((seconds * steps).ceil(), _round ?? 1 << 20);
      if (ready < from - 1 || ready > until) ready = from - 1;
      while (ready < until && looked < 8 && !_plates.full) {
        ready++;
        looked++;
        if (_passes(ready) != passing) continue;
        final before = _plates.painted;
        prepare(_stepAt(ready), passing);
        if (_plates.painted != before) looked = 8;
      }
      return ready;
    }

    _readyRests = look(_readyRests, _aheadRests, false);
    if (looked < 8) _readyPassing = look(_readyPassing, _aheadPassing, true);
  }

  /// Everything the head's image depends on, as text: two frames that would
  /// look the same share one image.
  String _shapeOf(_Frame f) {
    final out = StringBuffer(dark ? 'd' : 'l');
    void n(double v, int parts) => out..write((v * parts).round())..write(' ');
    final s = f.stance;
    for (final v in s.tongue) {
      n(v, 6);
    }
    for (final v in [s.jaw, s.lipClose, s.lipPart, s.lowerLipUp, s.round, s.velum, s.folds, s.squeeze]) {
      n(v, 40);
    }
    for (final area in MakhrajArea.values) {
      n(f.lit[area] ?? 0, 16);
      n(f.glow[area] ?? 0, 8);
    }
    for (final part in _Part.values) {
      n(f.touched[part] ?? 0, 16);
    }
    // What cannot be seen gives no name of its own.
    final touched = f.touched.values.any((v) => (v * 16).round() > 0);
    out.write('${touched ? f.touchColour?.toARGB32() : null} ${f.lowerLipOnly}');
    for (final spot in f.spots) {
      if ((spot.amount * 16).round() == 0) continue;
      out.write('|${spot.at.dx} ${spot.at.dy} ${spot.withTeeth} ');
      n(spot.amount, 16);
    }
    for (final flow in f.flows) {
      if ((flow.amount * 12).round() == 0) continue;
      out.write('~${flow.path.hashCode} ');
      n(flow.amount, 12);
    }
    return out.toString();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final f = _frame(t);
    // The head moves in [steps], counted from the start of the word when there
    // is one. Between two of them it is both: the shape it has, and over it, as
    // far as the time has gone, the one it is going to. So the tongue glides at
    // the screen's own pace, though it is painted only [steps] times a second.
    final local = (scene == MakhrajScene.word ? (timeline?.wrap(t) ?? t) : t) * steps;
    final at = local.floor();
    var here = still ? _Step(0, f, _shapeOf(f)) : _stepAt(at);
    var next = still || held ? here : _stepAt(at + 1);
    final moving = next.shape != here.shape;
    var onward = moving ? local - at : 0.0;
    // Whether it moves on from there too: its image is then the softer one.
    var nextMoving = moving && _passes(at + 1);
    final view = _view;
    final tissue = _tissue;
    final k = math.min(size.width / view.width, size.height / view.height);
    canvas.save();
    canvas.translate((size.width - view.width * k) / 2, (size.height - view.height * k) / 2);
    canvas.scale(k);
    canvas.translate(-view.left, -view.top);
    final tile = RRect.fromRectAndRadius(view, Radius.circular(16 / k));
    canvas.save();
    canvas.clipRRect(tile);

    final sharp = k * pixelRatio;
    final res = _res(sharp);
    void backdrop(Canvas canvas) => canvas.drawRect(
        view,
        _light
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(view.center + Offset(-view.width * 0.22, -view.height * 0.12), view.height * 0.78, [tissue.backdrop, tissue.backdropEdge]));
    void plate(Canvas canvas) => _plates.draw(canvas, 'plate $dark $res', view, sharp, (canvas) => canvas.drawPicture(_HeadPlates.picture(dark)));
    // A little under the moving part, so that no line shows between them.
    const lap = 0.4;
    _plates.draw(canvas, 'still $dark $res', view, sharp, (canvas) {
      backdrop(canvas);
      _Anatomy(tissue, 1).flesh(canvas, _Stance(tongue: _restTongue));
      plate(canvas);
    }, parts: [
      Rect.fromLTRB(view.left, view.top, view.right, _movingTop + lap),
      Rect.fromLTRB(_movingRight - lap, _movingTop - lap, view.right, view.bottom),
    ]);
    final painted = _plates.painted;
    double noseOf(_Frame f) => f.lit[MakhrajArea.khayshum] ?? 0;
    void nose(_Frame lit, double opacity, {bool ahead = false}) {
      final glow = lit.glow[MakhrajArea.khayshum] ?? 0;
      final air = lit.flows.where((flow) => flow.path == _nasalPath).fold<double>(0, (_, flow) => flow.amount);
      final key = 'nose $dark $res ${(noseOf(lit) * 16).round()} ${(glow * 8).round()} ${(air * 12).round()}';
      final area = Rect.fromLTRB(view.left, view.top, _movingRight, _movingTop + lap);
      void paint(Canvas canvas) {
        backdrop(canvas);
        _Anatomy(tissue, 1).flesh(canvas, _Stance(tongue: _restTongue));
        plate(canvas);
        _noseTint(canvas, lit);
        _drawAir(canvas, lit, 1);
      }

      ahead ? _plates.prepare(key, area, sharp, paint) : _plates.draw(canvas, key, area, sharp, paint, opacity: opacity);
    }

    void mouth(_Step step, bool passing, double opacity, {bool ahead = false}) {
      final key = _named(step.shape, res, passing);
      final area = Rect.fromLTRB(view.left, _movingTop, _movingRight, view.bottom);
      final scale = passing ? sharp * _passing : sharp;
      void paint(Canvas canvas) {
        backdrop(canvas);
        _head(canvas, step.frame, step.frame.stance, 1, () => plate(canvas), parts: sharp);
      }

      ahead ? _plates.prepare(key, area, scale, paint) : _plates.draw(canvas, key, area, scale, paint, opacity: opacity);
    }

    // On its way, the mouth does not wait for a shape that is not painted yet:
    // the last one that is turns into the next one that is.
    bool ready(_Step step) => _plates.has(_named(step.shape, res, false)) || _plates.has(_named(step.shape, res, true));
    var waiting = false;
    if (moving && !(ready(here) && ready(next))) {
      var back = 0, on = 1;
      while (back <= _apart && !(at - back >= 0 && ready(_stepAt(at - back)))) {
        back++;
      }
      // With none ready, the one it comes to rest in is painted now.
      while (on < _apart && _passes(at + on) && !ready(_stepAt(at + on))) {
        on++;
      }
      if (back <= _apart) {
        waiting = true;
        here = _stepAt(at - back);
        next = _stepAt(at + on);
        onward = (local - at + back) / (on + back);
        nextMoving = _passes(at + on);
      }
    }
    // The nose lights up and goes out as the sound comes to it and leaves it.
    final most = moving && noseOf(next.frame) > noseOf(here.frame) ? next.frame : here.frame;
    if (noseOf(f) > 0.01 && noseOf(most) > 0.01) nose(most, moving ? (noseOf(f) / noseOf(most)).clamp(0.0, 1.0) : 1);
    mouth(here, moving, 1);
    if (moving) mouth(next, nextMoving, onward);

    for (final spot in f.spots) {
      _drawPoint(canvas, spot, 1);
    }
    for (final flow in f.flows) {
      _drawFlow(canvas, flow, t, 1);
    }
    for (final ring in f.rings) {
      _drawRing(canvas, ring, 1);
    }
    for (final text in f.texts) {
      if (text.opacity > 0.02) _paintText(canvas, text, k);
    }
    // The close-up may be of another place by now than at that shape: what can
    // be is then enlarged from the main drawing, at the place itself.
    final now = f.inset;
    final follow = waiting && now != null && _within(now);
    if (waiting && !follow && !_alike(here.frame.inset, now) && _alike(next.frame.inset, now)) here = next;
    final inset = follow ? now : here.frame.inset;
    if (inset != null && inset.opacity > 0.01) _drawInset(canvas, inset, here, moving, next, nextMoving, identical(here, next) ? 0 : onward, f, t, k, plate, mouth, follow: follow);
    for (final label in [f.fading, f.label]) {
      if (label != null && label.opacity > 0.02) _paintLabel(canvas, label, view, k);
    }
    // While the mouth rests, so that its movement does not wait for them.
    if (!still && !held && !moving && _plates.painted == painted) {
      _paintAhead(at + 1, (step, passing) {
        if (!passing && noseOf(step.frame) > 0.01) nose(step.frame, 1, ahead: true);
        mouth(step, passing, 1, ahead: true);
        final inset = step.frame.inset;
        if (inset != null && inset.opacity > 0.01 && !(passing && _within(inset))) _insetView(canvas, inset, step, passing, 1, sharp, plate, ahead: true);
      });
    }
    canvas.restore();
    canvas.drawRRect(
        tile.deflate(0.5 / k),
        _stroke
          ..shader = null
          ..color = tissue.boneEdge.withValues(alpha: 0.45)
          ..strokeWidth = 1 / k);
    canvas.restore();
  }

  /// What the image of [shape] is called at this size: the sharp one when it
  /// is there or due, the softer one while the shape is only [moving] through.
  String _named(String shape, String res, bool moving) {
    final sharp = '$shape at $res';
    return moving && !_plates.has(sharp) ? '$sharp moving' : sharp;
  }

  /// The head itself: the plate, the light on the areas in use, and the light
  /// round the spot the letter is made at. [plate] lays down the fixed parts.
  /// [zoom] is 1 in the main drawing and
  /// the enlargement in the close-up.
  /// What keeps its shape is laid down as images, [parts] pixels to a unit.
  void _head(Canvas canvas, _Frame f, _Stance s, double zoom, VoidCallback plate, {required double parts}) {
    final a = _Anatomy(_tissue, 1 / math.sqrt(zoom), (canvas, name, area, paint) => _plates.draw(canvas, 'part $dark $name ${parts.toStringAsFixed(2)}', area, parts, paint));
    a.flesh(canvas, s);
    plate();
    _noseTint(canvas, f);
    a.mouth(canvas, s);
    if ((f.lit[MakhrajArea.jawf] ?? 0) > 0.01) {
      // The air of the mouth and of the throat under it, met at one line.
      for (final (path, part) in [(s.mouth, const Rect.fromLTRB(0, 180, 200, 289)), (s.mouth, const Rect.fromLTRB(0, 289, 150, 330)), (_pThroat, const Rect.fromLTRB(120, 289, 180, 420))]) {
        canvas.save();
        canvas.clipRect(part, doAntiAlias: false);
        _tint(canvas, path, MakhrajArea.jawf, f, edge: false);
        canvas.restore();
      }
    }
    for (final band in _halqBands.entries) {
      _bandTint(canvas, band.value, band.key, f);
    }
    final touch = f.touchColour ?? palette.lisaan;
    a.farTeeth(canvas, f.touched[_Part.molars] ?? 0, touch);
    a.jaw(canvas, s, f.touched[_Part.lowerTooth] ?? 0, touch);
    a.tongue(canvas, s);
    _tint(canvas, s.body, MakhrajArea.lisaan, f);
    a.softPalate(canvas, s);
    a.voiceBox(canvas, s, f.lit[MakhrajArea.halqDeep] ?? 0, palette.halq);
    a.lips(canvas, s, f.lit[MakhrajArea.shafatain] ?? 0, palette.shafatain, lowerOnly: f.lowerLipOnly);
    final lipGlow = (f.glow[MakhrajArea.shafatain] ?? 0).clamp(0.0, 1.0);
    if (lipGlow > 0.02) {
      for (final lip in [if (!f.lowerLipOnly) s.upperLip, s.lowerLip]) {
        canvas.drawPath(lip, _stroke..shader = null..color = palette.shafatain.withValues(alpha: 0.28 * lipGlow)..strokeWidth = 4);
        canvas.drawPath(lip, _stroke..color = Color.lerp(palette.shafatain, Colors.white, 0.5)!.withValues(alpha: 0.9 * lipGlow)..strokeWidth = 0.9);
      }
    }
    a.upperTooth(canvas, f.touched[_Part.upperTooth] ?? 0, touch);
    for (final spot in f.spots) {
      _drawSpot(canvas, spot, s, zoom);
    }
    _drawAir(canvas, f, zoom);
  }

  /// An area lit in its colour, the drawing still showing through it.
  void _tint(Canvas canvas, Path path, MakhrajArea area, _Frame f, {bool edge = true}) {
    final a = (f.lit[area] ?? 0).clamp(0.0, 1.0);
    final g = (f.glow[area] ?? 0).clamp(0.0, 1.0);
    if (a <= 0.01 && g <= 0.01) return;
    final colour = palette.of(area);
    canvas.drawPath(
        path,
        _fill
          ..shader = null
          ..color = colour.withValues(alpha: (0.56 * a + 0.12 * g).clamp(0.0, 0.8)));
    if (!edge) return;
    _stroke.shader = null;
    if (g > 0.05) {
      canvas.drawPath(
          path,
          _stroke
            ..color = colour.withValues(alpha: 0.22 * g)
            ..strokeWidth = 5);
    }
    canvas.drawPath(
        path,
        _stroke
          ..color = colour.withValues(alpha: 0.85 * a)
          ..strokeWidth = 0.9);
  }

  /// The nose lit, fading where it opens into the throat.
  void _noseTint(Canvas canvas, _Frame f) {
    final a = (f.lit[MakhrajArea.khayshum] ?? 0).clamp(0.0, 1.0), g = (f.glow[MakhrajArea.khayshum] ?? 0).clamp(0.0, 1.0);
    if (a <= 0.01) return;
    final colour = palette.khayshum;
    ui.Gradient fade(double alpha) => ui.Gradient.linear(const Offset(0, 221), const Offset(0, 243), [colour.withValues(alpha: alpha), colour.withValues(alpha: 0)]);
    canvas.drawPath(
        _pNose,
        _light
          ..color = const Color(0xFF000000)
          ..shader = fade((0.66 * a + 0.10 * g).clamp(0.0, 0.8)));
    _stroke
      ..color = const Color(0xFF000000)
      ..shader = fade(0.9 * a)
      ..strokeWidth = 1.1;
    canvas.drawPath(_pNose, _stroke);
    _stroke.shader = null;
  }

  /// A band of the throat, its light fading at both ends: the bands are parts
  /// of one passage, with no edge between them.
  void _bandTint(Canvas canvas, Path path, MakhrajArea area, _Frame f) {
    final a = (0.68 * (f.lit[area] ?? 0) + 0.16 * (f.glow[area] ?? 0)).clamp(0.0, 0.85);
    if (a <= 0.01) return;
    final colour = palette.halq;
    final b = path.getBounds();
    canvas.drawPath(
        path,
        _light
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.linear(b.topCenter, b.bottomCenter, [colour.withValues(alpha: 0), colour.withValues(alpha: a), colour.withValues(alpha: a), colour.withValues(alpha: 0)], const [0, 0.2, 0.8, 1]));
  }

  /// The light round the spot a letter is made at: whatever meets there lit
  /// along its edge, strongest where they touch.
  void _drawSpot(Canvas canvas, _Spot spot, _Stance s, double zoom) {
    final a = spot.amount.clamp(0.0, 1.0);
    if (a <= 0.01) return;
    final m = 1 / math.pow(zoom, 0.75);
    final reach = 11.0 * m + 3;
    final colour = spot.colour;
    final bright = Color.lerp(colour, Colors.white, 0.55)!;
    canvas.drawCircle(
        spot.at,
        reach,
        _light
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(spot.at, reach, [colour.withValues(alpha: 0.42 * a), colour.withValues(alpha: 0.14 * a), colour.withValues(alpha: 0)], const [0, 0.4, 1]));
    final seam = switch (spot.area) {
      MakhrajArea.lisaan => [s.top, _palateHard, s.softPalateUnder],
      MakhrajArea.shafatain => [s.upperLip, s.lowerLip, if (spot.withTeeth) _pUpperCrown],
      _ => [_pThroatBack, s.epiglottis, s.softPalate, if (spot.area == MakhrajArea.halqNear) s.top],
    };
    for (final (w, alpha) in const [(3.4, 0.55), (1.5, 1.0)]) {
      _stroke
        ..color = const Color(0xFF000000)
        ..shader = ui.Gradient.radial(spot.at, reach * 0.72, [
          (w > 2 ? colour : bright).withValues(alpha: alpha * a),
          (w > 2 ? colour : bright).withValues(alpha: alpha * 0.8 * a),
          colour.withValues(alpha: 0),
        ], const [0, 0.42, 1])
        ..strokeWidth = w * m;
      for (final path in seam) {
        canvas.drawPath(path, _stroke);
      }
    }
    _stroke.shader = null;
  }

  /// The bright point on the meeting itself, which beats.
  void _drawPoint(Canvas canvas, _Spot spot, double zoom) {
    final a = spot.amount.clamp(0.0, 1.0);
    if (a <= 0.01) return;
    final colour = spot.colour;
    // In the close-up the point is small: what meets there is the thing to see.
    final r = zoom > 1 ? 0.42 + 0.25 * spot.hit : 1.6 + 0.9 * spot.hit;
    canvas.drawCircle(
        spot.at,
        r + (zoom > 1 ? 0.35 : 0.9),
        _fill
          ..shader = null
          ..color = colour.withValues(alpha: a));
    canvas.drawCircle(spot.at, r, _fill..color = palette.spark.withValues(alpha: a));
  }

  void _drawRing(Canvas canvas, _Ring ring, double zoom) {
    if (ring.opacity <= 0.01) return;
    final m = 1 / math.pow(zoom, 0.75);
    canvas.drawCircle(
        ring.at,
        ring.radius * m,
        _stroke
          ..shader = null
          ..color = (ring.colour ?? palette.flow).withValues(alpha: ring.opacity.clamp(0.0, 1.0))
          ..strokeWidth = 1.2 * m);
  }

  /// The way the air takes, as a faint line.
  void _drawAir(Canvas canvas, _Frame f, double zoom) {
    final m = 1 / math.pow(zoom, 0.7);
    for (final flow in f.flows) {
      if (flow.amount <= 0.01) continue;
      canvas.drawPath(
          flow.path,
          _stroke
            ..shader = null
            ..color = flow.colour.withValues(alpha: 0.22 * flow.amount)
            ..strokeWidth = 3.2 * m);
    }
  }

  /// The air itself: bright streaks running along its way. Only those that
  /// come [within] the close-up are drawn there.
  void _drawFlow(Canvas canvas, _Flow flow, double t, double zoom, {Rect? within}) {
    if (flow.amount <= 0.01) return;
    final m = 1 / math.pow(zoom, 0.7);
    final length = flow.route.length;
    for (var i = 0; i < flow.count; i++) {
      final phase = _frac(t * flow.speed + i / flow.count);
      final d = length * phase;
      final at = flow.at(d);
      if (within != null && !within.inflate(10).contains(at)) continue;
      final a = flow.amount * (phase < 0.08 ? phase / 0.08 : phase > 0.86 ? (1 - phase) / 0.14 : 1);
      // Straight pieces: a curve this short looks no different, and a phone
      // draws lines many times faster than paths.
      for (final (tail, w, alpha) in const [(9.0, 1.5, 0.45), (4.5, 2.2, 0.75)]) {
        final from = math.max(0.0, d - tail);
        canvas.drawPoints(
            ui.PointMode.polygon,
            [flow.at(from), flow.at((from + d) / 2), at],
            _streak
              ..color = flow.colour.withValues(alpha: alpha * a)
              ..strokeWidth = w * m);
      }
      canvas.drawCircle(at, 1.35 * m, _fill..shader = null..color = palette.spark.withValues(alpha: a));
    }
  }

  // ── the close-up ──────────────────────────────────────────────────────────

  /// The head is at the step [here] and, when [moving], [onward] of the way to
  /// [next]; [f] is this moment, for what runs on top.
  void _drawInset(Canvas canvas, _Inset inset, _Step here, bool moving, _Step next, bool nextMoving, double onward, _Frame f, double t, double k,
      void Function(Canvas canvas) plate, void Function(_Step step, bool passing, double opacity) mouth,
      {required bool follow}) {
    final tissue = _tissue;
    // What is shown in it goes by steps; the circle and its veil do not.
    final now = f.inset ?? inset;
    final same = now.kind == inset.kind && (now.at - inset.at).distance < 6;
    // Between two views the veil is closed: a step late behind it is not seen.
    final veil = same ? now.veil.clamp(0.0, 1.0) : 1.0;
    final a = _eOut(now.opacity.clamp(0.0, 1.0));
    final r = _insetRadius * (0.7 + 0.3 * a);
    const c = _insetAt;
    final from = now.callout;
    // The spot's own small ring, joined to the circle it is shown in.
    if (from != null) {
      const small = 6.5;
      final d = c - from;
      final dist = d.distance;
      final dir = d / dist, across = Offset(-dir.dy, dir.dx);
      final cone = Path()
        ..moveTo((from + across * small).dx, (from + across * small).dy)
        ..lineTo((c + across * r * 0.96).dx, (c + across * r * 0.96).dy)
        ..lineTo((c - across * r * 0.96).dx, (c - across * r * 0.96).dy)
        ..lineTo((from - across * small).dx, (from - across * small).dy)
        ..close();
      canvas.drawPath(
          cone,
          _light
            ..color = const Color(0xFF000000)
            ..shader = ui.Gradient.linear(from, c, [inset.colour.withValues(alpha: 0.03 * a), inset.colour.withValues(alpha: 0.15 * a)]));
      canvas.drawCircle(
          from,
          small,
          _stroke
            ..shader = null
            ..color = tissue.label.withValues(alpha: 0.9 * a)
            ..strokeWidth = 1.7);
      canvas.drawCircle(from, small, _stroke..color = inset.colour.withValues(alpha: a)..strokeWidth = 0.9);
    }
    canvas.drawCircle(
        c + const Offset(0, 1.6),
        r + 3.4,
        _light
          ..color = const Color(0xFF000000)
          ..shader = ui.Gradient.radial(c + const Offset(0, 1.6), r + 3.4, [Colors.black.withValues(alpha: 0.30 * a), Colors.black.withValues(alpha: 0)], [r / (r + 3.4), 1]));
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    final sharp = k * pixelRatio;
    // The same view a step on, when it is still the one shown there.
    final then = follow ? inset : next.frame.inset;
    final on = moving && then != null && then.kind == inset.kind && (then.at - inset.at).distance < 6;
    void view(_Inset inset, _Step step, bool passing, double opacity) {
      if (!follow && (!passing || !_within(inset))) return _insetView(canvas, inset, step, passing, opacity, sharp, plate);
      // In passing, the main drawing's own image is enlarged: it is soft, and
      // gone before the eye can rest on it.
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.scale(_insetZoom);
      canvas.translate(-inset.at.dx, -inset.at.dy);
      mouth(step, true, opacity);
      canvas.restore();
    }

    view(inset, here, moving, 1);
    if (on) view(then, next, nextMoving, onward);
    if (inset.kind == _InsetKind.zoom) {
      canvas.translate(c.dx, c.dy);
      canvas.scale(_insetZoom);
      canvas.translate(-inset.at.dx, -inset.at.dy);
      for (final spot in f.spots) {
        _drawPoint(canvas, spot, _insetZoom);
      }
      for (final flow in f.flows) {
        _drawFlow(canvas, flow, t, _insetZoom, within: Rect.fromCircle(center: inset.at, radius: _insetRadius / _insetZoom));
      }
      for (final ring in f.rings) {
        _drawRing(canvas, ring, _insetZoom);
      }
    }
    canvas.restore();
    // One view gives way to the next through the backdrop's own colour.
    if (veil > 0.01) canvas.drawCircle(c, r, _fill..shader = null..color = tissue.backdropEdge.withValues(alpha: veil));
    canvas.drawCircle(
        c,
        r,
        _stroke
          ..shader = null
          ..color = tissue.label.withValues(alpha: a)
          ..strokeWidth = 2.4);
    canvas.drawCircle(c, r + 0.4, _stroke..color = inset.colour.withValues(alpha: a)..strokeWidth = 1.1);
    _pill(
      canvas,
      switch (inset.kind) { _InsetKind.zoom => 'Close-up', _InsetKind.roof => 'From below', _InsetKind.lips => 'From the front' },
      Offset(c.dx, c.dy - r),
      k,
      size: 9,
      colour: inset.colour,
      opacity: a * (1 - veil),
      centred: true,
      solid: true,
    );
  }

  /// Whether two close-ups are the same view of the same thing.
  static bool _alike(_Inset? a, _Inset? b) => a?.kind == b?.kind && (a?.kind != _InsetKind.roof || a?.id == b?.id);

  /// Whether all that the close-up shows is in the moving part of the drawing.
  bool _within(_Inset inset) {
    const r = _insetRadius / _insetZoom;
    return inset.kind == _InsetKind.zoom && inset.at.dy - r >= _movingTop && inset.at.dx + r <= _movingRight;
  }

  /// What the close-up shows at [step]: an image too, painted in the head's
  /// units round [_insetAt]. With [ahead] it is only made ready.
  void _insetView(Canvas canvas, _Inset inset, _Step step, bool passing, double opacity, double sharp, void Function(Canvas canvas) plate, {bool ahead = false}) {
    final tissue = _tissue;
    String n(double v) => (v * 24).round().toString();
    final String name;
    final void Function(Canvas canvas) paint;
    var soft = false;
    switch (inset.kind) {
      case _InsetKind.zoom:
        soft = passing;
        name = 'zoom ${inset.at.dx.toStringAsFixed(1)} ${inset.at.dy.toStringAsFixed(1)} ${step.shape}';
        paint = (canvas) {
          canvas.scale(_insetZoom);
          canvas.translate(-inset.at.dx, -inset.at.dy);
          // In passing, the main drawing's own bones are sharp enough.
          _head(canvas, step.frame, step.frame.stance, _insetZoom, () => passing ? plate(canvas) : canvas.drawPicture(_HeadPlates.picture(dark)),
              parts: passing ? sharp : sharp * _insetZoom);
        };
      case _InsetKind.roof:
        name = 'roof ${inset.id} ${inset.colour.toARGB32()} ${n(inset.lit)}';
        paint = (canvas) {
          canvas.scale(_insetRadius);
          _Anatomy(tissue, 1).roof(canvas, inset.id, inset.colour, inset.lit);
        };
      case _InsetKind.lips:
        final s = step.frame.stance;
        final open = (s.jaw * 1.05 + 0.10 * s.lipPart).clamp(0.0, 1.0), press = s.lipClose * (1 - s.round);
        name = 'lips ${n(open)} ${n(s.round)} ${n(press)} ${n(s.lowerLipUp)} ${n(inset.lit)} ${inset.colour.toARGB32()}';
        paint = (canvas) {
          canvas.scale(_insetRadius);
          _Anatomy(tissue, 1).lipsFront(canvas, open: open, round: s.round, press: press, bite: s.lowerLipUp, lit: inset.lit, colour: inset.colour);
        };
    }
    final key = _named('$dark $name', sharp.toStringAsFixed(2), soft);
    final disc = Rect.fromCircle(center: _insetAt, radius: _insetRadius);
    final scale = soft ? sharp * _passing : sharp;
    void whole(Canvas canvas) {
      canvas.drawRect(disc, _fill..shader = null..color = tissue.backdrop);
      canvas.translate(_insetAt.dx, _insetAt.dy);
      paint(canvas);
    }

    ahead ? _plates.prepare(key, disc, scale, whole) : _plates.draw(canvas, key, disc, scale, whole, opacity: opacity);
  }

  // ── words on the drawing ──────────────────────────────────────────────────

  TextPainter _text(String text, double size, Color colour, double opacity, {bool arabic = false, FontWeight weight = FontWeight.w600}) {
    final level = (opacity * 10).round().clamp(1, 10);
    return _textCache['$text|${size.toStringAsFixed(3)}|${colour.toARGB32()}|$level|$arabic'] ??= TextPainter(
      text: TextSpan(
        text: text,
        style: arabic
            ? AppTypography.arabicWord(fontSize: size, color: colour.withValues(alpha: level / 10), weight: FontWeight.w700)
            : TextStyle(fontFamily: AppTypography.ui, fontSize: size, fontWeight: weight, color: colour.withValues(alpha: level / 10)),
      ),
      textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
    )..layout();
  }

  void _paintText(Canvas canvas, _Text text, double k) {
    final painter = _text(text.text, text.size / k, text.colour, text.opacity, arabic: true);
    // Positions are the text's left edge at its baseline.
    final top = text.at.dy - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    painter.paint(canvas, Offset(text.at.dx, top));
  }

  /// [text] on a small rounded plate, [size] screen pixels high whatever the
  /// zoom, with its left end at [at], or its middle there when [centred].
  void _pill(Canvas canvas, String text, Offset at, double k,
      {required double size, required Color colour, required double opacity, bool centred = false, bool solid = false}) {
    if (opacity <= 0.02) return;
    final tissue = _tissue;
    final painter = _text(text, size / k, solid ? Colors.white : tissue.labelText, opacity);
    final padX = (solid ? 7 : 8) / k, dot = solid ? 0.0 : 12 / k;
    final h = painter.height + (solid ? 3 : 7) / k, w = painter.width + 2 * padX + dot;
    // Over the close-up of a small drawing the plate is wider than the circle.
    final left = centred ? math.max(at.dx - w / 2, _view.left + 4 / k) : at.dx;
    final rect = RRect.fromRectAndRadius(Rect.fromLTWH(left, at.dy - h / 2, w, h), Radius.circular(h / 2));
    canvas.drawRRect(rect, _fill..shader = null..color = (solid ? Color.lerp(colour, Colors.black, 0.18)! : tissue.label).withValues(alpha: (solid ? 1 : 0.95) * opacity));
    if (!solid) {
      canvas.drawRRect(rect, _stroke..shader = null..color = colour.withValues(alpha: 0.8 * opacity)..strokeWidth = 1 / k);
      canvas.drawCircle(Offset(left + padX + 3.5 / k, at.dy), 3.5 / k, _fill..color = colour.withValues(alpha: opacity));
    }
    painter.paint(canvas, Offset(left + padX + dot, at.dy - painter.height / 2));
  }

  /// What is happening, in words, under the close-up.
  void _paintLabel(Canvas canvas, _Label label, Rect view, double k) {
    // On a small drawing, two side by side, it would cover the close-up.
    if (k < 1.2) return;
    _pill(canvas, label.text, Offset(view.left + 6 / k, view.bottom - 15 / k), k, size: 11, colour: label.colour, opacity: label.opacity);
  }

  // ── scenes ────────────────────────────────────────────────────────────────

  _Frame _frame(double t) {
    final f = _Frame();
    switch (scene) {
      case MakhrajScene.areas:
        _areas(f, t);
      case MakhrajScene.letter:
        _letter(f, t);
      case MakhrajScene.word:
        final tl = timeline;
        tl == null ? _areas(f, t) : _word(f, t, tl);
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
    f.velum = 0.35;
    f.jaw = 0.25;
    f.lipPart = 0.6;
    f.shape = _jawTongue(_restTongue, 0.25);
    const bandLetters = [('غ خ', 264.0), ('ع ح', 308.0), ('ء ه', 350.0)];
    if (still) {
      for (final area in _areaCycle) {
        _set(f, area, 0.75);
      }
      for (final (letters, y) in bandLetters) {
        f.texts.add(_Text(letters, Offset(205, y), 17, 1, _tissue.labelText));
      }
      return;
    }
    final current = currentArea(t);
    final cf = t >= _areaStart ? _frac((t - _areaStart) / _areaPeriod) : 0.0;
    final swell = _eOut(cf / 0.18) * (1 - _eIO((cf - 0.86) / 0.14));
    for (var i = 0; i < _areaCycle.length; i++) {
      final area = _areaCycle[i];
      final base = 0.10 * _eOut(_seg(t, 0.15 + math.min(i, 4) * 0.07, 0.35));
      final on = area == current ? swell : 0.0;
      _set(f, area, base + 0.9 * on, on);
    }
    final names = _areaNames[current];
    if (names != null && current != null) {
      // The tongue's eighteen are too many for the room beside the neck.
      final rows = names.$2.split('\n');
      for (var r = 0; r < rows.length; r++) {
        f.texts.add(_Text(rows[r], Offset(box.left + 7, 337 - 20.0 * (rows.length - 1 - r)), rows.length > 1 ? 13 : 25,
            swell, _tissue.labelText));
      }
      f.label = _Label(names.$1, palette.of(current), swell);
    }
  }

  /// The head set for [m]'s letters, [contact] of the way there.
  void _place(_Frame f, Makhraj m, double contact) {
    final jaw = (WordTimeline._jawFor[m.id] ?? (m.id == 'jawf' ? 0.9 : m.id == 'batn_ush_shafah' ? 0.06 : 0.0)) * contact;
    f.jaw = jaw;
    f.lipPart = m.id == 'ash_shafatain' ? 0 : contact;
    f.velum = m.id == 'taraf_al_lisan_noon' ? 0 : contact;
    f.folds = m.id == 'aqsal_halq' ? contact : 0.75 * contact;
    f.squeeze = m.id == 'wasat_al_halq' ? contact : 0;
    f.shape = _lerpPose(_restTongue, _tongueFor(m.id, WordTimeline._jawFor[m.id] ?? jaw), contact);
  }

  void _letter(_Frame f, double t) {
    if (makhraj.isEmpty) return _areas(f, t);
    final index = (t / _letterHold).floor() % makhraj.length;
    final m = makhraj[index];
    final local = t % _letterHold;
    final on = still ? 1.0 : _eOut(_seg(local, 0.05, 0.4));
    final phase = _frac(local / _letterPeriod);
    // The tongue (or lip) moves to its place, holds there, and eases off a
    // little before the next time.
    final reach = phase < _reach
        ? _eIO(phase / _reach)
        : phase < 0.78
            ? 1.0
            : 1 - 0.6 * _eIO((phase - 0.78) / 0.22);
    final contact = on * reach;
    final hit = phase < _reach ? 0.0 : math.exp(-(phase - _reach) * 3);
    final ring = _seg(phase, _reach, 0.6);
    final colour = palette.of(m.area);

    if (m.id == 'jawf') {
      _place(f, m, on);
      f.shape = _jawTongue(_restTongue, 0.9 * on);
      _set(f, MakhrajArea.jawf, on * 0.85, on * 0.55);
      f.flows.add(_Flow(_soundRoute, 9, 0.35, on, palette.flow));
      f.inset = _Inset(_InsetKind.lips, Offset.zero, m.id, colour, on);
      f.label = _Label(m.name, colour, on);
      return;
    }
    _place(f, m, contact);
    f.label = _Label(m.part ?? m.name, colour, on);
    // Every other time, from an angle the cut cannot show.
    final second = local >= _letterPeriod;
    final turn = _frac(local / _letterPeriod);
    final veil = still ? 0.0 : math.max(1 - turn / 0.07, (turn - 0.94) / 0.06).clamp(0.0, 1.0);
    final point = m.point!;
    if (m.id == 'ash_shafatain') {
      // The lips close and open, as for ب م; the air leaves as a ring.
      final c = still ? 1.0 : phase < 0.3 ? _eIO(phase / 0.3) : phase < 0.62 ? 1.0 : phase < 0.76 ? 1 - _eIO((phase - 0.62) / 0.14) : 0.0;
      f.lipClose = c;
      f.jaw = 0.22 * (1 - c) * on;
      f.lipPart = 1 - c;
      f.shape = _jawTongue(_restTongue, f.jaw);
      _set(f, MakhrajArea.shafatain, on * (0.35 + 0.55 * c), on * c);
      f.spots.add(_Spot(point, m.area, colour, on * c, hit));
      final rf = _frac(phase - 0.62);
      if (!still && rf < 0.38) f.rings.add(_Ring(const Offset(47, 252.6), 3 + 9 * _eOut(rf / 0.38), 0.8 * (1 - rf / 0.38) * on, colour));
      f.inset = _Inset(second ? _InsetKind.zoom : _InsetKind.lips, point, m.id, colour, on, lit: on * (0.4 + 0.6 * c), veil: veil, callout: point);
      return;
    }
    if (m.id == 'batn_ush_shafah') {
      // The lower lip rises to the edges of the upper front teeth.
      f.lowerLipOnly = true;
      f.lowerLipUp = contact;
      _set(f, MakhrajArea.shafatain, on * 0.6, on * 0.4 * reach);
      f.touched[_Part.upperTooth] = contact;
      f.touchColour = colour;
      f.spots.add(_Spot(point, m.area, colour, contact, hit, withTeeth: true));
      f.inset = _Inset(second ? _InsetKind.lips : _InsetKind.zoom, point, m.id, colour, on, lit: contact, veil: veil, callout: point);
      return;
    }
    if (_isHalq(m.area)) {
      _set(f, m.area, on * (0.5 + 0.25 * reach), on * 0.55 * reach);
    } else {
      _set(f, m.area, 0.16 * on, 0);
    }
    final part = _touches[m.id];
    if (part != null) {
      f.touched[part] = contact;
      f.touchColour = colour;
    }
    if (m.id == 'taraf_al_lisan_szs') {
      // The whistle: a narrow stream over the tip and out between the teeth.
      f.flows.add(_Flow(_whistleRoute, 5, 0.9, contact, palette.flow));
    }
    f.spots.add(_Spot(point, m.area, colour, on * (0.25 + 0.75 * reach), hit));
    if (!still && phase >= _reach && ring < 1) f.rings.add(_Ring(point, 3 + 13 * _eOut(ring), 0.8 * (1 - ring) * on, colour));
    // The sides of the tongue show from below; for them that view comes first.
    final roofFirst = _roofFirst.contains(m.id);
    final roof = _roofTouch.containsKey(m.id) && second != roofFirst;
    f.inset = _Inset(roof ? _InsetKind.roof : _InsetKind.zoom, point, m.id, colour, on, lit: contact, veil: _roofTouch.containsKey(m.id) ? veil : 0, callout: point);
  }

  /// A word, sound by sound: from where the last sound left everything to
  /// where this one needs it, then held there.
  void _word(_Frame f, double t, WordTimeline tl) {
    final local = tl.wrap(t);
    final j = tl.phaseAt(local);
    final ph = tl._phases[j];
    final cur = ph.target;
    final prev = tl._phases[(j - 1 + tl._phases.length) % tl._phases.length].target;
    final since = local - ph.start;
    final approach = math.min(tl._reach, ph.dur * 0.5);
    final e = _eIO(since / approach);
    final arrived = since - approach;
    final hit = arrived < 0 ? 0.0 : math.exp(-arrived * 3);

    f.shape = _lerpPose(prev.tongue, cur.tongue, e);
    f.jaw = _lerp(prev.jaw, cur.jaw, e);
    f.lipClose = _lerp(prev.lipClose, cur.lipClose, e);
    f.lipPart = _lerp(prev.lipPart, cur.lipPart, e);
    f.lowerLipUp = _lerp(prev.lowerLipUp, cur.lowerLipUp, e);
    f.round = _lerp(prev.round, cur.round, e);
    f.velum = _lerp(prev.velum, cur.velum, e);
    f.folds = _lerp(prev.folds, cur.folds, e);
    f.squeeze = _lerp(prev.squeeze, cur.squeeze, e);

    void light(MakhrajArea? area, double lit, double glow) {
      if (area == null) return;
      f.lit[area] = (f.lit[area] ?? 0) + lit;
      f.glow[area] = (f.glow[area] ?? 0) + glow;
    }

    light(prev.area, prev.lit * (1 - e), 0);
    light(cur.area, cur.lit * e, cur.area == MakhrajArea.lisaan ? 0 : 0.5 * e);
    final nasal = _lerp(prev.nasal, cur.nasal, e);
    if (nasal > 0.01) {
      light(MakhrajArea.khayshum, 0.95 * nasal, 0.5 * nasal);
      f.flows.add(_Flow(_nasalRoute, 9, 0.32, nasal, palette.nasalFlow));
    }
    final pp = prev.part, cp = cur.part;
    if (pp != null) f.touched[pp] = 1 - e;
    if (cp != null) f.touched[cp] = math.max(f.touched[cp] ?? 0, e);
    final touchArea = cp != null ? cur.area : prev.area;
    if (touchArea != null) f.touchColour = palette.of(touchArea);

    final sound = _lerp(prev.sound, cur.sound, e);
    if (sound > 0.01) f.flows.add(_Flow(_soundRoute, 9, 0.45, sound, palette.flow));
    final whistle = _lerp(prev.whistle, cur.whistle, e);
    if (whistle > 0.01) f.flows.add(_Flow(_whistleRoute, 5, 0.9, whistle, palette.flow));

    Color of(_Target x) => x.area == null ? palette.of(MakhrajArea.jawf) : palette.of(x.area!);
    final pPoint = prev.point, cPoint = cur.point;
    if (pPoint != null && pPoint != cPoint) f.spots.add(_Spot(pPoint, prev.area!, of(prev), 1 - e, 0, withTeeth: prev.part != null));
    if (cPoint != null) {
      f.spots.add(_Spot(cPoint, cur.area!, of(cur), e, hit, withTeeth: cur.part != null));
      if (cur.ring && !still && arrived >= 0 && arrived < 0.55) {
        final r = arrived / 0.55;
        f.rings.add(_Ring(cPoint, 3 + 12 * _eOut(r), 0.8 * (1 - r), of(cur)));
      }
    }
    // Two labels never share the screen: the old one goes before the new one comes.
    final swap = prev.label != null && prev.label != cur.label;
    if (cur.label != null) f.label = _Label(cur.label!, of(cur), swap ? ((e - 0.45) / 0.55).clamp(0.0, 1.0) : e);
    if (swap) f.fading = _Label(prev.label!, of(prev), (1 - e / 0.45).clamp(0.0, 1.0));

    // The close-up follows the spot from sound to sound, and gives way to
    // another view through a veil.
    final same = prev.view == cur.view && prev.id == cur.id;
    if (prev.view == _InsetKind.zoom && cur.view == _InsetKind.zoom) {
      f.inset = _Inset(_InsetKind.zoom, Offset.lerp(prev.viewAt, cur.viewAt, e)!, cur.id, of(cur), 1,
          lit: e, callout: Offset.lerp(prev.viewAt, cur.viewAt, e));
    } else {
      final shown = e < 0.5 && !same ? prev : cur;
      f.inset = _Inset(shown.view, shown.viewAt, shown.id, of(shown), 1,
          lit: shown.area == null || shown.area == MakhrajArea.jawf ? 0 : (shown == cur ? e : 1 - e),
          veil: same || (prev.view == _InsetKind.lips && cur.view == _InsetKind.lips) ? 0 : 1 - (2 * e - 1).abs(),
          callout: shown.view == _InsetKind.lips ? _lipsPoint : shown.viewAt);
    }

    final s = ph.sound >= 0 ? tl.sounds[ph.sound] : null;
    if (s == null || still) return;
    if (ph.kind == _PhaseKind.consonant && s.qalqalah && cPoint != null) {
      // Qalqalah: held, then let go with a small bounce.
      final q = (since - (ph.dur - WordTimeline.bounce)) / WordTimeline.bounce;
      if (q > 0) {
        final qq = q.clamp(0.0, 1.0);
        final bounce = math.sin(qq * math.pi * 2.2).abs() * math.exp(-qq * 3.5);
        if (s.makhraj == 'ash_shafatain') {
          f.lipClose = cur.lipClose * (1 - _eOut(qq / 0.4));
          f.lipPart = _eOut(qq / 0.4);
          f.jaw = 0.25 * _eOut(qq);
        } else {
          f.shape = _lerpPose(cur.tongue, _jawTongue(_restTongue, 0.3), 0.55 * _eOut(qq / 0.5));
          f.tongueDy = -2.4 * bounce;
          f.jaw = _lerp(cur.jaw, 0.3, _eOut(qq));
          if (cp != null) f.touched[cp] = 1 - _eOut(qq / 0.4);
        }
        f.rings.add(_Ring(cPoint, 3 + 14 * _eOut(qq), 0.9 * (1 - qq), of(cur)));
      }
    }
    if (ph.kind == _PhaseKind.vowel && s.beats > 1) {
      // Madd: a pulse on every count it is held.
      final c = arrived / WordTimeline.count;
      if (c >= 0 && c < s.beats) {
        final beat = _frac(c);
        f.rings.add(_Ring(_lipsPoint, 4 + 9 * _eOut(beat), 0.75 * (1 - beat), palette.jawf));
      }
    }
  }

  void _qalqalahScene(_Frame f, double t) {
    final i = (t / _qalqalahPeriod).floor() % _qalqalah.length;
    final phase = _frac(t / _qalqalahPeriod);
    final (letter, id) = _qalqalah[i];
    final m = makharij[id]!;
    final lips = id == 'ash_shafatain';
    final colour = palette.of(m.area);
    final hold = phase < 0.30 ? _eOut(phase / 0.12) : 1 - _eOut((phase - 0.30) / 0.30);
    final let = ((phase - 0.30) / 0.70).clamp(0.0, 1.0);
    final hit = phase < 0.30 ? 0.0 : math.exp(-let * 4);
    final bounce = phase < 0.30 ? 0.0 : (math.sin(let * math.pi * 2.2)).abs() * math.exp(-let * 3.5);
    // Held at its place, then let go with a bounce.
    _place(f, m, 1);
    if (lips) {
      f.lipClose = hold;
      f.lipPart = 1 - hold;
      f.jaw = 0.28 * (1 - hold);
      f.shape = _jawTongue(_restTongue, f.jaw);
      _set(f, MakhrajArea.shafatain, 0.35 + 0.55 * hold, hit);
    } else {
      f.shape = _lerpPose(_jawTongue(_restTongue, 0.3), f.shape!, 0.25 + 0.75 * hold);
      f.tongueDy = -2.6 * bounce;
      _set(f, MakhrajArea.lisaan, 0.24, 0);
      final part = _touches[id];
      if (part != null) f.touched[part] = hold;
    }
    f.spots.add(_Spot(m.point!, m.area, colour, 0.3 + 0.7 * math.max(hold, hit), hit));
    if (phase >= 0.30) f.rings.add(_Ring(m.point!, 3 + 14 * _eOut(let), 0.9 * (1 - let), colour));
    final fade = still ? 1.0 : math.min(1.0, phase * 8) * (phase > 0.9 ? (1 - phase) / 0.1 : 1);
    f.texts.add(_Text(letter, Offset(_letterSlot.dx, _letterSlot.dy - 3 * bounce), 30, fade, _tissue.labelText));
    f.inset = _Inset(lips ? _InsetKind.lips : _InsetKind.zoom, m.point!, id, colour, 1, lit: hold, veil: still ? 0 : (1 - phase / 0.07).clamp(0.0, 1.0), callout: m.point);
    f.label = _Label(phase < 0.30 ? 'Held at its place' : 'Let go, with a bounce', colour, 1);
  }

  void _madd(_Frame f, double t) {
    final on = still ? 1.0 : _eOut(_seg(t, 0.1, 0.4));
    f.jaw = 0.9 * on;
    f.lipPart = on;
    f.velum = on;
    f.folds = 0.8 * on;
    f.shape = _jawTongue(_restTongue, f.jaw);
    _set(f, MakhrajArea.jawf, 0.85 * on, 0.6 * on);
    f.flows.add(_Flow(_soundRoute, 10, 0.35, on, palette.flow));
    f.inset = _Inset(_InsetKind.lips, Offset.zero, '', palette.jawf, 1, callout: _lipsPoint);
    f.label = _Label('Mouth open, voice held', palette.jawf, on);
  }

  void _ghunnah(_Frame f, double t) {
    final on = still ? 1.0 : _eOut(_seg(t, 0.1, 0.5));
    final dur = _countDuration(MakhrajScene.ghunnah);
    final local = t >= _countLead ? (t - _countLead) % _countCycle(MakhrajScene.ghunnah, 2) : -1.0;
    final beat = local >= 0 && local < 2 * dur ? math.exp(-((local % dur) / dur) * 2.6) : 0.0;
    _place(f, makharij['taraf_al_lisan_noon']!, on);
    _set(f, MakhrajArea.khayshum, on * 0.9, on * 0.6);
    if (beat > 0) f.rings.add(_Ring(_velumPoint, 5 + 9 * (1 - beat), 0.8 * beat, palette.khayshum));
    f.flows.add(_Flow(_nasalRoute, 11, 0.3, on, palette.nasalFlow));
    f.texts.add(_Text('نّ', _letterSlot, 30, on, _tissue.labelText));
    f.inset = _Inset(_InsetKind.zoom, _velumPoint, '', palette.khayshum, 1, callout: _velumPoint);
    f.label = _Label('Soft palate down, nose open', palette.khayshum, on);
  }

  void _ikhfa(_Frame f, double t) {
    final on = still ? 1.0 : _eOut(_seg(t, 0.1, 0.5));
    final beat = 0.5 + 0.5 * math.sin(t * 2.4);
    // The tongue rises towards the noon's place but stops short of it.
    _place(f, makharij['taraf_al_lisan_noon']!, 0.62 * on);
    f.jaw = 0.14 * on;
    _set(f, MakhrajArea.lisaan, 0.16 * on, 0);
    _set(f, MakhrajArea.khayshum, on * 0.85, on * 0.6);
    f.flows.add(_Flow(_nasalRoute, 10, 0.3, on, palette.nasalFlow));
    f.texts.add(_Text('ن', _letterSlot, 30, (0.45 + 0.15 * beat) * on, _tissue.labelText));
    f.inset = _Inset(_InsetKind.zoom, const Offset(77, 244), '', palette.khayshum, 1, callout: const Offset(77, 244));
    f.label = _Label('The tongue does not touch', palette.khayshum, on);
  }

  void _idgham(_Frame f, double t) {
    const period = 2.8;
    final p = _frac(t / period);
    final move = _eIO(_seg(p, 0.25, 0.2));
    final close = _eIO(_seg(p, 0.42, 0.08)) * (1 - _eIO(_seg(p, 0.86, 0.1)));
    final contact = (1 - move) * _eIO(_seg(p, 0, 0.15));
    _place(f, makharij['taraf_al_lisan_noon']!, contact);
    f.velum = 0;
    f.lipPart = 1 - close;
    f.lipClose = close;
    _set(f, MakhrajArea.lisaan, 0.16 * contact);
    _set(f, MakhrajArea.shafatain, 0.9 * close, close);
    _set(f, MakhrajArea.khayshum, 0.8 * close, 0.75 * close);
    f.spots
      ..add(_Spot(_noonPoint, MakhrajArea.lisaan, palette.lisaan, contact, 0))
      ..add(_Spot(_lipsPoint, MakhrajArea.shafatain, palette.shafatain, close, 0));
    if (close > 0.01) f.flows.add(_Flow(_nasalRoute, 9, 0.3, close, palette.nasalFlow));
    final noon = 1 - _eIO(_seg(p, 0.25, 0.2));
    final meem = _eIO(_seg(p, 0.4, 0.15)) * (1 - _seg(p, 0.9, 0.1));
    f.texts.add(_Text('ن', _letterSlot, 30, noon, _tissue.labelText));
    f.texts.add(_Text('مّ', _letterSlot, 30, meem, palette.shafatain));
    _noonThen(f, p, 0.38, _InsetKind.lips, _lipsPoint, palette.shafatain, close, 'Noon: tongue on the gums', 'Merged into the next letter');
  }

  void _iqlab(_Frame f, double t) {
    const period = 2.4;
    final p = _frac(t / period);
    final c = p < 0.28 ? 0.0 : p < 0.42 ? _eIO((p - 0.28) / 0.14) : p < 0.82 ? 1.0 : p < 0.94 ? 1 - _eIO((p - 0.82) / 0.12) : 0.0;
    final contact = 0.6 * _eIO(_seg(p, 0, 0.14)) * (1 - _eIO(_seg(p, 0.24, 0.14)));
    _place(f, makharij['taraf_al_lisan_noon']!, contact);
    f.velum = 0;
    f.lipPart = 1 - c;
    f.lipClose = c;
    _set(f, MakhrajArea.shafatain, 0.9 * c, c);
    _set(f, MakhrajArea.khayshum, 0.8 * c, 0.75 * c);
    f.spots.add(_Spot(_lipsPoint, MakhrajArea.shafatain, palette.shafatain, c, 0));
    if (c > 0.01) f.flows.add(_Flow(_nasalRoute, 9, 0.3, c, palette.nasalFlow));
    f.texts.add(_Text('ن', _letterSlot, 30, 1 - c, _tissue.labelText));
    f.texts.add(_Text('م', _letterSlot, 30, c, palette.shafatain));
    f.inset = _Inset(_InsetKind.lips, _lipsPoint, '', palette.shafatain, 1, lit: c, callout: _lipsPoint);
    f.label = _Label(c > 0.5 ? 'Meem: lips closed' : 'The noon is not said', palette.shafatain, 1);
  }

  void _izhar(_Frame f, double t) {
    const period = 2.6;
    final p = _frac(t / period);
    final noon = 1 - _eIO(_seg(p, 0.42, 0.1));
    final throat = _eIO(_seg(p, 0.45, 0.1)) * (1 - _seg(p, 0.9, 0.1));
    final contact = noon * _eIO(_seg(p, 0, 0.12));
    final m = throat > contact ? makharij['wasat_al_halq']! : makharij['taraf_al_lisan_noon']!;
    _place(f, m, math.max(contact, throat));
    f.squeeze = throat;
    _set(f, MakhrajArea.lisaan, 0.16 * contact);
    _set(f, MakhrajArea.halqMiddle, 0.8 * throat, 0.8 * throat);
    f.spots
      ..add(_Spot(_noonPoint, MakhrajArea.lisaan, palette.lisaan, contact, 0))
      ..add(_Spot(_wasatPoint, MakhrajArea.halqMiddle, palette.halq, throat, 0));
    final ring = _seg(p, 0.1, 0.35);
    if (ring > 0 && ring < 1) f.rings.add(_Ring(_noonPoint, 3 + 12 * _eOut(ring), 0.8 * (1 - ring), palette.lisaan));
    f.texts.add(_Text('ن', _letterSlot, 30, noon, _tissue.labelText));
    f.texts.add(_Text('ع', _letterSlot, 30, throat, palette.halq));
    _noonThen(f, p, 0.48, _InsetKind.zoom, _wasatPoint, palette.halq, throat, 'Noon: said clearly', 'Then the throat letter');
  }

  /// The close-up and the label of a scene that goes from the noon to
  /// something else, changing at [at] of its cycle [p].
  void _noonThen(_Frame f, double p, double at, _InsetKind then, Offset point, Color colour, double lit, String first, String second) {
    final veil = still ? 0.0 : math.max(0.0, 1 - (p - at).abs() / 0.05);
    final after = p >= at;
    f.inset = after ? _Inset(then, point, '', colour, 1, lit: lit, veil: veil, callout: point) : _Inset(_InsetKind.zoom, _noonPoint, '', palette.lisaan, 1, veil: veil, callout: _noonPoint);
    f.label = _Label(after ? second : first, after ? colour : palette.lisaan, 1 - veil);
  }

  @override
  bool shouldRepaint(MakhrajHeadPainter old) =>
      old.scene != scene ||
      !listEquals(old.makhraj, makhraj) ||
      old.palette != palette ||
      old.dark != dark ||
      old.pixelRatio != pixelRatio ||
      old.still != still ||
      old.held != held ||
      old.steps != steps ||
      old.time != time ||
      old.timeline != timeline;
}
