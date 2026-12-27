import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../models/coach.dart';
import '../../../../services/coach_service.dart';
import '../../../../services/service_locator.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../shared/ui/mushaf_text.dart';
import '../../../../shared/ui/photo.dart';
import '../../../../shared/widgets/loading/shimmer_placeholder.dart';
import '../../../../shared/widgets/states/error_state_widget.dart';
import '../../../../shared/widgets/voice_wave.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import 'coach_parts.dart';

/// Reciting after the Qari, as a teacher has a class do it: he says a part, its
/// words taking ink as they are heard, and then he waits while the learner says
/// it. Nothing is recorded or judged here. He can also simply be listened to.
class FollowScreen extends StatefulWidget {
  final String qariId;
  final int surah;

  /// Tests bring their own.
  final CoachService? service;
  final ClipPlayer? player;
  const FollowScreen({super.key, this.qariId = 'alafasy', this.surah = 1, this.service, this.player});

  @override
  State<FollowScreen> createState() => _FollowScreenState();
}

/// Words to recite, their recording, and how loud it is.
typedef _Part = (RecitedPart words, Uint8List? clip, VoiceShape shape);

class _FollowScreenState extends State<FollowScreen> {
  late final CoachService _service = widget.service ?? Services.coach;
  late final ClipPlayer _player = widget.player ?? ClipPlayer();

  late int _surah = widget.surah;
  _Part? _shown;
  Future<_Part>? _coming;
  String? _failure;
  bool _playing = false;
  bool _slow = false;

  /// Whether he waits after each part, and whether he is waiting now.
  bool _waits = true;
  Completer<void>? _yourTurn;

  /// Counts what was asked for, so that an answer that comes late is let go.
  int _turn = 0;

  /// How many of the part's words have been begun; all of them at rest.
  final ValueNotifier<int> _begun = ValueNotifier(_all);
  static const _all = 1000;

  /// How much of the recording has been heard, or of the learner's time is over.
  final ValueNotifier<double> _done = ValueNotifier(0);
  static const _tick = Duration(milliseconds: 40);
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _open(1, 0);
  }

  @override
  void dispose() {
    _hush();
    _player.dispose();
    _begun.dispose();
    _done.dispose();
    super.dispose();
  }

  Future<_Part> _fetch(int ayah, int first) async {
    // FLOW-RATTIL P1 [Frontend]: Ayah ka ek hissa, us ki awaz, aur har lafz ka waqt mangna.
    //   Agla: P2, rattil.py
    final part = await _service.part(widget.qariId, _surah, ayah, first: first);
    final clip = await _service.qari(widget.qariId, _surah, ayah, first, count: part.words.length);
    return (part, clip, VoiceShape.of(clip));
  }

  /// Ends what is heard or waited for.
  Future<void> _hush() async {
    _clock?.cancel();
    _endYourTurn();
    await _player.stop();
  }

  void _endYourTurn() {
    final yours = _yourTurn;
    _yourTurn = null;
    if (yours != null && !yours.isCompleted) yours.complete();
  }

  /// Shows a part and plays it; then the one after it, until the surah ends.
  Future<void> _open(int ayah, int first, {Future<_Part>? ready}) async {
    final turn = ++_turn;
    await _hush();
    if (!mounted || turn != _turn) return;
    setState(() {
      _failure = null;
      if (ready == null) _shown = null;
      _playing = true;
    });
    final _Part got;
    try {
      got = await (ready ?? _fetch(ayah, first));
    } on AppException catch (e) {
      if (mounted && turn == _turn) _fail(e.message);
      return;
    } catch (_) {
      if (mounted && turn == _turn) _fail('The recitation could not be loaded. Try again in a moment.');
      return;
    }
    if (!mounted || turn != _turn) return;
    setState(() => _shown = got);
    await _play(turn);
  }

  void _fail(String message) {
    _clock?.cancel();
    setState(() {
      _failure = message;
      _playing = false;
    });
  }

  Future<void> _play(int turn) async {
    final (part, clip, shape) = _shown!;
    final after = _after(part);
    _coming = null;
    if (after != null) {
      // Got ready while this one is heard, so that he goes on without a wait.
      _coming = _fetch(after.$1, after.$2)..ignore();
    }
    if (clip == null) return _fail('The recitation could not be loaded. Check your connection.');
    setState(() => _playing = true);
    _done.value = 0;
    _begun.value = part.sounds.isEmpty ? _all : 0;
    _clock?.cancel();
    _clock = Timer.periodic(_tick, (_) => _light(part, shape));
    try {
      await _player.play(clip, rate: _slow ? 0.6 : 1);
    } catch (_) {
      if (mounted && turn == _turn) _fail('This phone could not play the recitation.');
      return;
    }
    if (!mounted || turn != _turn) return;
    _clock?.cancel();
    _begun.value = _all;
    if (_waits) {
      await _wait(shape.seconds / (_slow ? 0.6 : 1));
      if (!mounted || turn != _turn) return;
    }
    if (after != null) {
      await _open(after.$1, after.$2, ready: _coming);
    } else {
      setState(() => _playing = false);
      _done.value = 0;
    }
  }

  void _light(RecitedPart part, VoiceShape shape) {
    // FLOW-RATTIL P3 [Frontend]: Jis lafz tak Qari pohancha wahan tak siyahi bharti hai: parha hua
    //   gehra, baqi halka.
    //   Agla: P4
    final at = _player.position;
    if (at == null) return;
    var begun = 0;
    for (final s in part.sounds) {
      if (s.at > at) break;
      begun = s.word + 1;
    }
    if (part.sounds.isNotEmpty) _begun.value = begun;
    if (shape.seconds > 0) _done.value = (at / shape.seconds).clamp(0, 1);
  }

  /// The learner's time to say what he said in [seconds]: a little more than he took.
  Future<void> _wait(double seconds) {
    // FLOW-RATTIL P4 [Frontend]: Ab user ki baari: Qari utni der ruka rehta hai. Kuch record nahi hota.
    final yours = Completer<void>();
    final given = math.max(2.0, seconds * 1.2 + 0.8);
    HapticFeedback.selectionClick();
    setState(() => _yourTurn = yours);
    _done.value = 0;
    _clock = Timer.periodic(_tick, (clock) {
      _done.value = math.min(1, clock.tick * _tick.inMilliseconds / 1000 / given);
      if (_done.value == 1) _said();
    });
    return yours.future;
  }

  void _said() {
    _clock?.cancel();
    setState(_endYourTurn);
  }

  (int, int)? _after(RecitedPart p) => p.next != null
      ? (p.ayah, p.next!)
      : p.ayah < p.ayahCount
      ? (p.ayah + 1, 0)
      : null;

  void _stopOrPlay() {
    final turn = ++_turn;
    if (_playing) {
      _hush();
      _begun.value = _all;
      _done.value = 0;
      setState(() => _playing = false);
    } else if (_shown != null) {
      _play(turn);
    }
  }

  void _setSlow() {
    setState(() => _slow = !_slow);
    // Said again from the part's beginning at the new pace.
    if (_playing && _shown != null && _yourTurn == null) {
      _player.stop();
      _play(++_turn);
    }
  }

  static const _surahs = [1, 112, 113, 114, 108, 103, 105, 106, 107, 110, 95, 97];

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final part = _shown?.$1;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Recite after the Qari')),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 4, AppSpacing.screenPadding, 8),
            child: Row(
              children: [
                for (final n in {..._surahs, _surah})
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(surahName(n)),
                      showCheckmark: false,
                      selected: n == _surah,
                      onSelected: (_) {
                        _surah = n;
                        _open(1, 0);
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _failure != null
                ? ErrorStateWidget(
                    title: 'The recitation stopped',
                    message: _failure!,
                    onRetry: () => _open(part?.ayah ?? 1, part?.first ?? 0),
                  )
                : part == null
                ? const ShimmerWords()
                : LayoutBuilder(
                    builder: (context, page) => SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: page.maxHeight, minWidth: page.maxWidth),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('Ayah ${part.ayah} of ${part.ayahCount}', style: textTheme.bodyMedium),
                            const SizedBox(height: AppSpacing.sm),
                            _Words(words: part.words, begun: _begun),
                            const SizedBox(height: AppSpacing.lg),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
          CoachDock(children: [if (_failure == null) ..._voice(textTheme), _buttons(part)]),
        ],
      ),
    );
  }

  /// Whose turn it is, the voice, and whether he waits.
  List<Widget> _voice(TextTheme textTheme) {
    final yours = _yourTurn != null;
    final photo = AppPhotos.reciters[widget.qariId];
    return [
      SizedBox(
        height: 48,
        child: Row(
          children: [
            if (yours)
              Icon(Icons.person_rounded, size: 32, color: AppColors.goldInk)
            else if (photo != null)
              ClipOval(child: SizedBox.square(dimension: 32, child: AppPhoto(photo, alignment: Alignment.topCenter))),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: Semantics(
                liveRegion: true,
                child: Text(
                  yours ? 'Your turn' : 'The Qari',
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(color: yours ? AppColors.goldInk : AppColors.textPrimary),
                ),
              ),
            ),
            if (yours)
              Flexible(
                flex: 2,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: TextButton(onPressed: _said, style: ActionStyles.quiet, child: const Text('I have said it')),
                ),
              ),
          ],
        ),
      ),
      VoiceWave(
        shape: _shown?.$3 ?? VoiceShape.of(null),
        done: _done,
        colour: yours ? AppColors.gold : AppColors.primary,
      ),
      const SizedBox(height: 12),
      SizedBox(
        width: double.infinity,
        child: SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: true, label: Text('He waits for me')),
            ButtonSegment(value: false, label: Text('Only listen')),
          ],
          selected: {_waits},
          onSelectionChanged: (to) {
            setState(() => _waits = to.first);
            if (_yourTurn != null) _said();
          },
        ),
      ),
      const SizedBox(height: 10),
    ];
  }

  Widget _buttons(RecitedPart? part) => Row(
    children: [
      IconButton(
        tooltip: 'Previous ayah',
        onPressed: part == null || part.ayah == 1 && part.first == 0
            ? null
            : () => _open(part.first > 0 ? part.ayah : part.ayah - 1, 0),
        icon: const Icon(Icons.skip_previous_rounded),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: FilledButton.icon(
          onPressed: part == null ? null : _stopOrPlay,
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          icon: Icon(_playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
          label: Text(_playing ? 'Stop' : 'Play'),
        ),
      ),
      const SizedBox(width: 8),
      IconButton(
        tooltip: 'Next ayah',
        onPressed: part == null || part.ayah == part.ayahCount ? null : () => _open(part.ayah + 1, 0),
        icon: const Icon(Icons.skip_next_rounded),
      ),
      IconButton(
        tooltip: _slow ? 'Normal speed' : 'Slower',
        isSelected: _slow,
        onPressed: _setSlow,
        icon: Icon(Icons.slow_motion_video_rounded, color: _slow ? AppColors.goldInk : AppColors.textSecondary),
      ),
    ],
  );
}

/// The part's words: those heard in ink, the one being said lit, the rest pale.
class _Words extends StatelessWidget {
  final List<String> words;
  final ValueNotifier<int> begun;
  const _Words({required this.words, required this.begun});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: words.join(' '),
      excludeSemantics: true,
      child: ValueListenableBuilder<int>(
        valueListenable: begun,
        builder: (context, begun, _) => Wrap(
          textDirection: TextDirection.rtl,
          alignment: WrapAlignment.center,
          spacing: 4,
          children: [
            for (final (i, w) in words.indexed)
              Container(
                // The letters that hang below the line stay inside the light.
                padding: const EdgeInsets.fromLTRB(7, 0, 7, 10),
                decoration: BoxDecoration(
                  color: i == begun - 1 ? AppColors.goldWash : Colors.transparent,
                  borderRadius: AppRadii.smRadius,
                ),
                child: Text(
                  mushaf(w),
                  textDirection: TextDirection.rtl,
                  style: AppTypography.quran(
                    fontSize: 34,
                    height: 1.9,
                    color: i == begun - 1
                        ? AppColors.goldInk
                        : i < begun
                        ? AppColors.textPrimary
                        : AppColors.verseResting.withValues(alpha: 0.55),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
