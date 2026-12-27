import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../data/letter_facts.dart';
import '../../../../models/sound_time.dart';
import '../../../../routes/route_names.dart';
import '../../../../shared/ui/action_styles.dart';
import '../../../../shared/widgets/makhraj/makhraj_head.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../../qaida/data/qaida_content.dart';
import '../../../qaida/data/qaida_service.dart';
import 'coach_parts.dart';

/// Two letters that are easily said alike, side by side: the mouth for each, what
/// tells them apart, the Qari saying either, and a check of the learner's own.
class LetterPairScreen extends StatefulWidget {
  final String first;
  final String second;

  /// Tests bring their own.
  final QaidaService? qaida;
  final QaidaContent? content;
  final VoiceTake? mic;
  final ClipPlayer? player;
  const LetterPairScreen({
    super.key,
    this.first = 'ص',
    this.second = 'س',
    this.qaida,
    this.content,
    this.mic,
    this.player,
  });

  @override
  State<LetterPairScreen> createState() => _LetterPairScreenState();
}

class _LetterPairScreenState extends State<LetterPairScreen> {
  late final QaidaService _qaida = widget.qaida ?? QaidaService.instance;
  late final VoiceTake _mic = widget.mic ?? VoiceTake();
  late final ClipPlayer _player = widget.player ?? ClipPlayer();

  late List<String> _pair = [widget.first, widget.second];
  QaidaContent? _content;

  /// Which of the two was tapped last: the one heard, and the one to say.
  int _chosen = 0;
  bool _playing = false;

  /// Which hearing is the last one asked for.
  int _hearing = 0;
  bool _opening = false;
  Map<int, List<SoundTime>> _times = {};

  TakePhase _phase = TakePhase.idle;
  String? _line;
  LineTone _tone = LineTone.plain;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _mic.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final content = widget.content ?? await QaidaContent.load();
    if (!_qaida.audioKnown) await _qaida.refreshAudio();
    if (mounted) setState(() => _content = content);
  }

  /// The letter with zabar, zer and pesh; the Qaida writes a hamza's on an alif.
  QaidaItem? _item(String letter) {
    final id = 'harakaat-${letter == 'ء' ? 'alif' : letterIds[letter]}';
    return _content?.lesson('harakaat')?.items.where((i) => i.id == id).firstOrNull;
  }

  void _choosePair(String a, String b) {
    _hearing++;
    _player.stop();
    setState(() {
      _pair = [a, b];
      _chosen = 0;
      _times = {};
      _playing = false;
      _line = null;
    });
  }

  Future<void> _hear(int side) async {
    if (_opening || _phase != TakePhase.idle) return;
    final hearing = ++_hearing;
    await _player.stop();
    if (!mounted || hearing != _hearing) return;
    final item = _item(_pair[side]);
    setState(() {
      _chosen = side;
      _playing = item != null;
      _line = null;
    });
    if (item == null) return;
    final (clip, times) = await (_qaida.clip(item), _qaida.times(item)).wait;
    if (!mounted || hearing != _hearing) return;
    if (clip == null) {
      return setState(() {
        _playing = false;
        _line = "The Qari's recording could not be loaded.";
        _tone = LineTone.plain;
      });
    }
    setState(() => _times = {..._times, side: times});
    try {
      await _player.play(clip);
    } catch (_) {
      // The drawings can still be compared.
    }
    if (mounted && hearing == _hearing) setState(() => _playing = false);
  }

  Future<void> _tapMic() async {
    if (_phase == TakePhase.recording) return _send();
    if (_opening || _phase != TakePhase.idle) return;
    _opening = true;
    _hearing++;                                      // nothing still on its way is played into the take
    final bool started;
    try {
      await _player.stop();
      started = await _mic.start(limit: const Duration(seconds: 10), onLimit: _send);
    } catch (_) {
      return _say('The microphone could not be opened. Try again.');
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    if (!started) return _say('Allow the microphone for this app, then tap again.');
    HapticFeedback.selectionClick();
    setState(() {
      _line = null;
      _playing = false;
      _phase = TakePhase.recording;
    });
  }

  void _say(String line, [LineTone tone = LineTone.plain]) {
    if (!mounted) return;
    setState(() {
      _playing = false;
      _line = line;
      _tone = tone;
      _phase = TakePhase.idle;
    });
  }

  Future<void> _send() async {
    if (_phase != TakePhase.recording) return;
    setState(() => _phase = TakePhase.checking);
    final pcm = await _mic.stop();
    if (pcm.length < VoiceTake.sampleRate) return _say('That was too short to hear. Say all three, then tap when done.');
    final letter = _pair[_chosen];
    try {
      final c = await _qaida.compare(_item(letter)!, pcm);
      if (c.passed) {
        HapticFeedback.lightImpact();
        _say('That was $letter.', LineTone.good);
      } else {
        _say(c.message ?? 'I could not tell for sure. Say it once more, clearly.', c.compared ? LineTone.again : LineTone.plain);
      }
    } on AppException catch (e) {
      _say(e.message);
    } catch (_) {
      _say(couldNotCheck);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final item = _item(_pair[_chosen]);
    final canSay = item != null && _qaida.hasAudio(item);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Two letters')),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(top: 8, bottom: AppSpacing.lg),
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
                  child: Row(
                    children: [
                      for (final (a, b) in similarLetters)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text('$a  $b', textDirection: TextDirection.rtl, style: AppTypography.arabicWord(fontSize: 19)),
                            tooltip: '${letterNames[a]} and ${letterNames[b]}',
                            showCheckmark: false,
                            selected: _pair[0] == a && _pair[1] == b,
                            onSelected: _phase == TakePhase.idle ? (_) => _choosePair(a, b) : null,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
                  child: TickerMode(
                    enabled: _phase != TakePhase.recording,
                    child: LetterPairView(
                      pair: _pair,
                      chosen: _chosen,
                      playing: _playing,
                      times: _times,
                      position: () => _player.position,
                      onTap: _hear,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
                  child: _Contrasts(pair: _pair),
                ),
                const SizedBox(height: AppSpacing.md),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenPadding),
                  child: Wrap(
                    // Each under its own letter.
                    textDirection: TextDirection.rtl,
                    alignment: WrapAlignment.spaceEvenly,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final l in _pair)
                        TextButton(
                          onPressed: _phase == TakePhase.idle
                              ? () {
                                  _player.stop();
                                  context.push(RoutePaths.letterStepsPath(l));
                                }
                              : null,
                          style: ActionStyles.listen,
                          child: Text('Practise $l in steps'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_content != null)
            CoachDock(
              children: [
                if (_line != null) ...[CoachLine(_line!, tone: _tone), const SizedBox(height: 10)],
                if (canSay)
                  TakeButton(phase: _phase, idleLabel: 'Say  \u2067${item.text}\u2069', onTap: _tapMic)
                else
                  Text('Checking is not available right now.', style: textTheme.bodySmall),
              ],
            ),
        ],
      ),
    );
  }
}

/// The two drawings. Tapping one plays its letter where [onTap] is given, and
/// only that one moves while it is heard.
class LetterPairView extends StatelessWidget {
  final List<String> pair;
  final int? chosen;
  final bool playing;
  final Map<int, List<SoundTime>> times;
  final double? Function()? position;
  final ValueChanged<int>? onTap;
  const LetterPairView({
    super.key,
    required this.pair,
    this.chosen,
    this.playing = false,
    this.times = const {},
    this.position,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      // As Arabic is read: the first letter on the right.
      textDirection: TextDirection.rtl,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, letter) in pair.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: _side(context, i, letter)),
        ],
      ],
    );
  }

  Widget _side(BuildContext context, int i, String letter) {
    final textTheme = Theme.of(context).textTheme;
    final on = chosen == i;
    final tap = onTap;
    final carrier = letter == 'ء' ? 'أ' : letter;
    return Semantics(
      button: tap != null,
      selected: tap != null && on,
      label: '${letterNames[letter]}${tap == null ? '' : ', hear the Qari'}',
      child: Material(
        color: AppColors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdRadius,
          side: BorderSide(color: on ? AppColors.primary : AppColors.border, width: on ? 1.6 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: tap == null ? null : () => tap(i),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
            child: Column(
              children: [
                ExcludeSemantics(child: Text(letter, style: AppTypography.quran(fontSize: 34, height: 1.8))),
                TickerMode(
                  enabled: TickerMode.valuesOf(context).enabled && (!playing || on),
                  child: MakhrajHead(
                    scene: MakhrajScene.word,
                    word: '$carrier\u064E  ${carrier == 'أ' ? 'إ' : carrier}\u0650  $carrier\u064F',
                    sounds: false,
                    voice: on && position != null ? HeadVoice(times: times[i] ?? const [], position: position!) : null,
                  ),
                ),
                const SizedBox(height: 6),
                ExcludeSemantics(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (tap != null) ...[
                        Icon(on && playing ? Icons.graphic_eq_rounded : Icons.volume_up_outlined,
                            size: 18, color: on ? AppColors.primary : AppColors.textSecondary),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          letterNames[letter] ?? '',
                          style: textTheme.labelLarge?.copyWith(color: on ? AppColors.primary : AppColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What tells the two apart, one thing to a row, each under its own letter.
class _Contrasts extends StatelessWidget {
  final List<String> pair;
  const _Contrasts({required this.pair});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final small = textTheme.labelMedium?.copyWith(color: AppColors.textSecondary);
    final body = textTheme.bodyMedium?.copyWith(height: 1.4);
    return Column(
      children: [
        for (final c in contrastOf(pair[0], pair[1]))
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
            child: Column(
              children: [
                Text(c.same ? '${c.about}: the same' : c.about, style: small),
                const SizedBox(height: 4),
                if (c.same)
                  Text(c.first, textAlign: TextAlign.center, style: body)
                else
                  Row(
                    textDirection: TextDirection.rtl,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: Text(c.first, textAlign: TextAlign.center, style: body)),
                      const SizedBox(width: 16),
                      Expanded(child: Text(c.second, textAlign: TextAlign.center, style: body)),
                    ],
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
