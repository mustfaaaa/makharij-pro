// Starting, leaving and judging a recitation, and putting its words right.
import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/app/cubit/hasanah_cubit.dart';
import 'package:frontend/app/cubit/quran_script_cubit.dart';
import 'package:frontend/app/cubit/verse_text_size_cubit.dart';
import 'package:frontend/dummy/dummy_surahs.dart';
import 'package:frontend/features/quran/presentation/screens/surah_details_screen.dart';
import 'package:frontend/features/quran/presentation/widgets/mushaf_paragraph.dart';
import 'package:frontend/features/recitation/presentation/bloc/recitation_cubit.dart';
import 'package:frontend/features/recitation/presentation/bloc/recitation_state.dart';
import 'package:frontend/features/recitation/presentation/screens/processing_screen.dart';
import 'package:frontend/features/recitation/presentation/screens/result_screen.dart';
import 'package:frontend/features/recitation/presentation/widgets/try_word_again_button.dart';
import 'package:frontend/models/reattempt_outcome.dart';
import 'package:frontend/models/recitation_span.dart';
import 'package:frontend/models/session_result.dart';
import 'package:frontend/models/tajweed_error.dart';
import 'package:frontend/models/word_verdict.dart';
import 'package:frontend/services/live_recitation_channel.dart';
import 'package:frontend/services/quran_script_repository.dart';
import 'package:frontend/services/quran_text_repository.dart';
import 'package:frontend/services/rattil_request_parser.dart';
import 'package:frontend/services/service_locator.dart';
import 'package:frontend/services/session_service.dart';
import 'package:frontend/theme/app_colors.dart';
import 'package:frontend/theme/tajweed_rule_style.dart';

class _Mic implements AudioRecorder {
  bool allowed = true;
  int opened = 0, stopped = 0;
  Completer<void>? wait;
  final states = StreamController<RecordState>.broadcast();

  @override
  Future<bool> hasPermission({bool request = true}) async {
    await wait?.future;
    return allowed;
  }

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    opened++;
    return const Stream.empty();
  }

  @override
  Stream<RecordState> onStateChanged() => states.stream;

  @override
  Future<String?> stop() async {
    stopped++;
    return null;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoServer extends LiveRecitationChannel {
  @override
  Future<bool> connect({required RecitationSpan span, String? recitationId}) async => false;
}

class _Reciting extends RecitationCubit {
  final _Mic mic;
  _Reciting(this.mic) : super(recorder: mic, channel: _NoServer.new);

  int judged = 0;
  void show(RecitationState next) => emit(next);

  void at(int surah, int ayah, int word) => emit(state.copyWith(
        status: RecitationStatus.listening,
        liveConnected: true,
        livePosition: LivePosition(surah: surah, ayah: ayah, wordIndex: word, globalIndex: word),
      ));

  @override
  Future<void> stopAndProcess() async {
    judged++;
    emit(state.copyWith(status: RecitationStatus.processing));
  }
}

WordVerdict _word(int ayah, int index, String word, {bool flagged = false, bool recited = true}) => WordVerdict(
      ayahNumber: ayah,
      wordIndex: index,
      word: word,
      startSec: index.toDouble(),
      endSec: index + 0.5,
      distance: 0,
      confidence: 1,
      recited: recited,
      flagged: flagged,
      reviewStatus: flagged ? 'confirmed_error' : 'correct',
      countsTowardScore: true,
      durationEvidence: null,
      evidenceCount: 1,
      errorType: flagged ? TajweedErrorType.madd : null,
      explanation: flagged ? 'The madd was cut short.' : null,
    );

SessionResult _result({bool mistake = false}) => SessionResult(
      id: 'session-1',
      surahName: 'Al-Ikhlas',
      surahNumber: 112,
      dateTime: DateTime(2026, 12, 23),
      accuracyScore: 100,
      wordsJudged: 4,
      duration: const Duration(seconds: 5),
      errors: [
        if (mistake)
          const TajweedError(word: 'هُوَ', ayahNumber: 1, type: TajweedErrorType.madd, explanation: 'The madd was cut short.'),
      ],
      wordVerdicts: [_word(1, 4, 'قُلْ'), _word(1, 5, 'هُوَ', flagged: mistake)],
      wordsRecited: 2,
      totalWords: 2,
      audioPcm: Uint8List(320000),
      fromAyah: 1,
      toAyah: 4,
    );

ReattemptOutcome _outcome({required bool right, Uint8List? take}) => ReattemptOutcome.fromJson({
      'corrected': [
        if (right) {'ayahNumber': 1, 'wordIndex': 5, 'word': 'هُوَ', 'startSec': 0.2, 'endSec': 0.7},
      ],
      'still_wrong': [
        if (!right)
          {'ayahNumber': 1, 'wordIndex': 5, 'word': 'هُوَ', 'errorType': 'ghunnah', 'explanation': 'A ghunnah was added.'},
      ],
      'accuracy_score': right ? 1.0 : 0.5,
      'words_correct': right ? 2 : 1,
      'words_recited': 2,
      'words_judged': 2,
    }, take: take);

void main() {
  void Function(FlutterErrorDetails)? report;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['xyz.luan/audioplayers.global', 'xyz.luan/audioplayers', 'com.llfbandit.record/messages']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    SharedPreferences.setMockInitialValues({});
    await Services.prefs.load();
    await QuranScriptRepository.instance.ensureLoaded();
  });

  /// Everything the pages ask for, with [home] on a router that notes where
  /// they go.
  Future<List<String>> open(WidgetTester tester, RecitationCubit cubit, Widget home) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    // No audio plugin here: the pages show their text without it.
    final before = report = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exception is! MissingPluginException) before?.call(details);
    };
    addTearDown(() => FlutterError.onError = before);
    final went = <String>[];
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => home)],
      errorBuilder: (_, state) {
        if (went.lastOrNull != '${state.uri}') went.add('${state.uri}');
        return const Scaffold(body: Text('elsewhere'));
      },
    );
    await runZonedGuarded(() => tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider<RecitationCubit>.value(value: cubit),
        BlocProvider(create: (_) => VerseTextSizeCubit()),
        BlocProvider(create: (_) => QuranScriptCubit()),
        BlocProvider(create: (_) => HasanahCubit(authUids: const Stream.empty(), currentUid: () => null)),
      ],
      child: MaterialApp.router(routerConfig: router),
    )), (error, _) {
      if (error is! FirebaseException) throw error;
    });
    return went;
  }

  Future<void> settle(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 60 && !ready(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(ready(), isTrue);
  }

  Future<void> close(WidgetTester tester, RecitationCubit cubit) async {
    await tester.pump(const Duration(seconds: 13));        // what was asked of a server that is not there
    await tester.pumpWidget(const SizedBox());
    await cubit.close();
    FlutterError.onError = report;
  }

  group('the microphone', () {
    Future<_Reciting> ready(_Mic mic) async {
      final cubit = _Reciting(mic);
      await cubit.beginSession(112);
      return cubit;
    }

    test('is opened once, however often it is tapped', () async {
      final mic = _Mic()..wait = Completer();
      final cubit = await ready(mic);
      final first = cubit.startListening();
      final second = cubit.startListening();
      expect(cubit.state.starting, isTrue);
      mic.wait!.complete();
      await Future.wait([first, second]);
      expect(mic.opened, 1);
      expect(cubit.state.status, RecitationStatus.listening);
      expect(cubit.state.starting, isFalse);
      await cubit.close();
    });

    test('stays closed when the reciter left while it was opening', () async {
      final mic = _Mic()..wait = Completer();
      final cubit = await ready(mic);
      final opening = cubit.startListening();
      await cubit.cancelListening();
      mic.wait!.complete();
      await opening;
      expect(mic.opened, 0);
      expect(cubit.state.status, isNot(RecitationStatus.listening));
      expect(cubit.state.starting, isFalse);
      await cubit.close();
    });

    test('says so when it is not allowed', () async {
      final cubit = await ready(_Mic()..allowed = false);
      await cubit.startListening();
      expect(cubit.state.status, RecitationStatus.error);
      expect(cubit.state.errorMessage, contains('not allowed'));
      await cubit.close();
    });

    test('is noticed when a call takes it', () async {
      final mic = _Mic();
      final cubit = await ready(mic);
      await cubit.startListening();
      mic.states.add(RecordState.pause);
      await Future<void>.delayed(Duration.zero);
      expect(cubit.state.interrupted, isTrue);
      await cubit.close();
    });
  });

  test('a word first marked wrong and then found right is a different state', () {
    LiveAyahVerdicts said(bool right) =>
        LiveAyahVerdicts(surah: 112, ayah: 1, correctByWord: {5: right}, ruleByWord: const {});
    const state = RecitationState();
    expect(
      state.copyWith(liveVerdicts: {(112, 1): said(false)}),
      isNot(state.copyWith(liveVerdicts: {(112, 1): said(true)})),
    );
  });

  group('the reading page', () {
    testWidgets('tells the reciter why nothing is recorded', (tester) async {
      final cubit = _Reciting(_Mic()..allowed = false);
      await open(tester, cubit, const SurahDetailsScreen(surahNumber: 112));
      await settle(tester, () => find.byType(MushafParagraph).evaluate().isNotEmpty);
      await tester.tap(find.byIcon(Icons.mic_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('not allowed'), findsOneWidget);
      await close(tester, cubit);
    });

    testWidgets('the last ayah on its own stops at that ayah', (tester) async {
      final cubit = _Reciting(_Mic());
      await open(tester, cubit, const SurahDetailsScreen(surahNumber: 112, initialFromAyah: 4, initialToAyah: 4));
      await settle(tester, () => cubit.state.ayahs.isNotEmpty && cubit.state.span?.start.ayah == 4);
      expect(cubit.state.span?.end?.ayah, 4);
      await close(tester, cubit);
    });

    testWidgets('only the page in front ends a fixed range, and only once', (tester) async {
      final cubit = _Reciting(_Mic());
      final went = await open(tester, cubit, const SurahDetailsScreen(surahNumber: 112, initialFromAyah: 4, initialToAyah: 4));
      await settle(tester, () => find.byType(MushafParagraph).evaluate().isNotEmpty);
      // "Try again" opens a second page of the same passage over the first.
      Navigator.of(tester.element(find.byType(SurahDetailsScreen))).push(MaterialPageRoute<void>(
          builder: (_) => const SurahDetailsScreen(surahNumber: 112, initialFromAyah: 4, initialToAyah: 4)));
      await tester.pump();
      await settle(tester, () => cubit.state.ayahs.isNotEmpty && cubit.state.span?.end?.ayah == 4);
      await tester.pump(const Duration(seconds: 1));
      final words = cubit.state.ayahs.last.arabicText.split(' ').length;
      cubit.at(112, 4, words - 1);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cubit.judged, 1);
      expect(went, hasLength(1));
      await close(tester, cubit);
    });

    testWidgets('a range does not end behind "Stop reciting?"', (tester) async {
      final cubit = _Reciting(_Mic());
      await open(tester, cubit, const SurahDetailsScreen(surahNumber: 112, initialFromAyah: 4, initialToAyah: 4));
      await settle(tester, () => find.byType(MushafParagraph).evaluate().isNotEmpty);
      final words = cubit.state.ayahs.last.arabicText.split(' ').length;
      cubit.at(112, 4, words - 2);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byTooltip('Back'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Stop reciting?'), findsOneWidget);
      cubit.at(112, 4, words - 1);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(cubit.judged, 0);
      await tester.tap(find.text('Keep reciting'));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Stop reciting?'), findsNothing);
      expect(cubit.judged, 1);
      await close(tester, cubit);
    });

    testWidgets('leaving the app has what was recited judged', (tester) async {
      final cubit = _Reciting(_Mic());
      await open(tester, cubit, const SurahDetailsScreen(surahNumber: 112));
      await settle(tester, () => find.byType(MushafParagraph).evaluate().isNotEmpty);
      cubit.at(112, 1, 5);
      await tester.pump(const Duration(milliseconds: 300));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(cubit.judged, 0);                       // a notification pulled down is not leaving
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(cubit.judged, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 300));
      await close(tester, cubit);
    });
  });

  testWidgets('Back on the checking page cancels the checking', (tester) async {
    final cubit = _Reciting(_Mic());
    cubit.show(const RecitationState(status: RecitationStatus.processing, surahNumber: 112));
    await open(tester, cubit, const ProcessingScreen(surahNumber: 112));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 300));
    expect(cubit.state.status, isNot(RecitationStatus.processing));
    await close(tester, cubit);
  });

  group('the result', () {
    Future<(_Reciting, List<String>)> results(WidgetTester tester, SessionResult result) async {
      final cubit = _Reciting(_Mic());
      cubit.show(RecitationState(
        status: RecitationStatus.result,
        surahNumber: 112,
        span: RecitationSpan.inSurah(112),
        result: result,
      ));
      final went = await open(tester, cubit, const ResultScreen(surahNumber: 112));
      await settle(tester, () => find.text('Try again').evaluate().isNotEmpty);
      await tester.pump(const Duration(seconds: 1));
      return (cubit, went);
    }

    testWidgets('"Try again" with nothing wrong is a new recitation', (tester) async {
      final (cubit, went) = await results(tester, _result());
      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(went.single, isNot(contains('session-1')));
      await close(tester, cubit);
    });

    testWidgets('"Try again" with a mistake improves the same one', (tester) async {
      final (cubit, went) = await results(tester, _result(mistake: true));
      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(went.single, contains('session-1'));
      await close(tester, cubit);
    });

    testWidgets('its words take ink in the order they were said, and then the mistake its mark', (tester) async {
      final cubit = _Reciting(_Mic());
      cubit.show(RecitationState(
        status: RecitationStatus.result,
        surahNumber: 112,
        span: RecitationSpan.inSurah(112),
        result: _result(mistake: true),
      ));
      await open(tester, cubit, const ResultScreen(surahNumber: 112));
      await settle(tester, () => find.byType(MushafParagraph).evaluate().isNotEmpty);
      final paragraph = find.byType(MushafParagraph).first;
      TextStyle styleOf(String letters) {
        final marks = RegExp('[^\u0621-\u064A]');
        final styles = <TextStyle>[];
        for (final e in find.descendant(of: paragraph, matching: find.byType(RichText)).evaluate()) {
          (e.widget as RichText).text.visitChildren((span) {
            if (span is TextSpan && (span.text ?? '').replaceAll(marks, '') == letters) styles.add(span.style!);
            return true;
          });
        }
        return styles.first;
      }

      Color ink(String word) => styleOf(word).color!;
      // "Qul", and "huwa" which was wrong.
      const qul = 'قل', huwa = 'هو';
      final resting = ink(qul);
      expect(ink(huwa), resting);
      expect(styleOf(huwa).decoration, isNot(TextDecoration.underline));
      var qulFirst = false;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        if (ink(qul) != resting && ink(huwa) == resting) qulFirst = true;
      }
      expect(qulFirst, isTrue);
      await tester.pump(const Duration(seconds: 1));
      expect(ink(qul), AppColors.textPrimary);
      expect(ink(huwa), TajweedRuleStyle.color(TajweedErrorType.madd));
      expect(styleOf(huwa).decoration, TextDecoration.underline);
      // Not again when something else on the page changes.
      cubit.show(cubit.state.copyWith());
      await tester.pump(const Duration(milliseconds: 50));
      expect(ink(huwa), TajweedRuleStyle.color(TajweedErrorType.madd));
      await close(tester, cubit);
    });

    testWidgets('a word put right stays right, and the open sheet says so', (tester) async {
      final (cubit, went) = await results(tester, _result(mistake: true));
      // The passage stands above the words to review: room for both.
      tester.view.physicalSize = const Size(390 * 3, 2400 * 3);
      await tester.pump(const Duration(milliseconds: 100));
      // Counted as a reader counts: "huwa" is the ayah's second word.
      expect(find.text('Ayah 1 · word 2'), findsOneWidget);
      await tester.tap(find.text('Ayah 1 · word 2'));
      await tester.pump(const Duration(milliseconds: 500));
      TryWordAgainButton button() => tester.widget(find.byType(TryWordAgainButton));

      button().onCompleted!(_outcome(right: false));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('A ghunnah was added.'), findsOneWidget);
      expect(find.text('The madd was cut short.'), findsNothing);

      button().onCompleted!(_outcome(right: true));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Put right'), findsOneWidget);
      // What "Try again" of the passage starts from.
      expect(cubit.state.result!.errors, isEmpty);
      expect(cubit.state.result!.wordVerdicts!.any((v) => v.flagged), isFalse);

      Navigator.of(tester.element(find.text('Put right'))).pop();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Every word you recited matched the expected recitation.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(went.single, isNot(contains('session-1')));
      await close(tester, cubit);
    });

    testWidgets('no words heard is not "every word matched"', (tester) async {
      final silent = SessionResult(
        id: 's', surahName: 'Al-Ikhlas', surahNumber: 112, dateTime: DateTime(2026), accuracyScore: 0, //
        wordsJudged: 0, duration: Duration.zero, errors: const [],
        wordVerdicts: [_word(1, 4, 'قُلْ', recited: false)], wordsRecited: 0, totalWords: 1,
      );
      final (cubit, _) = await results(tester, silent);
      expect(find.textContaining('No words of this passage were heard'), findsOneWidget);
      expect(find.textContaining('Every word you recited matched'), findsNothing);
      expect(find.textContaining('Nothing was flagged'), findsNothing);
      await close(tester, cubit);
    });
  });

  group('a word said again is heard back as it was said this time', () {
    final take = Uint8List(32000);
    WordVerdict huwa(ReattemptOutcome outcome) =>
        resultAfterReattempt(_result(mistake: true), outcome).wordVerdicts!.last;

    test('at its place in a longer take', () {
      final word = huwa(_outcome(right: true, take: take));
      expect((word.startSec, word.endSec), (0.2, 0.7));
      expect(word.take, same(take));
    });

    test('and nothing changes for a word that was not said again', () {
      final first = resultAfterReattempt(_result(mistake: true), _outcome(right: true, take: take)).wordVerdicts!.first;
      expect(first.take, isNull);
      expect(first.startSec, 4);
    });
  });

  group('where to recite again to', () {
    SessionResult to(int? end, {int? endSurah}) => SessionResult(
          id: 's', surahName: 'x', surahNumber: 112, dateTime: DateTime(2026), accuracyScore: 0, //
          duration: Duration.zero, errors: const [], fromAyah: 2, toAyah: end, endSurah: endSurah,
        );
    test('stops where it stopped', () => expect(to(3).practiceEnd, 3));
    test('runs on when it reached the end of the surah', () => expect(to(4).practiceEnd, isNull));
    test('and when it ran on past it', () => expect(to(2, endSurah: 114).practiceEnd, isNull));
  });

  test('words are counted without pause signs or an opening Basmala', () async {
    final ikhlas = await QuranTextRepository.instance.ayahsForSurah(112);
    expect(wordNumber(112, ikhlas.first, 4), 1);
    final baqarah = await QuranTextRepository.instance.ayahsForSurah(2);
    final second = baqarah[1];
    final words = second.arabicText.split(' ');
    final sign = words.indexWhere((w) => w.runes.every(QuranTextRepository.isMark));
    expect(sign, greaterThan(0), reason: '2:2 has pause signs');
    expect(wordNumber(2, second, sign + 1), sign + 1);
  });

  test('the quarter sign is written once', () {
    final written = jsonEncode([
      for (final script in ['u', 'n']) script,
    ]);
    expect(written, isNotEmpty);
    var signs = 0;
    for (final surah in dummySurahs) {
      for (var ayah = 1; ayah <= surah.ayahCount; ayah++) {
        final words = QuranScriptRepository.instance.ayah(surah.number, ayah, QuranScriptCubit().state)?.words ?? const [];
        final count = '۞'.allMatches(words.join(' ')).length;
        expect(count, lessThanOrEqualTo(1), reason: '${surah.number}:$ayah');
        signs += count;
      }
    }
    expect(signs, 199);
  });

  group('searching the surahs', () {
    List<int> found(String typed) => [for (final s in searchSurahs(dummySurahs, typed)) s.number];
    for (final (typed, number) in [
      ('al baqarah', 2), ('Baqara', 2), ('yasin', 36), ('yaseen', 36), ('ya sin', 36), ('rehman', 55), //
      ('Al-Mulk', 67), ('surah kahf', 18), ('the cow', 2), ('البقرة', 2), ('يس', 36), ('۱۱۲', 112), ('kausar', 108),
    ]) {
      test('"$typed"', () => expect(found(typed), contains(number)));
    }
    test('a number is that surah only', () => expect(found('2'), [2]));
    test('nothing typed is all of them', () => expect(found(' '), hasLength(114)));
    test('nonsense is none', () => expect(found('xqzw'), isEmpty));
  });
}
