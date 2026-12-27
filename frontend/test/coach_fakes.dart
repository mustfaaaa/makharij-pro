import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/audio/voice_take.dart';
import 'package:frontend/models/coach.dart';
import 'package:frontend/models/tajweed_error.dart';
import 'package:frontend/services/coach_service.dart';

/// A microphone, a player and a server for the tests of Rattil's pages.
class FakeMic implements VoiceTake {
  bool allowed = true;
  int bytes = 32000;
  int opened = 0;

  /// Set to keep the microphone opening until the test lets it.
  Completer<void>? wait;
  void Function()? limit;
  @override
  Future<bool> start({
    required Duration limit,
    required void Function() onLimit,
    void Function(Uint8List chunk)? onSound,
  }) async {
    this.limit = onLimit;
    opened++;
    await wait?.future;
    return allowed;
  }

  @override
  Future<Uint8List> stop() async => Uint8List(bytes);
  @override
  Future<void> dispose() async {}
}

class FakePlayer implements ClipPlayer {
  int played = 0;
  final List<double> rates = [];

  /// Set to keep a clip going until the test ends it.
  Completer<void>? hold;
  @override
  double? position;
  @override
  Future<void> play(Uint8List clip, {double rate = 1}) async {
    played++;
    rates.add(rate);
    await hold?.future;
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

class FakeCoach implements CoachService {
  TeacherLesson given;
  final List<WordCheck> checks;
  final List<bool> again = [];
  final List<ExamAnswer> answers;
  final int questions;
  final List<String> clips = [];
  FakeCoach({this.given = twoWords, this.checks = const [], this.answers = const [], this.questions = 1});

  int _check = 0, _answer = 0;

  @override
  Future<TeacherLesson> lesson() async => given;
  LessonWord? forLetter;

  /// Set to keep the Qari's sound on its way until the test lets it.
  Completer<void>? loading;

  /// What [part] hands out, by "ayah:first".
  Map<String, RecitedPart> parts = {};

  @override
  Future<LessonWord?> wordWith(String letter) async => forLetter;
  @override
  Future<RecitedPart> part(String qariId, int surah, int ayah, {int first = 0}) async => parts['$ayah:$first']!;
  @override
  Future<WordCheck> checkWord(LessonWord word, Uint8List pcm, {bool again = false}) async {
    this.again.add(again);
    return checks[_check++];
  }

  @override
  Future<ExamTurn> question(int surah, {Iterable<int> asked = const []}) async => ExamTurn(
        total: questions,
        question: asked.length >= questions
            ? null
            : ExamQuestion(
                cue: AyahPart(ayah: asked.length + 1, first: 0, words: const ['قُلْ', 'هُوَ']),
                rest: AyahPart(ayah: asked.length + 1, first: 2, words: const ['ٱللَّهُ', 'أَحَدٌ', 'ٱلصَّمَدُ']),
              ),
      );
  @override
  Future<ExamAnswer> answer(int surah, AyahPart rest, Uint8List pcm) async => answers[_answer++];
  @override
  Future<Uint8List?> qari(String qariId, int surah, int ayah, int first, {int count = 1, bool shown = false}) async {
    clips.add('$qariId $surah:$ayah:$first+$count');
    await loading?.future;
    return Uint8List(8);
  }
}

const twoWords = TeacherLesson(
  kind: LessonKind.mistakes,
  left: 7,
  rule: TajweedErrorType.makhraj,
  ruleCount: 4,
  words: [
    LessonWord(surah: 1, ayah: 6, wordIndex: 1, word: 'ٱلصِّرَٰطَ', rule: TajweedErrorType.makhraj, letter: 'ص', said: 'س', times: 3),
    LessonWord(surah: 112, ayah: 1, wordIndex: 4, word: 'قُلْ', rule: TajweedErrorType.harakat, times: 1),
  ],
);

Future<void> showPage(WidgetTester tester, Widget screen, {Size size = const Size(390, 844), double text = 1}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: true, textScaler: TextScaler.linear(text)),
      child: screen,
    ),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> tapOn(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pump();
  await tester.pump();
}

/// Says something into the microphone and lets the answer come back.
Future<void> sayInto(WidgetTester tester, String button) async {
  await tapOn(tester, button);
  await tapOn(tester, 'Tap when done');
}
