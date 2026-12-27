import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:record/record.dart';

import '../../../../core/audio/screen_awake.dart';
import '../../../../core/audio/voice_take.dart' show OneSound;
import '../../../../core/errors/app_exception.dart';
import '../../../../models/quran_position.dart';
import '../../../../models/recitation_span.dart';
import '../../../../models/session_result.dart';
import '../../../../services/api_config.dart';
import '../../../../services/live_recitation_channel.dart';
import '../../../../services/quran_text_repository.dart';
import '../../../../services/server_watch.dart';
import '../../../../services/service_locator.dart';
import '../../../../services/session_service.dart' show finishTimeoutFor, resultAfterReattempt;
import 'recitation_state.dart';

/// The model expects 16 kHz mono; capturing at that rate avoids a resample on
/// both the live socket and the final upload.
const _sampleRate = 16000;

/// Owns the Idle -> Listening -> Processing -> Result state machine for a
/// single recitation session, including the actual microphone capture
/// (FR-1) that [startListening]/[stopAndProcess] drive.
///
/// Capture is a raw PCM *stream* rather than a recorded file, so the same
/// samples can do two jobs at once: they are forwarded to the live analysis
/// socket (which drives word-by-word highlighting while the user recites) and
/// accumulated in memory to be wrapped as a WAV and uploaded for the
/// authoritative analysis when recording stops.
class RecitationCubit extends Cubit<RecitationState> {
  /// [recorder] and [channel] stand in for the phone's own in tests.
  RecitationCubit({AudioRecorder? recorder, LiveRecitationChannel Function()? channel})
      : _recorder = recorder ?? AudioRecorder(),
        _newChannel = channel ?? LiveRecitationChannel.new,
        super(const RecitationState());

  final AudioRecorder _recorder;
  final LiveRecitationChannel Function() _newChannel;
  final BytesBuilder _pcm = BytesBuilder(copy: false);

  /// How loud the microphone is right now, as a short history (oldest first,
  /// each 0..1), measured from the same PCM chunks that are recorded and
  /// streamed. It drives the recording ring and waveform, so what the reciter
  /// sees is their own voice arriving -- not a decorative animation.
  ///
  /// A [ValueNotifier] rather than Bloc state on purpose: it changes many
  /// times a second, and putting it in [RecitationState] would rebuild every
  /// listener of the recitation flow on every audio chunk.
  final ValueNotifier<List<double>> inputLevels = ValueNotifier(const []);
  static const _levelHistory = 48;

  StreamSubscription<Uint8List>? _audioSubscription;
  StreamSubscription<LivePosition>? _positionSubscription;
  StreamSubscription<LiveAyahVerdicts>? _verdictSubscription;
  StreamSubscription<RecordState>? _recorderSubscription;
  LiveRecitationChannel? _live;
  DateTime? _recordingStartedAt;

  /// Counts the times recording was begun. One given up while the microphone
  /// was still opening (the reciter left the page) must not go on to record.
  int _opening = 0;

  /// What the current recording covers, as it was when recording began.
  RecitationSpan? _recording;

  /// The current recording's own id. The live socket and every upload of it name
  /// it, so one whose answer was lost on the way is not in the history twice.
  String? _recordingId;

  static String _newId() {
    final random = math.Random.secure();
    return [for (var i = 0; i < 16; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// The last recording, kept until it has been judged: a failed analysis can
  /// then be tried again without reciting the whole passage again. Retry used
  /// to call stopAndProcess a second time, on a buffer already emptied, and
  /// could only ever report "Recording failed".
  Uint8List? _unjudged;
  Duration _unjudgedLength = Duration.zero;

  /// Set only when Result's "Try again" reopened the passage. The new take
  /// then improves this session instead of creating a second session.
  String? _reattemptSessionId;
  SessionResult? _reattemptBase;

  /// Counts recordings being judged. One that was cancelled -- the reciter
  /// left the wait -- must not come back later and show its result, or be
  /// uploaded once the socket it was waiting on has closed.
  int _run = 0;

  /// Whether the last recording failed to be judged and can be tried again.
  bool get canRetryAnalysis => _unjudged != null && _recording != null;

  /// Opens [surahNumber] for reading and recitation, beginning at [span]'s
  /// start (ayah 1 when not given). [reattemptOf] is the result it is to
  /// improve, for a page that comes back to it.
  Future<void> beginSession(
    int surahNumber, {
    RecitationSpan? span,
    String? reattemptSessionId,
    SessionResult? reattemptOf,
  }) async {
    final current = reattemptOf ?? state.result;
    _reattemptSessionId = reattemptSessionId;
    _reattemptBase = reattemptSessionId != null && current?.id == reattemptSessionId ? current : null;
    emit(RecitationState(
      status: RecitationStatus.idle,
      surahNumber: surahNumber,
      span: span ?? RecitationSpan(start: QuranPosition(surahNumber, 1)),
    ));
    final ayahs = await QuranTextRepository.instance.ayahsForSurah(surahNumber);
    // Guard against a stale response if the surah changed again while awaiting.
    if (state.surahNumber == surahNumber) {
      emit(state.copyWith(ayahs: ayahs));
    }
  }

  /// The result after a word was put right on its page: what the page shows
  /// again, and what "Try again" then improves.
  void replaceResult(SessionResult result) {
    if (_reattemptBase?.id == result.id) _reattemptBase = result;
    if (state.result?.id == result.id) emit(state.copyWith(result: result));
  }

  Future<void> startListening() async {
    final span = state.recordingSpan;
    if (state.surahNumber == null || span == null) return;
    if (state.starting || state.status == RecitationStatus.listening) return;
    final opening = ++_opening;
    // A recitation from before that was still being judged is not waited for.
    _run++;
    emit(state.copyWith(starting: true, interrupted: false));
    try {
      await _open(span, opening);
    } catch (_) {
      await _closeLive();
      if (opening != _opening || isClosed) return;
      emit(state.copyWith(
        status: RecitationStatus.error,
        starting: false,
        errorMessage: 'The microphone could not be opened. Close any app that is using it, and try again.',
      ));
    }
  }

  Future<void> _open(RecitationSpan span, int opening) async {
    bool given() => opening != _opening || isClosed;
    await _closeLive();
    await OneSound.silence();
    _recording = span;
    _recordingId = _newId();
    _unjudged = null;

    final allowed = await _recorder.hasPermission();
    if (given()) return;
    if (!allowed) {
      emit(state.copyWith(
        status: RecitationStatus.error,
        starting: false,
        errorMessage: 'The microphone is not allowed. Allow it for this app in the phone\'s settings, then tap again.',
      ));
      return;
    }

    _pcm.clear();

    // Best-effort: if the live socket can't be reached the recitation still
    // records and still gets analyzed, only the live highlight is missing.
    final live = _newChannel();
    // FLOW-RECITE 02 [Frontend]: Server se live connection (WebSocket) kholna.
    //   Na khule to bhi recording chalti hai, sirf live highlight nahi hota.
    //   Agla: 03, live.py
    final connected = await live.connect(span: span, recitationId: _recordingId);
    if (given()) return live.close();
    if (connected) {
      _live = live;
      // Dropped along the way: the page says that nothing follows the reciter
      // any more. The recording goes on.
      unawaited(live.ended.then((_) {
        if (_live == live && !isClosed && state.status == RecitationStatus.listening) {
          emit(state.copyWith(liveConnected: false));
        }
      }));
      _positionSubscription = live.positions.listen((p) {
        emit(state.copyWith(livePosition: p));
      });
      _verdictSubscription = live.verdicts.listen((v) {
        // Each message holds only the words that just settled, so this merges
        // into the ayah rather than replacing it -- otherwise the second batch
        // of an ayah would wipe the marks the first one put there.
        final key = (v.surah, v.ayah);
        final existing = state.liveVerdicts[key];
        final merged = existing == null
            ? v
            : LiveAyahVerdicts(
                surah: v.surah,
                ayah: v.ayah,
                correctByWord: {...existing.correctByWord, ...v.correctByWord},
                ruleByWord: {...existing.ruleByWord, ...v.ruleByWord},
              );
        emit(state.copyWith(
          liveVerdicts: {...state.liveVerdicts, key: merged},
        ));
      });
    } else {
      await live.close();
    }

    // FLOW-RECITE 04 [Frontend]: Mic on. Awaz 16,000 number per second (PCM16) ki shakal mein aati
    //   hai.
    //   Agla: 05, recitation_cubit.dart
    final stream = await _recorder.startStream(const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: _sampleRate,
      numChannels: 1,
    ));
    if (given()) {
      await _recorder.stop();
      return _closeLive();
    }
    // A call takes the microphone, and the recorder then waits without a word.
    _recorderSubscription = _recorder.onStateChanged().listen((now) {
      if (now == RecordState.pause && state.status == RecitationStatus.listening) emit(state.copyWith(interrupted: true));
    }, onError: (_) {});
    unawaited(ScreenAwake.keep(true));
    inputLevels.value = const [];
    _audioSubscription = stream.listen((chunk) {
      _pcm.add(chunk);
      // FLOW-RECITE 05 [Frontend]: Awaz ka har tukra usi waqt server ko bhejna.
      //   Upar wali line wohi tukra phone mein bhi rakhti hai, taake connection toote to upload ho
      //   sake.
      //   Agla: 06, live.py
      _live?.sendAudio(chunk);
      _pushLevel(chunk);
    });

    _recordingStartedAt = DateTime.now();
    emit(state.copyWith(
      status: RecitationStatus.listening,
      starting: false,
      liveConnected: connected,
      clearLivePosition: true,
    ));
  }

  /// RMS of one little-endian PCM16 chunk, mapped from -60..0 dBFS to 0..1.
  void _pushLevel(Uint8List chunk) {
    if (chunk.length < 2) return;
    final samples = chunk.buffer.asByteData(chunk.offsetInBytes, chunk.lengthInBytes);
    var sum = 0.0;
    final n = chunk.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final v = samples.getInt16(i * 2, Endian.little) / 32768.0;
      sum += v * v;
    }
    final rms = math.sqrt(sum / n);
    final db = rms <= 0 ? -60.0 : 20 * math.log(rms) / math.ln10;
    final level = ((db + 60) / 60).clamp(0.0, 1.0);
    final history = [...inputLevels.value, level];
    inputLevels.value =
        history.length > _levelHistory ? history.sublist(history.length - _levelHistory) : history;
  }

  /// Stops recording and has the recitation judged.
  ///
  /// The live socket has decoded all of it by now, so when it is still up and
  /// its server offers it, the recitation is judged there -- with its progress
  /// measured as it goes -- instead of being uploaded to be decoded a second
  /// time. For a juz that is the difference between an 85 MB upload with a
  /// two-minute decode, and the alignment alone. Anything short of a result
  /// from the socket falls back to the upload, exactly as before.
  Future<void> stopAndProcess() async {
    final span = _recording ?? state.recordingSpan;
    if (state.surahNumber == null || span == null || _stopping) return;
    final run = ++_run;

    _stopping = true;
    try {
      await _release();
    } finally {
      _stopping = false;
    }
    inputLevels.value = const [];
    await _audioSubscription?.cancel();
    _audioSubscription = null;
    // Nothing more to follow on the page.
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    await _verdictSubscription?.cancel();
    _verdictSubscription = null;

    final duration = _recordingStartedAt == null
        ? Duration.zero
        : DateTime.now().difference(_recordingStartedAt!);
    _recordingStartedAt = null;

    final pcm = _pcm.takeBytes();
    if (pcm.isEmpty) {
      await _closeLive();
      emit(state.copyWith(status: RecitationStatus.error, errorMessage: 'Recording failed — please try again.'));
      return;
    }

    // The model needs enough audio to say anything meaningful about Tajweed
    // rules -- without this, stopping almost immediately still produced a
    // full scored result from essentially nothing.
    if (duration.inMilliseconds < 1500) {
      await _closeLive();
      emit(state.copyWith(
        status: RecitationStatus.error,
        errorMessage: 'Recording was too short — recite a bit more before stopping.',
      ));
      return;
    }

    _unjudged = pcm;
    _unjudgedLength = duration;
    emit(state.copyWith(
      status: RecitationStatus.processing,
      recordedDuration: duration,
      clearAnalysisProgress: true,
      waitingForServer: false,
    ));

    final live = _live;
    if (_reattemptSessionId == null && live != null && live.canFinish) {
      final progress = live.analysisProgress.listen((fraction) {
        if (run == _run) emit(state.copyWith(analysisProgress: fraction));
      });
      final sending = live.sending.listen((fraction) {
        if (run == _run) emit(state.copyWith(sendingProgress: fraction));
      });
      Map<String, dynamic>? json;
      try {
        // FLOW-RECITE 12 [Frontend]: App server ko "finish" bhej kar poori tilawat ka faisla mangti
        //   hai.
        //   Connection toot gaya ho ya awaz saaf na ho to app B1 (upload) par jati hai.
        //   Agla: 13, live.py
        json = await whileServerAnswers(
          live.finish(timeout: finishTimeoutFor(duration)),
          answers: ApiConfig.stillThere,
        );
      } on ServerLost {
        // The upload below waits for it to come back.
      }
      await progress.cancel();
      await sending.cancel();
      if (run != _run) return;
      if (json != null) {
        SessionResult? result;
        try {
          // FLOW-RECITE 19 [Frontend]: Server ka jawab (JSON) app ke result mein badalna.
          //   Agla: 20, processing_screen.dart
          result = Services.session.adoptAnalysis(span, json, pcm, durationRecorded: duration);
        } catch (_) {
          // An answer this app cannot read: the upload below gets one it can.
        }
        if (result != null) {
          await _closeLive();
          _unjudged = null;
          emit(state.copyWith(status: RecitationStatus.result, result: result));
          return;
        }
      }
      final refusal = live.refusal;
      if (refusal != null) {
        await _closeLive();
        _unjudged = null;
        emit(state.copyWith(status: RecitationStatus.error, errorMessage: refusal));
        return;
      }
    }
    if (run != _run) return;
    await _closeLive();
    if (run != _run) return;
    emit(state.copyWith(clearAnalysisProgress: true));
    await _upload(span, run);
  }

  /// Tries again to have the last recording judged, after it failed.
  Future<void> retryAnalysis() async {
    final span = _recording;
    if (_unjudged == null || span == null) return;
    final run = ++_run;
    emit(state.copyWith(status: RecitationStatus.processing, clearAnalysisProgress: true, waitingForServer: false));
    await _upload(span, run);
  }

  Future<void> _upload(RecitationSpan span, int run) async {
    final pcm = _unjudged;
    if (pcm == null) return;
    // Nothing is sent to a server that is not there. The recording waits here
    // and goes as soon as the connection is back.
    final reached = await untilServerAnswers(
      answers: ApiConfig.serverAnswers,
      wanted: () => run == _run && !isClosed,
      onWaiting: () => emit(state.copyWith(waitingForServer: true)),
    );
    if (!reached) return;
    if (state.waitingForServer) emit(state.copyWith(waitingForServer: false));
    try {
      final retryId = _reattemptSessionId;
      final retryBase = _reattemptBase;
      final SessionResult result;
      if (retryId != null && retryBase != null) {
        final outcome = await Services.session.reattemptPassage(
          sessionId: retryId,
          span: span,
          audioPcm: pcm,
          durationRecorded: _unjudgedLength,
        );
        result = resultAfterReattempt(retryBase, outcome, hasanahEarned: 0);
        _reattemptBase = result;
      } else {
        result = await Services.session.generateSessionResult(
          span,
          pcm,
          durationRecorded: _unjudgedLength,
          recitationId: _recordingId,
        );
      }
      if (run != _run) return;
      _unjudged = null;
      emit(state.copyWith(status: RecitationStatus.result, result: result));
    } on AppException catch (e) {
      if (run != _run) return;
      // The server heard it and could not use it: the same recording again
      // would only be told the same.
      if (e.statusCode == 422) _unjudged = null;
      emit(state.copyWith(status: RecitationStatus.error, errorMessage: e.message));
    } catch (_) {
      if (run != _run) return;
      emit(state.copyWith(
        status: RecitationStatus.error,
        errorMessage: 'The answer could not be read. Try again.',
      ));
    }
  }

  /// Abandons an in-flight recording without analyzing it (the user navigated
  /// away). Leaves the microphone and socket released.
  Future<void> cancelListening() async {
    if (state.starting) {
      _opening++;                          // what is still opening closes itself
      emit(state.copyWith(starting: false));
      return;
    }
    if (state.status != RecitationStatus.listening) return;
    await _release();
    await _closeLive();
    _pcm.clear();
    _recordingStartedAt = null;
    emit(state.copyWith(status: RecitationStatus.idle, clearLivePosition: true));
  }

  bool _stopping = false;

  /// Lets the microphone go, and the screen with it.
  Future<void> _release() async {
    unawaited(ScreenAwake.keep(false));
    unawaited(_recorderSubscription?.cancel());
    _recorderSubscription = null;
    await _recorder.stop();
    inputLevels.value = const [];
    await _audioSubscription?.cancel();
    _audioSubscription = null;
  }

  Future<void> _closeLive() async {
    await _positionSubscription?.cancel();
    _positionSubscription = null;
    await _verdictSubscription?.cancel();
    _verdictSubscription = null;
    await _live?.close();
    _live = null;
  }

  bool _extending = false;

  /// Runs the page on into the surah after the last one it shows -- when the
  /// reader scrolls past its end, or the reciter recites past it.
  Future<void> extendPassage() async {
    final opened = state.surahNumber;
    final passage = state.passage;
    if (opened == null || passage.isEmpty || _extending) return;
    final next = passage.last.surah + 1;
    if (next > 114) return;
    _extending = true;
    try {
      final ayahs = await QuranTextRepository.instance.ayahsForSurah(next);
      // Still the same page, and nothing else extended it meanwhile.
      if (state.surahNumber == opened && state.passage.last.surah + 1 == next) {
        emit(state.copyWith(following: [...state.following, PassageSurah(next, ayahs)]));
      }
    } finally {
      _extending = false;
    }
  }

  /// Sets where the next recording begins, and where it stops for a fixed
  /// practice range. Only between recordings: a recording already under way
  /// was started from its own span, and the live cursor is counting from it.
  ///
  /// Kept inside the text the page shows: the start in one of its surahs, and
  /// a fixed end in that same surah.
  void setSpan(RecitationSpan span) {
    if (state.surahNumber == null || state.status == RecitationStatus.listening) return;
    final passage = state.passage;
    final section = passage.where((p) => p.surah == span.start.surah).firstOrNull ?? passage.first;
    final last = section.ayahs.isEmpty ? span.start.ayah : section.ayahs.last.number;
    final from = section.surah == span.start.surah ? span.start.ayah.clamp(1, last) : 1;
    final end = span.end;
    final to = end != null && end.surah == section.surah ? end.ayah.clamp(from, last) : null;
    emit(state.copyWith(span: RecitationSpan.inSurah(section.surah, fromAyah: from, toAyah: to)));
  }

  void reset() {
    // Whatever was being judged is no longer wanted; the socket closing also
    // tells its server not to store it.
    _run++;
    _opening++;
    _unjudged = null;
    _reattemptSessionId = null;
    _reattemptBase = null;
    unawaited(_closeLive());
    emit(const RecitationState());
  }

  @override
  Future<void> close() {
    unawaited(ScreenAwake.keep(false));
    _recorderSubscription?.cancel();
    _audioSubscription?.cancel();
    _positionSubscription?.cancel();
    _verdictSubscription?.cancel();
    _live?.close();
    _recorder.dispose();
    inputLevels.dispose();
    return super.close();
  }
}
