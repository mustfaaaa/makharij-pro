import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../../data/makharij.dart';
import '../../../models/sound_time.dart';
import '../../../theme/app_colors.dart';
import '../../../theme/app_typography.dart';
import 'spoken_word.dart';

part 'head_anatomy.dart';
part 'head_insets.dart';
part 'head_painter.dart';

/// What the head in profile shows.
///
/// [letter] lights the makhraj of one letter (or cycles through several);
/// [word] says a written word sound by sound -- the mouth opening for a
/// vowel, the tongue going to each letter's place, the lips closing; the
/// others act out a rule: where the sound goes and what moves.
enum MakhrajScene { areas, letter, word, qalqalah, madd, ghunnah, ikhfa, idgham, iqlab, izhar }

extension MakhrajSceneCaption on MakhrajScene {
  /// One line under the drawing. [letter] and [word] have none: the screen,
  /// or the word's own row of sounds, names what is happening.
  String get caption => switch (this) {
        MakhrajScene.areas => 'Five areas; the throat in three.',
        MakhrajScene.letter => '',
        MakhrajScene.word => '',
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

/// The head cut down the middle, facing left (the way Arabic is read), drawn
/// as an anatomical plate, with the five areas where letters are made: the
/// jawf (the open mouth), the throat in three bands, the tongue, the lips and
/// the nose. A round close-up beside it shows the spot itself, larger, or from
/// an angle the cut cannot show: the roof of the mouth from below, or the lips
/// from the front.
///
/// It animates on its own ticker. With animations turned off in the system it
/// shows one still, representative frame. [counts], for madd and ghunnah, adds a row of
/// beats that fills as the sound is held; [legend] names the five areas.
///
/// [MakhrajScene.word] says [word] sound by sound and shows the sounds as a
/// row under the drawing: the one being said is lit, and tapping one stops
/// the drawing on it. It is a teaching drawing of how the text is said, not
/// a picture of anyone's mouth. With a [voice], it keeps time with a recording
/// for as long as that plays.
class MakhrajHead extends StatefulWidget {
  final MakhrajScene scene;

  /// Makhraj ids (see `makharij`) for [MakhrajScene.letter]. Several are
  /// shown in turn, a few seconds each.
  final List<String> makhraj;
  final int? counts;
  final bool legend;

  /// The written text [MakhrajScene.word] says, with its marks; see
  /// [spokenSounds] for [quran] and [reading].
  final String? word;
  final bool quran;
  final String? reading;

  /// The word is stopped on, as at the end of an ayah.
  final bool stopping;

  /// A recording of [word] to move with while it is heard.
  final HeadVoice? voice;

  /// Whether the sounds are shown in a row under the drawing.
  final bool sounds;
  const MakhrajHead({
    super.key,
    required this.scene,
    this.makhraj = const [],
    this.counts,
    this.legend = false,
    this.word,
    this.quran = false,
    this.reading,
    this.stopping = false,
    this.voice,
    this.sounds = true,
  });

  static Future<void>? _preparing;

  /// Paints beforehand what every drawing [width] wide starts from, for a page
  /// that is about to show one: a phone needs up to two seconds for it. It is
  /// done in parts, and only while nothing on the page moves.
  static Future<void> prepare(BuildContext context, double width) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final painter = MakhrajHeadPainter._(
      scene: MakhrajScene.word,
      makhraj: const [],
      time: ValueNotifier(0),
      palette: dark ? MakhrajPalette.dark : MakhrajPalette.light,
      still: false,
      held: true, // nothing comes after it
      dark: dark,
      pixelRatio: MediaQuery.devicePixelRatioOf(context),
      plates: _HeadPlates(forAll: true),
      steps: 15,
      timeline: WordTimeline(spokenSounds('بَ')),
    );
    final box = MakhrajHeadPainter.box;
    Future<void> work() async {
      await _preparing;
      for (final part in painter._firstWork(Size(width, width * box.height / box.width))) {
        // Something that never stops moving is not waited for for ever.
        for (var i = 0; i < 90; i++) {
          await SchedulerBinding.instance.endOfFrame;
          if (SchedulerBinding.instance.transientCallbackCount == 0) break;
        }
        part();
      }
    }

    return _preparing = work();
  }

  @override
  State<MakhrajHead> createState() => _MakhrajHeadState();
}

/// A recording for the drawing to keep time with: when each letter is said in
/// it, and how far it has come, in seconds, or null while it is not heard.
class HeadVoice {
  final List<SoundTime> times;
  final double? Function() position;
  const HeadVoice({required this.times, required this.position});
}

class _MakhrajHeadState extends State<MakhrajHead> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<double> _t = ValueNotifier(0);
  Duration _base = Duration.zero;
  Duration _last = Duration.zero;
  bool _still = false;

  /// The word's sounds and when each is said, for [MakhrajScene.word].
  WordTimeline? _timeline;

  /// The sound being said, for the row under the drawing; -1 between sounds.
  final ValueNotifier<int> _current = ValueNotifier(-1);

  /// The sound the drawing is stopped on, when the learner tapped one.
  int? _held;
  bool _slow = false;

  /// [_timeline] in the voice's own time, and whether it is being followed.
  WordTimeline? _spoken;
  bool _following = false;
  final _HeadPlates _plates = _HeadPlates();
  double get _speed => _slow ? 0.55 : 1.0;

  void _tick(Duration elapsed) {
    _last = elapsed;
    if (_follow()) return;
    if (_held != null) return;
    _t.value = (elapsed - _base).inMicroseconds / 1e6 * _speed;
    final tl = _timeline;
    if (tl != null) _current.value = tl.soundAt(_t.value);
  }

  /// Moves with the voice while it is heard; false when there is none, and
  /// the drawing goes at its own pace.
  bool _follow() {
    // FLOW-RATTIL Q3 [Frontend]: Tasveer Qari ki awaz ke waqt par chalti hai: jis lamhe harf bola
    //   gaya, usi lamhe zuban aur hont apni jagah par.
    final spoken = _spoken;
    final at = spoken == null ? null : widget.voice?.position();
    if (at == null) {
      if (_following) {
        // Its own round begins again, once the voice has ended.
        setState(() => _following = false);
        _base = _last;
        _current.value = -1;
      }
      return false;
    }
    if (!_following) {
      setState(() {
        _following = true;
        _held = null;
      });
    }
    _t.value = at;
    _current.value = spoken!.soundAt(at);
    return true;
  }

  @override
  void initState() {
    super.initState();
    _timeline = _buildTimeline();
    _spoken = _buildSpoken();
  }

  WordTimeline? _buildSpoken() {
    final sounds = _timeline?.sounds, times = widget.voice?.times;
    if (sounds == null || times == null || times.isEmpty) return null;
    return WordTimeline.following(sounds, times);
  }

  WordTimeline? _buildTimeline() {
    final word = widget.word;
    if (widget.scene != MakhrajScene.word || word == null) return null;
    final sounds = spokenSounds(word, quran: widget.quran, reading: widget.reading, stopping: widget.stopping);
    return sounds.isEmpty ? null : WordTimeline(sounds);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = MediaQuery.disableAnimationsOf(context);
    if (still == _still && (_ticker.isActive || still)) return;
    _still = still;
    if (still) {
      _ticker.stop();
      _showStill();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _showStill() {
    final tl = _timeline;
    if (tl != null) {
      final k = _held ?? 0;
      _t.value = tl.holdTime(k);
      _current.value = k;
    } else {
      _t.value = _stillTime(widget.scene);
    }
  }

  @override
  void didUpdateWidget(MakhrajHead old) {
    super.didUpdateWidget(old);
    if (old.scene != widget.scene ||
        !listEquals(old.makhraj, widget.makhraj) ||
        old.counts != widget.counts ||
        old.word != widget.word ||
        old.quran != widget.quran ||
        old.stopping != widget.stopping ||
        old.reading != widget.reading) {
      // A new scene starts from its beginning, and has other shapes.
      _plates.forgetShapes();
      _timeline = _buildTimeline();
      _spoken = _buildSpoken();
      _following = false;
      _held = null;
      _base = _last;
      _current.value = -1;
      if (_still) {
        _showStill();
      } else {
        _t.value = 0;
      }
    } else if (!identical(old.voice?.times, widget.voice?.times)) {
      _spoken = _buildSpoken();
    }
  }

  /// Stops the drawing on sound [k], or lets it run on when it is already
  /// stopped there.
  void _hold(int k) {
    final tl = _timeline;
    if (tl == null || _following) return;
    setState(() {
      if (_held == k && !_still) {
        _resume();
      } else {
        _held = k;
        _t.value = tl.holdTime(k);
        _current.value = k;
      }
    });
  }

  void _resume() {
    final t = _t.value;
    _held = null;
    _base = _last - Duration(microseconds: (t / _speed * 1e6).round());
  }

  void _togglePlay() {
    final tl = _timeline;
    if (tl == null) return;
    setState(() {
      if (_held != null) {
        _resume();
      } else {
        final k = math.max(0, tl.soundAt(_t.value));
        _held = k;
        _t.value = tl.holdTime(k);
        _current.value = k;
      }
    });
  }

  void _toggleSlow() {
    final t = _t.value;
    setState(() => _slow = !_slow);
    if (_held == null) _base = _last - Duration(microseconds: (t / _speed * 1e6).round());
  }

  @override
  void dispose() {
    _ticker.dispose();
    _t.dispose();
    _current.dispose();
    _plates.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = dark ? MakhrajPalette.dark : MakhrajPalette.light;
    final makhraj = [for (final id in widget.makhraj) if (makharij[id] != null) makharij[id]!];
    final timeline = _following ? _spoken : _timeline;
    final scene = widget.scene == MakhrajScene.word && timeline == null ? MakhrajScene.areas : widget.scene;
    final head = AspectRatio(
      aspectRatio: MakhrajHeadPainter.box.width / MakhrajHeadPainter.box.height,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: MakhrajHeadPainter._(
            scene: scene,
            makhraj: makhraj,
            time: _t,
            palette: palette,
            still: _still,
            held: _held != null,
            dark: dark,
            pixelRatio: MediaQuery.devicePixelRatioOf(context),
            plates: _plates,
            // As many to the eye when it plays slowly.
            steps: _slow ? 20 : 15,
            timeline: timeline,
          ),
        ),
      ),
    );
    final counts = widget.counts;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Semantics(
            image: true,
            label: _semantics(makhraj),
            child: ExcludeSemantics(child: head),
          ),
        ),
        if (counts != null && counts > 0) ...[
          const SizedBox(height: 12),
          ExcludeSemantics(
            child: ValueListenableBuilder<double>(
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
          ),
        ],
        if (widget.legend) ...[
          const SizedBox(height: 12),
          ExcludeSemantics(
            child: ValueListenableBuilder<double>(
              valueListenable: _t,
              builder: (context, t, _) => _Legend(
                palette: palette,
                current: widget.scene == MakhrajScene.areas && !_still ? MakhrajHeadPainter.currentArea(t) : null,
              ),
            ),
          ),
        ],
        if (timeline != null && widget.sounds) ...[
          const SizedBox(height: 10),
          ValueListenableBuilder<int>(
            valueListenable: _current,
            builder: (context, current, _) => _SoundRow(
              sounds: timeline.sounds,
              current: _held ?? current,
              held: _held,
              still: _still || _following,
              slow: _slow,
              onTap: _hold,
              onPlay: _togglePlay,
              onSlow: _toggleSlow,
            ),
          ),
        ],
      ],
    );
  }

  String _semantics(List<Makhraj> makhraj) {
    final timeline = _timeline;
    if (timeline != null) {
      final reading = [for (final (i, s) in timeline.sounds.indexed) s.reading(first: i == 0)].join(' ');
      return 'Diagram of the head saying $reading, sound by sound';
    }
    if (widget.scene == MakhrajScene.letter && makhraj.isNotEmpty) {
      return 'Diagram of the head: ${makhraj.map((m) => m.name.toLowerCase()).join(', then ')}';
    }
    return 'Diagram of the head. ${widget.scene.caption}';
  }

  static double _stillTime(MakhrajScene scene) => switch (scene) {
        MakhrajScene.areas => 0,
        // Halfway through a letter's cycle: the tongue (or lip) is at its place.
        MakhrajScene.letter => 1.0,
        MakhrajScene.word => 0,
        MakhrajScene.qalqalah => 0.2 * 1.4,
        MakhrajScene.madd => 2,
        MakhrajScene.ghunnah => 0.6,
        MakhrajScene.ikhfa => 1,
        MakhrajScene.idgham => 0.62 * 2.8,
        MakhrajScene.iqlab => 0.6 * 2.4,
        MakhrajScene.izhar => 0.2 * 2.6,
      };
}

/// The word's sounds in a row, right to left as it is written, the one being
/// said lit; under them, what is happening at that sound. Tapping a sound
/// stops the drawing on it.
class _SoundRow extends StatefulWidget {
  final List<Sound> sounds;
  final int current;
  final int? held;
  final bool still;
  final bool slow;
  final ValueChanged<int> onTap;
  final VoidCallback onPlay;
  final VoidCallback onSlow;
  const _SoundRow({
    required this.sounds,
    required this.current,
    required this.held,
    required this.still,
    required this.slow,
    required this.onTap,
    required this.onPlay,
    required this.onSlow,
  });

  @override
  State<_SoundRow> createState() => _SoundRowState();
}

class _SoundRowState extends State<_SoundRow> {
  late List<GlobalKey> _keys = [for (final _ in widget.sounds) GlobalKey()];

  @override
  void didUpdateWidget(_SoundRow old) {
    super.didUpdateWidget(old);
    if (old.sounds.length != widget.sounds.length) _keys = [for (final _ in widget.sounds) GlobalKey()];
    if (old.current != widget.current && widget.current >= 0 && widget.current < _keys.length) {
      // Keep the sound being said in view when the row is wider than the screen.
      final key = _keys[widget.current];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = key.currentContext;
        final chip = context?.findRenderObject();
        if (context == null || chip == null || !mounted) return;
        // This row alone: Scrollable.ensureVisible would move the page it is
        // on as well, at every sound.
        Scrollable.of(context).position.ensureVisible(
          chip,
          alignment: 0.5,
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final sounds = widget.sounds;
    final current = widget.current;
    final s = current >= 0 && current < sounds.length ? sounds[current] : null;
    final m = s == null ? null : makharij[s.makhraj];
    final caption = s == null
        ? 'Tap a sound to stop on it.'
        : s.note ?? (m == null ? '' : '${m.name}.');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (!widget.still)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: widget.held != null ? 'Play' : 'Pause',
                onPressed: widget.onPlay,
                icon: Icon(widget.held != null ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 22),
              ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Directionality(
                  textDirection: TextDirection.rtl,
                  child: Row(
                    children: [
                      for (var i = 0; i < sounds.length; i++) ...[
                        if (i > 0) SizedBox(width: sounds[i - 1].gapAfter == 2 ? 12 : sounds[i - 1].gapAfter == 1 ? 7 : 3),
                        _SoundChip(
                          key: _keys[i],
                          sound: sounds[i],
                          first: i == 0 || sounds[i - 1].gapAfter == 2,
                          on: i == current,
                          onTap: () => widget.onTap(i),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            if (!widget.still)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: widget.slow ? 'Normal speed' : 'Slower',
                isSelected: widget.slow,
                onPressed: widget.onSlow,
                icon: Icon(Icons.slow_motion_video_rounded, size: 20, color: widget.slow ? AppColors.goldInk : AppColors.textMuted),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: Text(
            caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary, height: 1.3),
          ),
        ),
      ],
    );
  }
}

class _SoundChip extends StatelessWidget {
  final Sound sound;
  final bool first;
  final bool on;
  final VoidCallback onTap;
  const _SoundChip({super.key, required this.sound, required this.first, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final reading = sound.reading(first: first);
    return Semantics(
      button: true,
      selected: on,
      label: 'Stop on ${reading.isEmpty ? sound.letter : reading}',
      excludeSemantics: true,
      child: Material(
        color: on ? AppColors.gold.withValues(alpha: 0.16) : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: on ? AppColors.gold : AppColors.border, width: on ? 1.4 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 34),
            child: Padding(
              // Room at the top for a zabar over a tall letter.
              padding: const EdgeInsets.fromLTRB(7, 5, 7, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    sound.text,
                    textDirection: TextDirection.rtl,
                    style: AppTypography.arabicWord(
                      fontSize: 21,
                      color: sound.unwritten ? AppColors.textMuted : (on ? AppColors.goldInk : AppColors.textPrimary),
                      weight: FontWeight.w700,
                    ).copyWith(height: 1.75),
                  ),
                  Text(
                    reading.isEmpty ? '·' : reading,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: AppTypography.ui,
                      fontSize: 10.5,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                      color: on ? AppColors.goldInk : AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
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
  final Color jawf;
  final Color halq;
  final Color lisaan;
  final Color shafatain;
  final Color khayshum;
  final Color spark;
  final Color flow;
  final Color nasalFlow;
  const MakhrajPalette({
    required this.jawf,
    required this.halq,
    required this.lisaan,
    required this.shafatain,
    required this.khayshum,
    required this.spark,
    required this.flow,
    required this.nasalFlow,
  });

  Color of(MakhrajArea area) => switch (area) {
        MakhrajArea.jawf => jawf,
        MakhrajArea.halqDeep || MakhrajArea.halqMiddle || MakhrajArea.halqNear => halq,
        MakhrajArea.lisaan => lisaan,
        MakhrajArea.shafatain => shafatain,
        MakhrajArea.khayshum => khayshum,
      };

  static const dark = MakhrajPalette(
    jawf: Color(0xFFEFA556),
    halq: Color(0xFFDD6FA2),
    lisaan: Color(0xFF75A3E8),
    shafatain: Color(0xFFEF7166),
    khayshum: Color(0xFF3FC7B2),
    spark: Color(0xFFFFF3D1),
    flow: Color(0xFFF4D797),
    nasalFlow: Color(0xFF8FE6D7),
  );

  static const light = MakhrajPalette(
    jawf: Color(0xFFE08E3C),
    halq: Color(0xFFB3477A),
    lisaan: Color(0xFF3A6FB8),
    shafatain: Color(0xFFC8413F),
    khayshum: Color(0xFF1F8A7E),
    spark: Color(0xFFFFFBF0),
    flow: Color(0xFFC9852F),
    nasalFlow: Color(0xFF1F8A7E),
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

/// Path data parsed once and built again when a part of it moves.
class _PathData {
  final List<String> ops;
  final List<List<double>> args;
  const _PathData(this.ops, this.args);

  factory _PathData.parse(String d) {
    final ops = <String>[];
    final args = <List<double>>[];
    final tokens = RegExp(r'[MCLZ]|-?\d+(?:\.\d+)?').allMatches(d).map((m) => m.group(0)!).toList();
    var i = 0;
    var command = 'M';
    while (i < tokens.length) {
      final token = tokens[i];
      if (token.length == 1 && 'MCLZ'.contains(token)) {
        command = token;
        i++;
        if (command == 'Z') {
          ops.add('Z');
          args.add(const []);
          continue;
        }
      }
      final n = command == 'C' ? 6 : 2;
      ops.add(command);
      args.add([for (var k = 0; k < n; k++) double.parse(tokens[i + k])]);
      i += n;
      if (command == 'M') command = 'L';
    }
    return _PathData(ops, args);
  }

  /// Adds the path to [path], every point passed through [map]; [join]
  /// continues the path there rather than starting a new contour.
  void addTo(Path path, {Offset Function(Offset)? map, bool join = false}) {
    Offset p(List<double> a, int k) => map == null ? Offset(a[k], a[k + 1]) : map(Offset(a[k], a[k + 1]));
    for (var i = 0; i < ops.length; i++) {
      final a = args[i];
      switch (ops[i]) {
        case 'M':
          final q = p(a, 0);
          join && i == 0 ? path.lineTo(q.dx, q.dy) : path.moveTo(q.dx, q.dy);
        case 'L':
          final q = p(a, 0);
          path.lineTo(q.dx, q.dy);
        case 'C':
          final c1 = p(a, 0), c2 = p(a, 2), q = p(a, 4);
          path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, q.dx, q.dy);
        case 'Z':
          path.close();
      }
    }
  }

  Path build({Offset Function(Offset)? map}) {
    final path = Path();
    addTo(path, map: map);
    return path;
  }
}

/// Where the jaw turns: near the ear, behind the throat.
const Offset _hinge = Offset(170, 226);

/// How far the jaw turns, in radians, with the mouth wide open.
const double _jawMax = 0.13;

/// [p] turned about [_hinge] by [phi]; a negative [phi] opens the mouth.
Offset _turn(Offset p, double phi) {
  if (phi == 0) return p;
  final dx = p.dx - _hinge.dx, dy = p.dy - _hinge.dy;
  final c = math.cos(phi), s = math.sin(phi);
  return Offset(_hinge.dx + dx * c - dy * s, _hinge.dy + dx * s + dy * c);
}

/// How much of the jaw's turn a point of the chin and neck takes: all of it
/// at the chin, none at the neck.
double _chinWeight(double x) => ((128 - x) / 28).clamp(0.0, 1.0);

/// How much a point of the tongue moves with the jaw: the tip all the way,
/// the root, held in the throat, hardly at all.
double _tongueWeight(double x) => ((150 - x) / 45).clamp(0.0, 1.0);

/// A tongue shape lowered with the jaw [open] (0..1).
List<double> _jawTongue(List<double> p, double open) {
  if (open <= 0) return p;
  final phi = -_jawMax * open;
  final out = List<double>.of(p);
  for (var i = 0; i < p.length; i += 2) {
    final q = _turn(Offset(p[i], p[i + 1]), phi * _tongueWeight(p[i]));
    out[i] = q.dx;
    out[i + 1] = q.dy;
  }
  return out;
}

/// The matrix that turns the jaw's own parts -- the lower lip, the lower
/// teeth and their gum -- by [phi].
Float64List _jawMatrix(double phi) {
  final c = math.cos(phi), s = math.sin(phi);
  final hx = _hinge.dx, hy = _hinge.dy;
  return Float64List.fromList([
    c, s, 0, 0, //
    -s, c, 0, 0, //
    0, 0, 1, 0, //
    hx - c * hx + s * hy, hy - s * hx - c * hy, 0, 1,
  ]);
}
const String _dUpperIncisor = 'M65.6 239 C64.8 243 64.8 247.5 65.4 252.2 C66.4 252.9 67.6 252.9 68.7 252.5 '
    'C70.2 248.5 71.8 244 73.6 240 C71 239.2 68 238.8 65.6 239 Z';
const String _dLowerIncisor = 'M67.4 267 C66.9 262.5 67.2 258 68 254.6 C68.9 254.1 70 254.1 70.9 254.5 '
    'C71.8 258.5 73 262.8 74.4 267 C72 267.6 69.6 267.6 67.4 267 Z';
/// The voice's way out: up the windpipe between the vocal folds, up the throat
/// behind the epiglottis, over the tongue and out between the teeth and lips.
const String _dSound = 'M146 392 C146 372 147 358 147.6 346 C148.4 334 157 326 161 316 C164.4 307 165 296 163.4 283 '
    'C161.6 266 156 250 146 245 C137 241 124 236 110 236 C98 236 88 240 81 245.4 C75 249.6 70.4 252.4 66 253 L56 253.4 L20 254';

/// Up the throat, behind the hanging soft palate, along the nose and out of
/// the nostril.
const String _dNasalRoute = 'M146 392 C146 372 147 358 147.6 346 C148.4 334 157 326 161 316 C164.4 307 165.4 296 164.6 280 '
    'C163.6 262 165 246 161 232 C157 219 146 214 130 211.6 C110 208.6 86 211 69 215.6 C58 219 51.6 224 49 231 C46.6 238 41 245 30 251';

/// The narrow stream of ص ز س: over the tongue's tip, out between the teeth.
const String _dWhistle = 'M94 238.6 C86 239 80 240.4 76.6 243.6 C73.2 246.8 71 251 69.6 253.2 L56 253.6 L22 254';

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
    129, 242.6, 139.4, 234.4, 148.2, 236.6, 154.4, 238.8, 154.6, 257, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 74.8, 260.6,
  ],
  // The back of the tongue near the uvula, not touching: غ خ rub there.
  'adnal_halq': [
    74.6, 257.6, 76.5, 253.6, 80.5, 250.8, 87, 249.4, 95, 247.8, 105, 246, 117, 245, //
    130, 244, 142, 240.6, 150.6, 244.6, 157, 247.8, 157.6, 262, 154.6, 279, //
    152.6, 292, 151, 304, 153, 316, 74.8, 260.6,
  ],
  // The root of the tongue drawn back into the throat: ع ح.
  'wasat_al_halq': [
    76.2, 258.6, 78, 254.8, 82, 252.4, 88.4, 251.4, 96, 250.2, 106, 249.4, 117.6, 249, //
    130, 248.8, 141, 251, 147.6, 256.6, 154.6, 262.6, 157.6, 272, 157.6, 284, //
    157.4, 295, 153.6, 305, 153, 316, 76.4, 261.6,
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
    63.9, 254.6, 63.7, 253, 67, 252.8, 73.4, 252.2, 83, 250.4, 100, 246.6, 116, 244.6, //
    129, 244.4, 139, 247, 144.6, 252.6, 150.4, 258, 152.6, 266, 152.5, 279, //
    152, 292, 151, 304, 153, 316, 64.2, 257,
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

/// Seen better from below than in the cut: the letters of the tongue's sides.
const Set<String> _roofFirst = {'janib_al_lisan', 'taraf_al_lisan_lam'};

/// The makharij whose tongue tip lies at rest, and so goes down with the jaw.
const Set<String> _tipAtRest = {'aqsal_lisan_qaf', 'aqsal_lisan_kaf', 'wasat_al_lisan', 'janib_al_lisan', 'adnal_halq', 'wasat_al_halq'};

/// The tongue's shape for [id]'s letters with the jaw [open] so far; for the
/// [heavy] ones, ص ض ط ظ, its back is raised as well and its middle lies low.
List<double> _tongueFor(String id, double open, {bool heavy = false}) {
  final pose = _tonguePoses[id];
  if (pose == null) return _jawTongue(_restTongue, open);
  final p = List<double>.of(pose);
  if (heavy) {
    const back = <double>[131, 247.4, 139, 240.4, 146.6, 243, 153.4, 245.6, 156.6, 260, 154.4, 279];
    p.setRange(14, 26, back);
    p[11] += 3.2;
    p[13] += 3.4;
  }
  if (_tipAtRest.contains(id)) {
    final phi = -_jawMax * open;
    // The end of the tip and the line on either side of it turn as one, so
    // the top stays smooth where the moving part meets the still one.
    final end = _tongueWeight(p[6]);
    for (final i in const [0, 2, 4, 8, 6, 32]) {
      final q = _turn(Offset(p[i], p[i + 1]), phi * (i >= 4 && i <= 8 ? end : _tongueWeight(p[i])));
      p[i] = q.dx;
      p[i + 1] = q.dy;
    }
  }
  return p;
}

Path _tongueLine(List<double> p) => Path()
  ..moveTo(p[0], p[1])
  ..cubicTo(p[2], p[3], p[4], p[5], p[6], p[7])
  ..cubicTo(p[8], p[9], p[10], p[11], p[12], p[13])
  ..cubicTo(p[14], p[15], p[16], p[17], p[18], p[19])
  ..cubicTo(p[20], p[21], p[22], p[23], p[24], p[25])
  ..cubicTo(p[26], p[27], p[28], p[29], p[30], p[31]);

/// How thick the tongue is under each joint of its top line, tip to root. It
/// is drawn as the slim band a learner knows as their tongue, not with all
/// the muscle that holds it to the jaw, so the lower teeth show beneath it.
const List<double> _tongueThick = [8.5, 12.5, 14.5, 15];

/// The points [f] of the way through the tongue, from its top line (0) to its
/// underside (1), from the tip's end back to the root.
List<Offset> _tongueJoints(List<double> p, double f) {
  final tip = Offset(p[0], p[1]);
  return [
    for (final (k, i) in const [6, 12, 18, 24].indexed)
      () {
        final at = Offset(p[i], p[i + 1]);
        var along = Offset(p[i + 2] - p[i - 2], p[i + 3] - p[i - 1]);
        along = along / math.max(along.distance, 0.001);
        // The tip thins towards its end.
        final thick = k == 0 ? math.min(_tongueThick[0], (at - tip).distance * 0.55) : _tongueThick[k];
        return at + Offset(-along.dy, along.dx) * (thick * f);
      }(),
    Offset(_lerp(p[30], 138, f), _lerp(p[31], 311, f)),
  ];
}

/// A smooth line through [points], added to [path], which stands at the first.
void _through(Path path, List<Offset> points, {Offset? before, Offset? after}) {
  for (var i = 0; i + 1 < points.length; i++) {
    final a = i > 0 ? points[i - 1] : (before ?? points[0]), b = points[i], c = points[i + 1];
    final d = i + 2 < points.length ? points[i + 2] : (after ?? c);
    final c1 = b + (c - a) / 6, c2 = c - (d - b) / 6;
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, c.dx, c.dy);
  }
}

/// The whole tongue: its top back to the root, then its underside forward to
/// the tip.
Path _tongueBody(List<double> p) {
  final under = _tongueJoints(p, 1).reversed.toList();
  final root = under.first, front = under.last, second = under[under.length - 2];
  final tip = Offset(p[0], p[1]);
  final path = _tongueLine(p)..cubicTo(p[30] - 2.6, p[31] + 3.2, root.dx + 5, root.dy + 4.6, root.dx, root.dy);
  _through(path, under, after: tip);
  final out = front + (front - second) * 0.16;
  return path
    ..cubicTo(out.dx, out.dy, p[32], p[33], tip.dx, tip.dy)
    ..close();
}

/// A line of muscle inside the tongue, [f] of the way through it.
Path _tongueGrain(List<double> p, double f) {
  final joints = _tongueJoints(p, f);
  // From inside the tip, where the lines run together.
  final points = [Offset.lerp(Offset(p[0], p[1]), joints.first, 0.3)!, ...joints];
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  _through(path, points);
  return path;
}

List<double> _lerpPose(List<double> a, List<double> b, double t) => [for (var i = 0; i < a.length; i++) a[i] + (b[i] - a[i]) * t];

/// The spot a letter is made at, lit by [amount]; [hit] is the moment of
/// touching, fading.
class _Spot {
  final Offset at;
  final MakhrajArea area;
  final Color colour;
  final double amount;
  final double hit;
  final bool withTeeth;
  const _Spot(this.at, this.area, this.colour, this.amount, this.hit, {this.withTeeth = false});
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

  static final Map<ui.PathMetric, Path> _paths = {};
  Path get path => _paths[route] ??= route.extractPath(0, route.length);

  /// Points along the route, one for each of its units, measured once.
  static final Map<ui.PathMetric, List<Offset>> _points = {};

  /// The place [d] along the route.
  Offset at(double d) {
    final points = _points[route] ??= [for (var i = 0; i <= route.length.ceil(); i++) route.getTangentForOffset(math.min(i.toDouble(), route.length))!.position];
    final i = d.clamp(0.0, points.length - 1.001);
    return Offset.lerp(points[i.floor()], points[i.floor() + 1], i - i.floorToDouble())!;
  }
}

/// Words on the drawing, [size] screen pixels high whatever the zoom.
class _Text {
  final String text;
  final Offset at;
  final double size;
  final double opacity;
  final Color colour;
  const _Text(this.text, this.at, this.size, this.opacity, this.colour);
}

/// The name of the spot, or of what is happening, under the close-up.
class _Label {
  final String text;
  final Color colour;
  final double opacity;
  const _Label(this.text, this.colour, this.opacity);
}

/// Everything that changes from frame to frame.
class _Frame {
  final Map<MakhrajArea, double> lit = {};
  final Map<MakhrajArea, double> glow = {};
  bool lowerLipOnly = false;

  /// The tongue's shape, moved [tongueDy] by a qalqalah's bounce.
  List<double>? shape;
  double tongueDy = 0;

  // As in [_Stance].
  double jaw = 0;
  double lipClose = 0;
  double lipPart = 0;
  double lowerLipUp = 0;
  double round = 0;
  double velum = 0;
  double folds = 0.1;
  double squeeze = 0;
  final Map<_Part, double> touched = {};
  Color? touchColour;
  final List<_Spot> spots = [];
  final List<_Ring> rings = [];
  final List<_Flow> flows = [];
  final List<_Text> texts = [];
  _Inset? inset;
  _Label? label;

  /// The label going as [label] comes, in a word scene.
  _Label? fading;

  _Stance get stance {
    var tongue = shape ?? _jawTongue(_restTongue, jaw);
    if (tongueDy != 0) {
      // The root stays where it is held.
      tongue = [for (var i = 0; i < tongue.length; i++) i.isOdd && i < 26 || i == 33 ? tongue[i] + tongueDy : tongue[i]];
    }
    return _Stance(
      tongue: tongue,
      jaw: jaw,
      lipClose: lipClose,
      lipPart: lipPart,
      lowerLipUp: lowerLipUp,
      round: round,
      velum: velum,
      folds: folds,
      squeeze: squeeze,
    );
  }
}

double _seg(double t, double start, double dur) => ((t - start) / dur).clamp(0.0, 1.0);
double _eOut(double x) => Curves.easeOutCubic.transform(x.clamp(0.0, 1.0));
double _eIO(double x) => Curves.easeInOutCubic.transform(x.clamp(0.0, 1.0));
double _frac(double x) => x - x.floorToDouble();
double _lerp(double a, double b, double t) => a + (b - a) * t;

// ── a word, sound by sound ──────────────────────────────────────────────────

/// Where everything is once a sound of a word has been reached.
class _Target {
  final List<double> tongue;
  final double jaw;
  final double lipClose;
  final double lowerLipUp;
  final double round;
  final double lipPart;
  final double velum;
  final double folds;
  final double squeeze;
  final MakhrajArea? area;
  final double lit;
  final _Part? part;

  /// The spot that lights, with a ring as it is reached when [ring].
  final Offset? point;
  final bool ring;
  final String? label;

  /// What the close-up shows, and where.
  final _InsetKind view;
  final Offset viewAt;
  final String id;

  /// The air: out through the mouth, through the narrow gap of ص ز س, and
  /// through the nose.
  final double sound;
  final double whistle;
  final double nasal;

  const _Target({
    this.tongue = _restTongue,
    this.jaw = 0,
    this.lipClose = 0,
    this.lowerLipUp = 0,
    this.round = 0,
    this.lipPart = 0,
    this.velum = 0,
    this.folds = 0.1,
    this.squeeze = 0,
    this.area,
    this.lit = 0,
    this.part,
    this.point,
    this.ring = false,
    this.label,
    this.view = _InsetKind.lips,
    this.viewAt = MakhrajHeadPainter._lipsPoint,
    this.id = '',
    this.sound = 0,
    this.whistle = 0,
    this.nasal = 0,
  });
}

enum _PhaseKind { rest, consonant, vowel }

class _Phase {
  /// The sound in the word, or -1 between sounds.
  final int sound;
  final _PhaseKind kind;
  final double start;
  final double dur;
  final _Target target;
  const _Phase(this.sound, this.kind, this.start, this.dur, this.target);
}

/// A word's sounds laid out in time: each letter is reached and held, then
/// its vowel opens the mouth for as many counts as it has; a break rests the
/// mouth; at the end the mouth rests a little longer, and the word begins
/// again.
class WordTimeline {
  /// Seconds to move from one sound to the next.
  static const double approach = 0.24;

  /// Seconds of a qalqalah's bounce, at the end of its letter.
  static const double bounce = 0.32;

  /// Seconds a count of madd is held.
  static const double count = 0.36;

  /// How soon a sound recorded at a moment is reached: the mouth is on its way
  /// before the letter is heard.
  static const double _lead = 0.08;

  final List<Sound> sounds;
  final List<_Phase> _phases = [];
  late final double total;

  /// Seconds this one moves in, and whether it begins again at its end.
  final double _reach;
  final bool _repeats;

  /// [sounds] at the [times] they are said in a recording. A sound that is not
  /// heard there (an alif joined to the word before, a last vowel dropped in
  /// stopping) is passed over.
  WordTimeline.following(this.sounds, List<SoundTime> times)
      : _reach = 0.16,
        _repeats = false {
    void add(int sound, _PhaseKind kind, double at, _Target target) {
      final start = _phases.isEmpty ? 0.0 : math.max(_phases.last.start + 0.02, at - _lead);
      if (_phases.isNotEmpty) {
        final p = _phases.removeLast();
        _phases.add(_Phase(p.sound, p.kind, p.start, start - p.start, p.target));
      }
      _phases.add(_Phase(sound, kind, start, 1, target));
    }

    add(-1, _PhaseKind.rest, 0, const _Target());
    double? silentFrom;
    for (final (k, time) in _paired(sounds, times)) {
      if (silentFrom != null && time.at - silentFrom > 0.2) add(-1, _PhaseKind.rest, silentFrom + _lead, const _Target());
      final s = sounds[k], vowelAt = time.vowelAt;
      add(k, _PhaseKind.consonant, time.at, _consonantTarget(s));
      if (s.vowel != null && vowelAt != null) add(k, _PhaseKind.vowel, vowelAt, _vowelTarget(s));
      silentFrom = time.end;
    }
    if (silentFrom != null) add(-1, _PhaseKind.rest, silentFrom + _lead, const _Target());
    total = _phases.last.start + 1;
  }

  /// Each sound with the time it was said at: the longest run of letters the
  /// two have in common, in order.
  static List<(int, SoundTime)> _paired(List<Sound> sounds, List<SoundTime> times) {
    final n = sounds.length, m = times.length;
    final best = [for (var i = 0; i <= n; i++) List.filled(m + 1, 0)];
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        best[i][j] = sounds[i].letter == times[j].letter
            ? best[i + 1][j + 1] + 1
            : math.max(best[i + 1][j], best[i][j + 1]);
      }
    }
    final out = <(int, SoundTime)>[];
    var i = 0, j = 0;
    while (i < n && j < m) {
      if (sounds[i].letter == times[j].letter) {
        out.add((i++, times[j++]));
      } else if (best[i + 1][j] >= best[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }
    return out;
  }

  /// The sounds a recording was found to say, for tests.
  @visibleForTesting
  static List<int> heardIn(List<Sound> sounds, List<SoundTime> times) => [for (final (k, _) in _paired(sounds, times)) k];

  WordTimeline(this.sounds)
      : _reach = approach,
        _repeats = true {
    var t = 0.0;
    void add(int sound, _PhaseKind kind, double dur, _Target target) {
      _phases.add(_Phase(sound, kind, t, dur, target));
      t += dur;
    }

    add(-1, _PhaseKind.rest, 0.4, const _Target());
    for (var k = 0; k < sounds.length; k++) {
      final s = sounds[k];
      final hold = 0.6 +
          (s.doubled ? 0.3 : 0) +
          (s.nasal == Nasal.ghunnah ? 0.55 : s.nasal == Nasal.ikhfa ? 0.45 : 0) +
          (s.qalqalah ? bounce : 0);
      add(k, _PhaseKind.consonant, hold, _consonantTarget(s));
      if (s.vowel != null) {
        add(k, _PhaseKind.vowel, s.beats > 1 ? count * s.beats + 0.16 : 0.45, _vowelTarget(s));
      }
      if (s.gapAfter == 2) add(-1, _PhaseKind.rest, 0.5, const _Target());
    }
    add(-1, _PhaseKind.rest, 1.1, const _Target());
    total = t;
  }

  double wrap(double t) => t <= 0
      ? 0
      : _repeats
          ? t % total
          : math.min(t, total);

  int phaseAt(double local) {
    for (var i = _phases.length - 1; i >= 0; i--) {
      if (local >= _phases[i].start) return i;
    }
    return 0;
  }

  /// The sound being said at [t], or -1 between sounds.
  int soundAt(double t) => _phases[phaseAt(wrap(t))].sound;

  /// A moment at which sound [k]'s letter has been reached, to stop on.
  double holdTime(int k) {
    for (final p in _phases) {
      if (p.sound == k && p.kind == _PhaseKind.consonant) return p.start + math.min(approach + 0.08, p.dur * 0.6);
    }
    return 0;
  }

  /// How open the mouth is while each makhraj's letter is made.
  static const Map<String, double> _jawFor = {
    'aqsal_halq': 0.3,
    'wasat_al_halq': 0.4,
    'adnal_halq': 0.3,
    'aqsal_lisan_qaf': 0.22,
    'aqsal_lisan_kaf': 0.2,
    'wasat_al_lisan': 0.14,
    'janib_al_lisan': 0.14,
    'taraf_al_lisan_lam': 0.12,
    'taraf_al_lisan_noon': 0.1,
    'taraf_al_lisan_reh': 0.12,
    'taraf_al_lisan_tdt': 0.1,
    'taraf_al_lisan_szs': 0.04,
    'taraf_al_lisan_thdhz': 0.14,
  };

  /// Letters said with breath running through them.
  static const String _breathy = 'هحخثشف';

  /// Letters said without the voice (hams), the vocal folds apart.
  static const String _whispered = 'فحثهشخصسكت';

  /// The letters of itbaq: the back of the tongue raised towards the palate.
  static const String _heavy = 'صضطظ';

  static double _foldsFor(String letter) => letter == 'ء' ? 1 : _whispered.contains(letter) ? 0.1 : 0.82;

  static _Target _consonantTarget(Sound s) {
    final m = makharij[s.makhraj]!;
    final nasal = s.nasal == Nasal.none ? 0.0 : 1.0;
    if (s.nasal == Nasal.ikhfa) {
      // The tongue goes most of the way to the next letter's place, without
      // closing; the noon's sound is held in the nose.
      final pose = _tongueFor(s.hiddenIn ?? 'taraf_al_lisan_noon', 0.2);
      final near = makharij[s.hiddenIn]?.point;
      return _Target(
        tongue: _lerpPose(_jawTongue(_restTongue, 0.2), pose, 0.62),
        jaw: 0.2,
        lipPart: 1,
        lowerLipUp: s.hiddenIn == 'batn_ush_shafah' ? 0.55 : 0,
        folds: 0.82,
        area: MakhrajArea.khayshum,
        lit: 0.85,
        label: 'Hidden in the nose, not touching',
        view: _InsetKind.zoom,
        viewAt: near ?? MakhrajHeadPainter._noonPoint,
        nasal: 1,
      );
    }
    final folds = _foldsFor(s.letter);
    if (m.id == 'ash_shafatain') {
      const lips = MakhrajHeadPainter._lipsPoint;
      if (s.letter == 'و') {
        return _Target(
          tongue: _jawTongue(_lerpPose(_restTongue, _tonguePoses['aqsal_lisan_qaf']!, 0.35), 0.15),
          jaw: 0.15,
          round: 1,
          velum: nasal > 0 ? 0 : 1,
          folds: folds,
          area: MakhrajArea.shafatain,
          lit: 0.9,
          point: const Offset(52.6, 251.6),
          ring: true,
          label: 'Both lips, rounded',
          nasal: nasal,
          sound: 0.4,
        );
      }
      return _Target(
        lipClose: 1,
        velum: s.letter == 'م' || nasal > 0 ? 0 : 1,
        folds: folds,
        area: MakhrajArea.shafatain,
        lit: 0.95,
        point: lips,
        ring: true,
        label: s.nasal == Nasal.ghunnah ? 'Lips closed, sound in the nose' : 'Both lips closed',
        nasal: nasal,
      );
    }
    if (m.id == 'batn_ush_shafah') {
      return _Target(
        tongue: _jawTongue(_restTongue, 0.06),
        jaw: 0.06,
        lipPart: 1,
        lowerLipUp: 1,
        velum: 1,
        folds: folds,
        area: MakhrajArea.shafatain,
        lit: 0.6,
        part: _Part.upperTooth,
        point: m.point,
        ring: true,
        label: m.part,
        view: _InsetKind.zoom,
        viewAt: m.point!,
        id: m.id,
        sound: 0.3,
      );
    }
    final jaw = _jawFor[m.id] ?? 0.15;
    return _Target(
      tongue: _tongueFor(m.id, jaw, heavy: _heavy.contains(s.letter)),
      jaw: jaw,
      lipPart: 1,
      velum: s.letter == 'ن' || nasal > 0 ? 0 : 1,
      folds: folds,
      squeeze: m.id == 'wasat_al_halq' ? 1 : 0,
      area: m.area,
      // The whole tongue lit as brightly as the spot would hide the spot.
      lit: m.area == MakhrajArea.lisaan ? 0.14 : 0.85,
      part: _touches[m.id],
      point: m.point,
      ring: true,
      label: m.part,
      view: _roofFirst.contains(m.id) ? _InsetKind.roof : _InsetKind.zoom,
      viewAt: m.point ?? MakhrajHeadPainter._lipsPoint,
      id: m.id,
      whistle: m.id == 'taraf_al_lisan_szs' ? 1 : 0,
      sound: _breathy.contains(s.letter) ? 0.3 : 0,
      nasal: nasal,
    );
  }

  static _Target _vowelTarget(Sound s) {
    final long = s.beats > 1;
    final counts = long ? ', ${s.beats} counts' : '';
    return switch (s.vowel!) {
      // Zabar opens the mouth wide; the tongue lies low.
      Vowel.a => _Target(
          tongue: _jawTongue(_restTongue, long ? 1.0 : 0.85),
          jaw: long ? 1.0 : 0.85,
          area: MakhrajArea.jawf,
          lit: 0.85,
          label: '${long ? 'Madd' : 'Zabar'}: mouth open$counts',
          lipPart: 1,
          velum: 1,
          folds: 0.82,
          sound: 1,
        ),
      // Zer: the jaw half open, the middle of the tongue raised.
      Vowel.i => _Target(
          tongue: _jawTongue(_lerpPose(_restTongue, _tonguePoses['wasat_al_lisan']!, 0.45), 0.42),
          jaw: 0.42,
          area: MakhrajArea.jawf,
          lit: 0.85,
          label: '${long ? 'Madd' : 'Zer'}: jaw half open$counts',
          lipPart: 1,
          velum: 1,
          folds: 0.82,
          sound: 1,
        ),
      // Pesh: the lips round and push forward, the back of the tongue raised.
      Vowel.u => _Target(
          tongue: _jawTongue(_lerpPose(_restTongue, _tonguePoses['aqsal_lisan_qaf']!, 0.45), 0.36),
          jaw: 0.36,
          round: 1,
          area: MakhrajArea.jawf,
          lit: 0.85,
          label: '${long ? 'Madd' : 'Pesh'}: lips round$counts',
          lipPart: 1,
          velum: 1,
          folds: 0.82,
          sound: 1,
        ),
    };
  }
}
