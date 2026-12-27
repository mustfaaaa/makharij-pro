import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/audio/voice_take.dart';
import '../../../../core/errors/app_exception.dart';
import '../../../../data/makharij.dart';
import '../../../../dummy/dummy_surahs.dart';
import '../../../../routes/route_names.dart';
import '../../../../shared/ui/geometric_pattern.dart';
import '../../../../shared/ui/smooth_size.dart';
import '../../../../shared/widgets/feedback/app_snackbar.dart';
import '../../../../shared/widgets/loading/app_loading_indicator.dart';
import '../../../../shared/widgets/makhraj/makhraj_head.dart';
import '../../../../shared/widgets/makhraj/spoken_word.dart';
import '../../../../theme/app_colors.dart';
import '../../../../theme/app_radii.dart';
import '../../../../theme/app_spacing.dart';
import '../../../../theme/app_typography.dart';
import '../../data/qaida_content.dart';
import '../../data/qaida_service.dart';
import '../widgets/lesson_star.dart';
import '../widgets/qaida_result.dart';

/// Long enough for the longest item -- Alif Laam Meem Saad, which the Qari takes
/// fourteen seconds to recite with the full madd -- said a little slower, with a
/// breath either side. The server refuses anything past twenty-two seconds.
const _maxTake = Duration(seconds: 20);

/// The type of an audio clip, read from its first bytes: a Quran word comes
/// from the server as WAV, a Qaida recording as MP3 or M4A. Players that pick a
/// decoder from the declared type (the web, iOS) fail on a wrong one.
@visibleForTesting
String audioMimeType(List<int> bytes) {
  bool at(int offset, String tag) =>
      bytes.length >= offset + tag.length &&
      List.generate(tag.length, (i) => bytes[offset + i]).every((b) => b < 128) &&
      String.fromCharCodes(bytes.sublist(offset, offset + tag.length)) == tag;
  if (at(0, 'RIFF') && at(8, 'WAVE')) return 'audio/wav';
  if (at(4, 'ftyp')) return 'audio/mp4';
  if (at(0, 'OggS')) return 'audio/ogg';
  if (at(0, 'fLaC')) return 'audio/flac';
  return 'audio/mpeg';
}

enum _Mode { listen, visual, say }

/// How a lesson is laid out: an item at a time, or the whole page (the takhti)
/// at once, as it is in the book.
enum _View { single, page }

const _viewKey = 'qaida.lessonView';

/// One lesson of the Qaida: an item at a time, heard from the Qari, seen in
/// the head where it is made, and said by the learner, whose take is checked
/// sound by sound. Or the whole page at once: tap an item to hear
/// it, hold it to see where it is made.
class QaidaLessonScreen extends StatefulWidget {
  final String lessonId;

  /// Tests bring their own.
  final AudioPlayer? player;
  final VoiceTake? mic;
  const QaidaLessonScreen({super.key, required this.lessonId, this.player, this.mic});

  @override
  State<QaidaLessonScreen> createState() => _QaidaLessonScreenState();
}

class _QaidaLessonScreenState extends State<QaidaLessonScreen> {
  final _service = QaidaService.instance;
  late final Future<QaidaContent> _content = QaidaContent.load();
  PageController _pages = PageController();
  int _index = 0;
  _Mode _mode = _Mode.listen;
  _View _view = _View.single;

  /// The page's item being fetched or played, when one was tapped there.
  String? _pageItem;

  /// Whether the Qari is reading the whole page, item after item. Each run
  /// takes a new token, so a stopped run notices and goes no further.
  bool _playingAll = false;
  int _playAllRun = 0;

  // Listening.
  late final AudioPlayer _player = widget.player ?? AudioPlayer();
  final List<StreamSubscription<Object?>> _playerSubs = [];
  bool _loadingClip = false;
  bool _playing = false;
  bool _clipMissing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  // Saying it.
  late final VoiceTake _mic = widget.mic ?? VoiceTake();
  bool _recording = false;

  /// The microphone is being opened, which takes a moment.
  bool _opening = false;

  /// Changes with every letter and every take: what was fetched, recorded or
  /// checked for one is not put under the next.
  int _turn = 0;
  bool _checking = false;
  final List<double> _levels = [];
  String? _message;
  QaidaComparison? _result;

  @override
  void initState() {
    super.initState();
    readyDrawings(context);
    _service.loadProgress();
    _service.refreshAudio();
    _content.then((c) {
      final lesson = c.lesson(widget.lessonId);
      if (lesson != null) _service.visit(lesson);
    });
    SharedPreferences.getInstance().then((p) {
      if (mounted && p.getString(_viewKey) == _View.page.name) setState(() => _view = _View.page);
    });
    _playerSubs
      ..add(_player.onPositionChanged.listen((p) {
        if (mounted) setState(() => _position = p);
      }))
      ..add(_player.onDurationChanged.listen((d) {
        if (mounted) setState(() => _duration = d);
      }))
      ..add(_player.onPlayerComplete.listen((_) {
        if (!mounted) return;
        setState(() {
          _playing = false;
          _pageItem = null;
          _position = _duration;
        });
      }));
  }

  @override
  void dispose() {
    _playAllRun++;
    for (final s in _playerSubs) {
      s.cancel();
    }
    OneSound.forget(this);
    _player.dispose();
    _mic.dispose();
    _pages.dispose();
    super.dispose();
  }

  Future<void> _resetForItem() async {
    _turn++;
    _playAllRun++;
    _playingAll = false;
    final listening = _recording;
    setState(() {
      _recording = false;
      _checking = false;
      _playing = false;
      _pageItem = null;
      _loadingClip = false;
      _clipMissing = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _levels.clear();
      _message = null;
      _result = null;
    });
    if (listening) await _mic.stop();
    await _player.stop();
  }

  /// The Qari (or a take) gives way to what is about to be heard.
  Future<void> _hush() async {
    _turn++;
    _playAllRun++;
    await _player.stop();
    if (!mounted) return;
    setState(() {
      _playingAll = _playing = _loadingClip = false;
      _pageItem = null;
    });
  }

  void _goTo(int index) {
    _pages.animateToPage(
      index,
      duration: MediaQuery.disableAnimationsOf(context) ? const Duration(milliseconds: 1) : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _play(QaidaItem item) async {
    if (_playing || _loadingClip || _recording || _opening) return;
    final turn = _turn;
    setState(() {
      _loadingClip = true;
      _clipMissing = false;
    });
    // FLOW-QAIDA 01 [Frontend]: User ne Play dabaya: Qari ki recording sunna.
    //   Agla: 02, qaida_lesson_screen.dart
    final bytes = await _service.clip(item);
    if (!mounted || turn != _turn) return;
    if (bytes == null) {
      setState(() {
        _loadingClip = false;
        _clipMissing = true;
      });
      return;
    }
    setState(() {
      _loadingClip = false;
      _playing = true;
      _position = Duration.zero;
    });
    try {
      await OneSound.begin(this, _hush);
      if (!mounted || turn != _turn) return;
      await _player.play(BytesSource(bytes, mimeType: audioMimeType(bytes)));
      if (mounted && turn != _turn && !_playing) await _player.stop();
    } catch (_) {
      if (mounted && turn == _turn) {
        setState(() {
          _playing = false;
          _clipMissing = true;
        });
      }
    }
  }

  /// Switches between one item at a time and the whole page, and remembers
  /// the choice for every lesson. [at] opens one-at-a-time on that item.
  Future<void> _setView(_View view, {int? at}) async {
    if (view == _view && at == null) return;
    await _resetForItem();
    if (!mounted) return;
    setState(() {
      if (at != null) _index = at;
      if (view == _View.single && _view != _View.single) {
        // The item cards are not built on the page view, so they start again
        // on the item that was open.
        _pages.dispose();
        _pages = PageController(initialPage: _index);
      } else if (view == _View.single && at != null && _pages.hasClients) {
        _pages.jumpToPage(at);
      }
      _view = view;
    });
    (await SharedPreferences.getInstance()).setString(_viewKey, view.name);
  }

  /// A tap on the page: plays the Qari's recording of [item], or says why it
  /// can't. A tap also stops the Qari reading the whole page.
  Future<void> _tapOnPage(QaidaItem item) async {
    if (_playingAll) _stopPlayAll();
    await _playFromPage(item);
  }

  /// Plays the Qari's recording of [item] on the page. True once it is playing.
  Future<bool> _playFromPage(QaidaItem item, {bool quiet = false}) async {
    if (!_service.hasAudio(item)) {
      if (!quiet) {
        AppSnackbar.show(
          context,
          _service.audioLoading
              ? 'The recordings are still being looked for. Try again in a moment.'
              : _service.audioUnreachable
              ? 'The server could not be reached, so the recording cannot play.'
              : "The Qari's recording of ${item.reading} has not been added yet. Hold it to see where it is made.",
        );
      }
      return false;
    }
    await _player.stop();
    if (!mounted) return false;
    setState(() {
      _pageItem = item.id;
      _playing = false;
    });
    final bytes = await _service.clip(item);
    if (!mounted || _pageItem != item.id) return false;
    if (bytes == null) {
      setState(() => _pageItem = null);
      AppSnackbar.show(context, 'The recording could not be fetched from the server. Check that it is running.');
      return false;
    }
    setState(() {
      _playing = true;
      _position = Duration.zero;
    });
    try {
      await OneSound.begin(this, _hush);
      if (!mounted || _pageItem != item.id) return false;
      await _player.play(BytesSource(bytes, mimeType: audioMimeType(bytes)));
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _playing = false;
          _pageItem = null;
        });
      }
      return false;
    }
  }

  /// The Qari reads the whole page, right to left, row by row, with a short
  /// pause after each item -- the way a teacher reads the takhti before the
  /// learner repeats it. Items without a recording are passed over.
  Future<void> _playAll(QaidaLesson lesson) async {
    if (_playingAll) {
      _stopPlayAll();
      return;
    }
    final run = ++_playAllRun;
    setState(() => _playingAll = true);
    for (final item in lesson.items) {
      if (!mounted || run != _playAllRun) return;
      if (!_service.hasAudio(item)) continue;
      // _playFromPage stops the player before it starts the item, so the end
      // is listened for only once the item is playing.
      if (!await _playFromPage(item, quiet: true)) {
        if (_service.audioUnreachable || run != _playAllRun) break;
        continue;
      }
      if (_player.state == PlayerState.playing) {
        await _player.onPlayerStateChanged
            .firstWhere((s) => s != PlayerState.playing, orElse: () => PlayerState.stopped)
            .timeout(const Duration(seconds: 20), onTimeout: () => PlayerState.stopped);
      }
      if (!mounted || run != _playAllRun) return;
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    if (mounted && run == _playAllRun) {
      setState(() {
        _playingAll = false;
        _pageItem = null;
      });
    }
  }

  void _stopPlayAll() {
    _playAllRun++;
    unawaited(_player.stop());
    setState(() {
      _playingAll = false;
      _playing = false;
      _pageItem = null;
    });
  }

  /// A long press on the page: where [lesson]'s item [i] is made, in a sheet.
  void _showOnPage(QaidaLesson lesson, int i) {
    final item = lesson.items[i];
    final textTheme = Theme.of(context).textTheme;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.surface,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, 0, AppSpacing.screenPadding, AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.reading, style: textTheme.titleLarge),
                        if (item.nameAr != null)
                          Text(item.nameAr!,
                              textDirection: TextDirection.rtl,
                              style: AppTypography.arabicWord(fontSize: 20, color: AppColors.goldInk, weight: FontWeight.w700)
                                  .copyWith(height: 1.4)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(item.text,
                          textDirection: TextDirection.rtl,
                          style: AppTypography.qaidaItem(standingMarks: item.usesStandingMarks, fontSize: 52, color: AppColors.textPrimary, height: 1.5)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _visualPanel(sheet, item),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  if (_service.hasAudio(item))
                    FilledButton.tonalIcon(
                      onPressed: () => _tapOnPage(item),
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text('Play'),
                    ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.of(sheet).pop();
                      _setView(_View.single, at: i);
                    },
                    icon: const Icon(Icons.mic_none_rounded, size: 18),
                    label: const Text('Practise this one'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _startTake() async {
    if (_opening || _recording || _checking) return;
    _opening = true;
    final turn = ++_turn;
    final bool started;
    try {
      OneSound.forget(this);                           // stopped here, and not by the microphone
      await _player.stop();
      // FLOW-QAIDA 02 [Frontend]: User ki awaz record hona shuru.
      //   Agla: 03, qaida_lesson_screen.dart
      started = await _mic.start(limit: _maxTake, onLimit: _finishTake, onSound: _hearLevel);
    } catch (_) {
      if (mounted) setState(() => _message = 'The microphone could not be opened. Try again.');
      return;
    } finally {
      _opening = false;
    }
    if (!mounted) return;
    if (turn != _turn) {
      // Another letter was opened while the microphone was.
      if (started) await _mic.stop();
      return;
    }
    setState(() {
      _recording = started;
      _playing = _loadingClip = false;
      _message = started ? null : 'Allow the microphone for this app, then tap again.';
      _result = null;
      _levels.clear();
    });
  }

  void _hearLevel(Uint8List chunk) {
    if (!mounted || !_recording) return;
    setState(() {
      _levels.add(_rms(chunk));
      if (_levels.length > 48) _levels.removeAt(0);
    });
  }

  /// The chunk's loudness, 0..1 on a log scale from -50 dBFS to 0.
  static double _rms(Uint8List chunk) {
    final data = ByteData.sublistView(chunk);
    final n = chunk.length ~/ 2;
    if (n == 0) return 0;
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final s = data.getInt16(i * 2, Endian.little) / 32768;
      sum += s * s;
    }
    final db = 10 * math.log(sum / n + 1e-10) / math.ln10;
    return ((db + 50) / 50).clamp(0.0, 1.0);
  }

  Future<void> _finishTake() async {
    if (!_recording) return;
    final turn = _turn, index = _index;
    setState(() {
      _recording = false;
      _checking = true;
    });
    QaidaComparison? result;
    String? message;
    try {
      final pcm = await _mic.stop();
      final item = (await _content).lesson(widget.lessonId)!.items[index];
      // A third of a second of PCM16: below that there is nothing to hear.
      if (pcm.length < VoiceTake.sampleRate * 2 ~/ 3) {
        message = 'That was too short to hear. Say it once, then tap when done.';
      } else {
        // FLOW-QAIDA 03 [Frontend]: Recording khatam, ab Qari se comparison mangna.
        //   Agla: 04, qaida_service.dart
        result = await _service.compare(item, pcm);
      }
    } on AppException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'That take could not be checked. Check your connection and try again.';
    }
    if (!mounted || turn != _turn) return;             // it belongs to the letter before
    setState(() {
      _checking = false;
      _result = result;
      _message = message;
    });
  }

  /// Between the Qari, the drawing and saying it. A take that is running ends
  /// there: its button is no longer on the page.
  Future<void> _setMode(_Mode mode, QaidaItem item) async {
    final listening = _recording || _opening;
    if (listening) await _resetForItem();
    if (!mounted) return;
    setState(() => _mode = mode);
    if (mode == _Mode.listen && _service.hasAudio(item)) await _play(item);
  }

  /// Asks the server again for the recordings.
  Future<void> _retryAudio() async {
    setState(() => _clipMissing = false);
    await _service.refreshAudio();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<QaidaContent>(
      future: _content,
      builder: (context, snap) {
        final content = snap.data;
        if (content == null) return const Scaffold(body: AppLoadingIndicator());
        final lesson = content.lesson(widget.lessonId);
        if (lesson == null) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('This lesson is not in the Qaida.')));
        }
        return ListenableBuilder(
          listenable: _service,
          builder: (context, _) => _buildLesson(context, content, lesson),
        );
      },
    );
  }

  Widget _buildLesson(BuildContext context, QaidaContent content, QaidaLesson lesson) {
    final textTheme = Theme.of(context).textTheme;
    final item = lesson.items[_index];
    final next = content.after(lesson);
    return Scaffold(
      appBar: AppBar(
        title: Text(lesson.title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.md),
            child: Center(
              child: Text(
                  _view == _View.single ? '${_index + 1} / ${lesson.items.length}' : '${lesson.items.length} items',
                  style: AppTypography.numeric(fontSize: 13, color: AppColors.textSecondary)),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.screenPadding, AppSpacing.xs, AppSpacing.screenPadding, AppSpacing.xl),
        children: [
          SegmentedButton<_View>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _View.single, icon: Icon(Icons.view_carousel_outlined, size: 18), label: Text('One by one')),
              ButtonSegment(value: _View.page, icon: Icon(Icons.grid_view_rounded, size: 18), label: Text('Full page')),
            ],
            selected: {_view},
            onSelectionChanged: (v) => _setView(v.first),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(lesson.intro, style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: AppSpacing.md),
          _AccuracyBar(accuracy: _service.accuracy(lesson), scored: _service.scored(lesson).length),
          const SizedBox(height: AppSpacing.md),
          if (_view == _View.page) ...[
            _pageOfItems(context, lesson),
            const SizedBox(height: AppSpacing.md),
            _NextLesson(
              next: next,
              open: next == null ? (_service.accuracy(lesson) ?? 0) >= qaidaLessonPass : _service.isOpen(content, next),
              onOpen: next == null ? null : () => context.pushReplacement(RoutePaths.qaidaLessonPath(next.id)),
            ),
          ] else
            ..._oneByOne(context, content, lesson, item, next),
        ],
      ),
    );
  }

  /// The whole lesson as a page of the book: right to left, row by row.
  Widget _pageOfItems(BuildContext context, QaidaLesson lesson) {
    final textTheme = Theme.of(context).textTheme;
    final anyAudio = lesson.items.any(_service.hasAudio);
    final longest = lesson.items.map((i) => _letterCount(i.text)).fold(0, math.max);
    final columns = longest <= 2 ? 5 : longest <= 4 ? 4 : longest <= 8 ? 3 : longest <= 14 ? 2 : 1;
    final fontSize = switch (columns) { 5 => 34.0, 4 => 30.0, 3 => 27.0, _ => 25.0 };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.touch_app_outlined, size: 18, color: AppColors.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                anyAudio
                    ? 'Tap to hear the Qari. Hold to see where it is made.'
                    : _service.audioLoading
                        ? "Hold any item to see where it is made. The Qari's recordings are being looked for."
                        : _service.audioUnreachable
                            ? 'Hold any item to see where it is made. The server could not be reached, so the Qari cannot be heard.'
                            : "Hold any item to see where it is made. The Qari's recordings for this page have not been added "
                                'yet, so tapping cannot play them.',
                style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
              ),
            ),
          ],
        ),
        if (anyAudio) ...[
          const SizedBox(height: AppSpacing.sm),
          FilledButton.tonalIcon(
            onPressed: () => _playAll(lesson),
            icon: Icon(_playingAll ? Icons.stop_rounded : Icons.play_arrow_rounded),
            label: Text(_playingAll ? 'Stop' : 'Listen to the whole page'),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        LayoutBuilder(
          builder: (context, box) {
            const gap = 8.0;
            final width = (box.maxWidth - gap * (columns - 1)) / columns;
            final height = columns >= 4 ? math.max(width * 1.18, 76.0) : 88.0;
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (var i = 0; i < lesson.items.length; i++)
                    SizedBox(
                      width: width,
                      height: height,
                      child: _PageTile(
                        item: lesson.items[i],
                        fontSize: fontSize,
                        active: _pageItem == lesson.items[i].id,
                        playing: _pageItem == lesson.items[i].id && _playing,
                        passed: _service.passed(lesson.items[i].id),
                        onTap: () => _tapOnPage(lesson.items[i]),
                        onLongPress: () => _showOnPage(lesson, i),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }

  List<Widget> _oneByOne(BuildContext context, QaidaContent content, QaidaLesson lesson, QaidaItem item, QaidaLesson? next) {
    return [
          SizedBox(
            height: 196,
            child: Stack(
              children: [
                PageView.builder(
                  controller: _pages,
                  itemCount: lesson.items.length,
                  onPageChanged: (i) {
                    setState(() => _index = i);
                    _resetForItem();
                  },
                  itemBuilder: (context, i) => _ItemCard(item: lesson.items[i], best: _service.best(lesson.items[i].id)),
                ),
                if (_index > 0)
                  Positioned(
                    left: 2,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton(
                        tooltip: 'Previous',
                        onPressed: () => _goTo(_index - 1),
                        icon: Icon(Icons.chevron_left_rounded, color: AppColors.textSecondary),
                      ),
                    ),
                  ),
                if (_index < lesson.items.length - 1)
                  Positioned(
                    right: 2,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IconButton(
                        tooltip: 'Next',
                        onPressed: () => _goTo(_index + 1),
                        icon: Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<_Mode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: _Mode.listen, icon: Icon(Icons.volume_up_rounded, size: 18), label: Text('Qari')),
              ButtonSegment(value: _Mode.visual, icon: Icon(Icons.visibility_outlined, size: 18), label: Text('Visual')),
              ButtonSegment(value: _Mode.say, icon: Icon(Icons.mic_none_rounded, size: 18), label: Text('Say it')),
            ],
            selected: {_mode},
            onSelectionChanged: (v) => _setMode(v.first, item),
          ),
          const SizedBox(height: AppSpacing.md),
          SmoothSize(
            child: _Panel(
              key: ValueKey(_mode),
              child: switch (_mode) {
                _Mode.listen => _listenPanel(context, item),
                _Mode.visual => _visualPanel(context, item),
                _Mode.say => _result != null ? _resultPanel(context, lesson, item, _result!) : _sayPanel(context, lesson, item),
              },
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _NextLesson(
            next: next,
            open: next == null ? (_service.accuracy(lesson) ?? 0) >= qaidaLessonPass : _service.isOpen(content, next),
            onOpen: next == null ? null : () => context.pushReplacement(RoutePaths.qaidaLessonPath(next.id)),
          ),
    ];
  }

  // ── panels ────────────────────────────────────────────────────────────────

  Widget _listenPanel(BuildContext context, QaidaItem item) {
    final textTheme = Theme.of(context).textTheme;
    final has = _service.hasAudio(item) && !_clipMissing;
    final progress = _duration.inMilliseconds == 0 ? 0.0 : _position.inMilliseconds / _duration.inMilliseconds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Listen first', style: textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(has ? qaidaQari : "The Qari's recording", style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
        const SizedBox(height: AppSpacing.md),
        if (!has)
          _Unavailable(
            onRetry: _service.audioUnreachable || _clipMissing ? _retryAudio : null,
            text: _service.audioLoading
                ? "Looking for the Qari's recording."
                : _service.audioUnreachable || _clipMissing
                ? 'The recording could not be fetched from the server. Check that it is running, then try again.'
                : "The Qari's recording of this item has not been added yet. You can still see where it is made.",
          )
        else ...[
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: _playing || _loadingClip ? null : () => _play(item),
                icon: Icon(_playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded, size: 20),
                label: Text(_loadingClip ? 'Loading…' : _playing ? 'Playing…' : 'Play'),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: ClipRRect(
                  borderRadius: AppRadii.pillRadius,
                  child: LinearProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: AppColors.container,
                    color: AppColors.gold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(_clock(_duration == Duration.zero ? _position : _duration),
                  style: AppTypography.numeric(fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Text('Then see where it is made, and say it yourself.',
            style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
      ],
    );
  }

  static String _clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  Widget _visualPanel(BuildContext context, QaidaItem item) => _VisualPanel(key: ValueKey(item.id), item: item);

  Widget _sayPanel(BuildContext context, QaidaLesson lesson, QaidaItem item) {
    final textTheme = Theme.of(context).textTheme;
    final has = _service.hasAudio(item);
    final status = _checking
        ? 'Checking…'
        : _recording
            ? 'Listening… tap when done'
            : 'Tap the microphone and say it once.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Your turn', style: textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(lesson.say, style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
        const SizedBox(height: AppSpacing.md),
        if (!has)
          _Unavailable(
            onRetry: _service.audioUnreachable ? _retryAudio : null,
            text: _service.audioLoading
                ? "Looking for the Qari's recording."
                : _service.audioUnreachable
                ? 'Checking needs the server, which could not be reached.'
                : "This item can be checked once the Qari's recording is added. Say it along with the visual for now.",
          )
        else ...[
          _LevelBars(levels: _levels, active: _recording),
          const SizedBox(height: AppSpacing.md),
          Center(
            child: _MicButton(
              recording: _recording,
              busy: _checking,
              onTap: _checking ? null : (_recording ? _finishTake : _startTake),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Center(child: Text(status, style: textTheme.labelLarge?.copyWith(color: AppColors.primaryDark))),
        ],
        if (_message != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(_message!, style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
        ],
      ],
    );
  }

  Widget _resultPanel(BuildContext context, QaidaLesson lesson, QaidaItem item, QaidaComparison r) {
    final last = _index >= lesson.items.length - 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QaidaResult(result: r, best: _service.best(item.id)),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            TextButton.icon(
              onPressed: () {
                setState(() => _result = null);
                _startTake();
              },
              icon: const Icon(Icons.mic_none_rounded, size: 18),
              label: const Text('Try again'),
            ),
            const Spacer(),
            if (!last)
              TextButton(
                onPressed: () => _goTo(_index + 1),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(lesson.id == 'mufradaat' ? 'Next letter' : 'Next'),
                  const Icon(Icons.chevron_right_rounded, size: 20),
                ]),
              ),
          ],
        ),
      ],
    );
  }
}

// ── pieces ───────────────────────────────────────────────────────────────────

class _Panel extends StatelessWidget {
  final Widget child;
  const _Panel({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.cardPadding),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadii.lgRadius,
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

/// The widest a lesson's drawing is, and the room round it in its box.
const double _drawingWidth = 360, _drawingInset = 6;

/// Has the lessons' drawing painted before a letter is opened.
void readyDrawings(BuildContext context) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    final room = MediaQuery.sizeOf(context).width - 2 * AppSpacing.screenPadding;
    MakhrajHead.prepare(context, math.min(_drawingWidth, room) - 2 * _drawingInset);
  });
}

/// How an item is said, sound by sound in the head, or where it is made (or
/// the rule it teaches), the learner switching between the two.
class _VisualPanel extends StatefulWidget {
  final QaidaItem item;
  const _VisualPanel({super.key, required this.item});

  @override
  State<_VisualPanel> createState() => _VisualPanelState();
}

class _VisualPanelState extends State<_VisualPanel> {
  late final bool _canSay = spokenSounds(widget.item.text, quran: widget.item.quran != null, reading: widget.item.reading).isNotEmpty;
  late bool _how = _canSay;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final textTheme = Theme.of(context).textTheme;
    final ruleScene = MakhrajSceneCaption.forRule(item.rule);
    final scene = ruleScene ?? (item.makhraj.isNotEmpty ? MakhrajScene.letter : MakhrajScene.areas);
    final places = [for (final id in item.makhraj) if (makharij[id] != null) makharij[id]!];
    final counts = scene == MakhrajScene.madd ? (item.counts ?? 2) : scene == MakhrajScene.ghunnah ? 2 : null;
    final where = ruleScene != null ? 'The rule' : 'Where it is made';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_canSay)
          Center(
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: [
                const ButtonSegment(value: true, label: Text('How it is said')),
                ButtonSegment(value: false, label: Text(where)),
              ],
              selected: {_how},
              onSelectionChanged: (v) => setState(() => _how = v.first),
            ),
          )
        else
          Text(where, style: textTheme.titleMedium),
        const SizedBox(height: AppSpacing.sm),
        if (_how) ...[
          Text('The mouth for each sound in turn, with the spot itself in the circle. Tap a sound to stop on it.',
              style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _drawingWidth, maxHeight: 540),
              child: Container(
                decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: AppRadii.mdRadius),
                padding: const EdgeInsets.all(_drawingInset),
                child: MakhrajHead(
                  scene: MakhrajScene.word,
                  word: item.text,
                  quran: item.quran != null,
                  reading: item.reading,
                ),
              ),
            ),
          ),
        ] else ...[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _drawingWidth, maxHeight: 470),
              child: Container(
                decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: AppRadii.mdRadius),
                padding: const EdgeInsets.all(_drawingInset),
                child: MakhrajHead(scene: scene, makhraj: item.makhraj, counts: counts, legend: scene == MakhrajScene.areas),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (scene == MakhrajScene.letter)
            for (final m in places.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  children: [
                    Text(m.name, style: textTheme.titleSmall),
                    Text(m.nameAr,
                        textDirection: TextDirection.rtl,
                        style: AppTypography.arabicWord(fontSize: 20, color: AppColors.goldInk, weight: FontWeight.w700).copyWith(height: 1.3)),
                    Text(m.letters,
                        textDirection: TextDirection.rtl,
                        style: AppTypography.arabicWord(fontSize: 17, color: AppColors.textSecondary).copyWith(height: 1.3)),
                  ],
                ),
              )
          else
            Text(scene.caption, style: textTheme.titleSmall),
        ],
        if (item.note != null) ...[
          const SizedBox(height: 6),
          Text(item.note!, style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
        ],
      ],
    );
  }
}

class _Unavailable extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;
  const _Unavailable({required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline_rounded, size: 20, color: AppColors.textSecondary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary)),
              if (onRetry != null) TextButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccuracyBar extends StatelessWidget {
  final double? accuracy;
  final int scored;
  const _AccuracyBar({required this.accuracy, required this.scored});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final a = accuracy;
    return Semantics(
      label: a == null ? 'Lesson accuracy: not checked yet' : 'Lesson accuracy: ${(a * scored).round()} of $scored matched, ${(a * 100).round()} percent. 80 percent opens the next lesson.',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Lesson accuracy', style: textTheme.labelLarge)),
              if (a == null)
                Text('Not checked yet', style: textTheme.labelMedium?.copyWith(color: AppColors.textSecondary))
              else ...[
                Text('${(a * scored).round()} of $scored matched · ',
                    style: textTheme.labelMedium?.copyWith(color: AppColors.textSecondary)),
                Text('${(a * 100).round()}%', style: AppTypography.numeric(fontSize: 15, weight: FontWeight.w700)),
              ],
            ],
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, box) => SizedBox(
              height: 28,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 5,
                    child: ClipRRect(
                      borderRadius: AppRadii.pillRadius,
                      // From where it stood to where it stands now.
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: a ?? 0),
                        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 600),
                        curve: Curves.easeOutCubic,
                        builder: (context, value, _) => LinearProgressIndicator(
                          value: value,
                          minHeight: 8,
                          backgroundColor: AppColors.container,
                          color: AppColors.emerald,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: box.maxWidth * qaidaLessonPass - 1.25,
                    top: 0,
                    child: Container(width: 2.5, height: 18, decoration: BoxDecoration(color: AppColors.gold, borderRadius: BorderRadius.circular(2))),
                  ),
                  Positioned(
                    left: box.maxWidth * qaidaLessonPass - 24,
                    top: 18,
                    child: SizedBox(
                      width: 48,
                      child: Text('80%', maxLines: 1, textAlign: TextAlign.center, style: textTheme.labelSmall?.copyWith(color: AppColors.goldInk)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (a == null && scored == 0)
            Text("The Qari's recordings for this lesson have not been added, so it is not checked yet.",
                style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}

/// The Arabic letters in [text], leaving out its marks and spaces.
int _letterCount(String text) => text.runes.where((r) => r >= 0x0621 && r <= 0x064A || r == 0x0671).length;

/// How large to write an item: a letter large, an ayah small enough to fit.
double _itemSize(String text) {
  final letters = _letterCount(text);
  if (letters <= 2) return 92;
  if (letters <= 5) return 64;
  if (letters <= 12) return 46;
  return 32;
}

class _ItemCard extends StatelessWidget {
  final QaidaItem item;
  final double? best;
  const _ItemCard({required this.item, required this.best});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final b = best;
    final q = item.quran;
    final where = q == null
        ? null
        : '${dummySurahs.where((s) => s.number == q.surah).firstOrNull?.nameEnglish ?? 'Surah ${q.surah}'} ${q.surah}:${q.ayah}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: ClipRRect(
        borderRadius: AppRadii.lgRadius,
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: AppRadii.lgRadius,
            border: Border.all(color: AppColors.border),
          ),
          child: Stack(
            children: [
              Positioned.fill(child: GeometricPattern(color: AppColors.gold, opacity: 0.08, cellSize: 44)),
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(44, 8, 44, 34),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.text,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.rtl,
                        style: AppTypography.qaidaItem(standingMarks: item.usesStandingMarks, fontSize: _itemSize(item.text), color: AppColors.textPrimary, height: 1.6),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        [item.reading, ?where].where((s) => s.isNotEmpty).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelLarge?.copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                    if (item.nameAr != null) ...[
                      Text(' · ', style: textTheme.labelLarge?.copyWith(color: AppColors.textSecondary)),
                      Text(item.nameAr!,
                          textDirection: TextDirection.rtl,
                          style: AppTypography.arabicWord(fontSize: 17, color: AppColors.goldInk, weight: FontWeight.w700).copyWith(height: 1.2)),
                    ],
                  ],
                ),
              ),
              if (b != null)
                Positioned(
                  top: 10,
                  right: 12,
                  child: Row(
                    children: [
                      Icon(b >= QaidaService.instance.passMark ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          size: 16, color: b >= QaidaService.instance.passMark ? AppColors.success : AppColors.textMuted),
                      const SizedBox(width: 4),
                      Text('${(b * 100).round()}%', style: AppTypography.numeric(fontSize: 12, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One item on the page view: tap to hear it, hold to see where it is made.
class _PageTile extends StatelessWidget {
  final QaidaItem item;
  final double fontSize;

  /// Tapped, and being fetched or played.
  final bool active;
  final bool playing;
  final bool passed;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  const _PageTile({
    required this.item,
    required this.fontSize,
    required this.active,
    required this.playing,
    required this.passed,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: '${item.reading}${passed ? ', matched' : ''}. Tap to hear it, hold to see where it is made.',
      excludeSemantics: true,
      child: Material(
        color: active ? AppColors.goldWash : AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.mdRadius,
          side: BorderSide(color: active ? AppColors.gold : AppColors.border, width: active ? 1.6 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 18),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        item.text,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.rtl,
                        style: AppTypography.qaidaItem(standingMarks: item.usesStandingMarks, fontSize: fontSize, color: AppColors.textPrimary, height: 1.5),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 3,
                right: 3,
                bottom: 4,
                child: Text(
                  item.reading,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(color: AppColors.textSecondary),
                ),
              ),
              if (playing)
                PositionedDirectional(
                  top: 4,
                  end: 4,
                  child: Icon(Icons.graphic_eq_rounded, size: 14, color: AppColors.goldInk),
                )
              else if (active)
                PositionedDirectional(
                  top: 5,
                  end: 5,
                  child: SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.goldInk)),
                )
              else if (passed)
                PositionedDirectional(
                  top: 4,
                  end: 4,
                  child: Icon(Icons.check_circle_rounded, size: 13, color: AppColors.success),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MicButton extends StatelessWidget {
  final bool recording;
  final bool busy;
  final VoidCallback? onTap;
  const _MicButton({required this.recording, required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colour = recording ? AppColors.error : AppColors.primary;
    return Semantics(
      button: true,
      label: recording ? 'Stop and check' : 'Record',
      child: Material(
        color: busy ? AppColors.container : colour,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 68,
            height: 68,
            child: busy
                ? Padding(
                    padding: const EdgeInsets.all(22),
                    child: CircularProgressIndicator(strokeWidth: 2.4, color: AppColors.primary),
                  )
                : Icon(recording ? Icons.stop_rounded : Icons.mic_rounded,
                    size: 32, color: recording ? AppColors.textOnAccent : AppColors.textOnPrimary),
          ),
        ),
      ),
    );
  }
}

/// The microphone's real level while recording, newest on the right.
class _LevelBars extends StatelessWidget {
  final List<double> levels;
  final bool active;
  const _LevelBars({required this.levels, required this.active});

  @override
  Widget build(BuildContext context) {
    const count = 48;
    final padded = [...List<double>.filled(math.max(0, count - levels.length), 0), ...levels];
    return SizedBox(
      height: 48,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final v in padded.skip(math.max(0, padded.length - count)))
            Expanded(
              child: Center(
                child: Container(
                  width: 3,
                  height: 3 + 42 * v,
                  decoration: BoxDecoration(
                    color: active && v > 0 ? AppColors.primary : AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The lesson after this one. When this one passes while the page is open, the
/// card comes into view, its star fills with gold and its lock opens.
class _NextLesson extends StatefulWidget {
  final QaidaLesson? next;

  /// Whether this lesson is passed, which for all but the last opens [next].
  final bool open;
  final VoidCallback? onOpen;
  const _NextLesson({required this.next, required this.open, required this.onOpen});

  @override
  State<_NextLesson> createState() => _NextLessonState();
}

class _NextLessonState extends State<_NextLesson> with SingleTickerProviderStateMixin {
  late final AnimationController _passed =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: widget.open ? 1 : 0);

  @override
  void didUpdateWidget(_NextLesson old) {
    super.didUpdateWidget(old);
    if (widget.open == old.open) return;
    // Another lesson's card, or progress taken back: nothing was just passed.
    if (!widget.open || widget.next?.id != old.next?.id || MediaQuery.disableAnimationsOf(context)) {
      _passed.value = widget.open ? 1 : 0;
      return;
    }
    // What was heard has just been put above it, and moves it down.
    WidgetsBinding.instance.addPostFrameCallback((_) => _celebrate());
  }

  Future<void> _celebrate() async {
    if (!mounted) return;
    await Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    _passed.forward(from: 0);
  }

  @override
  void dispose() {
    _passed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final n = widget.next;
    final open = widget.open;
    final String title;
    final String subtitle;
    if (n == null) {
      title = open ? 'You have finished the Qaida' : 'The last lesson of the Qaida';
      subtitle = 'Next, recite whole surahs from the Quran tab.';
    } else if (open) {
      title = '${n.title} unlocked';
      subtitle = n.number == null ? 'Mashq · ${n.subtitle}' : 'Lesson ${n.number} · ${n.subtitle}';
    } else {
      title = 'Next: ${n.title}';
      subtitle = 'Opens when this lesson reaches 80%';
    }
    return AnimatedBuilder(
      animation: _passed,
      builder: (context, _) {
        final t = Curves.easeOut.transform(_passed.value);
        return Material(
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadii.lgRadius,
            side: BorderSide(color: Color.lerp(AppColors.border, AppColors.gold.withValues(alpha: 0.6), t)!),
          ),
          child: InkWell(
            borderRadius: AppRadii.lgRadius,
            onTap: open ? widget.onOpen : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(
                children: [
                  LessonStar(passed: _passed.value, open: n == null ? Icons.menu_book_rounded : Icons.lock_open_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: textTheme.titleSmall
                                ?.copyWith(color: open ? Color.lerp(AppColors.textPrimary, AppColors.goldInk, t) : null)),
                        Text(subtitle, style: textTheme.bodySmall?.copyWith(color: AppColors.textSecondary)),
                      ],
                    ),
                  ),
                  if (open && widget.onOpen != null) Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
