import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/ask_ai/presentation/coach/coach_parts.dart';
import 'package:frontend/features/ask_ai/presentation/coach/examiner_screen.dart';
import 'package:frontend/features/ask_ai/presentation/coach/teacher_screen.dart';
import 'package:frontend/models/coach.dart';
import 'package:frontend/models/tajweed_error.dart';
import 'package:frontend/services/coach_service.dart';
import 'package:frontend/shared/widgets/makhraj/makhraj_head.dart';
import 'package:frontend/shared/widgets/voice_wave.dart';
import 'package:frontend/shared/ui/mushaf_text.dart';

import 'coach_fakes.dart';

const _right = WordCheck(WordOutcome.right);
const _notYet = WordCheck(WordOutcome.notYet, message: 'ص was heard as س.', rule: TajweedErrorType.makhraj);
const _hint = WordCheck(WordOutcome.unsure, message: 'The madd was short.', rule: TajweedErrorType.madd);

void main() {
  group('Ustad', () {
    testWidgets('begins by itself: what it remembers, the word, and the Qari saying it', (tester) async {
      final service = FakeCoach(), player = FakePlayer();
      await showPage(tester, TeacherScreen(service: service, mic: FakeMic(), player: player));
      expect(find.textContaining('7 words from your recitations are still to put right, 4 of them for makhraj'), findsOneWidget);
      expect(find.text('ٱلصِّرَٰطَ'), findsOneWidget);
      expect(find.textContaining('Flagged 3 times: ص was heard as س'), findsOneWidget);
      expect(service.clips, ['alafasy 1:6:1+1']);
      expect(player.played, 1);
    });

    testWidgets('a word of the Quran has the Qari\'s voice before it, and no drawing', (tester) async {
      await showPage(tester, TeacherScreen(service: FakeCoach(), mic: FakeMic(), player: FakePlayer()));
      expect(find.byType(VoiceWave), findsOneWidget);
      expect(find.byType(MakhrajHead), findsNothing);
      expect(find.textContaining('tongue tip by the lower front teeth'), findsOneWidget);
    });

    testWidgets('a right word opens the next, and the end counts them', (tester) async {
      final service = FakeCoach(checks: [_right, _right]);
      await showPage(tester, TeacherScreen(service: service, mic: FakeMic(), player: FakePlayer()));
      await sayInto(tester, 'Say it');
      expect(find.text('That was right.'), findsOneWidget);
      await tapOn(tester, 'Next word');
      expect(find.text(mushaf('قُلْ')), findsOneWidget);
      await sayInto(tester, 'Say it');
      await tapOn(tester, 'Finish');
      expect(find.text('2 of 2 words right'), findsOneWidget);
    });

    testWidgets('a word that is not right yet is played again, and left after three tries', (tester) async {
      final player = FakePlayer();
      await showPage(tester, TeacherScreen(service: FakeCoach(checks: [_notYet, _notYet, _notYet]), mic: FakeMic(), player: player));
      await sayInto(tester, 'Say it');
      expect(find.textContaining('ص was heard as س. Listen to the Qari'), findsOneWidget);
      expect(player.played, 2);
      await sayInto(tester, 'Say it again');
      await sayInto(tester, 'Say it again');
      expect(find.textContaining('another day'), findsOneWidget);
      expect(find.text('Next word'), findsOneWidget);
    });

    testWidgets('a take it could not judge is not a miss, and is never called wrong', (tester) async {
      const unsure = WordCheck(WordOutcome.unsure), other = WordCheck(WordOutcome.another);
      await showPage(tester, TeacherScreen(service: FakeCoach(checks: [unsure, other, unsure, unsure]), mic: FakeMic(), player: FakePlayer()));
      await sayInto(tester, 'Say it');
      expect(find.textContaining('could not tell'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        await sayInto(tester, 'Say it again');
      }
      expect(find.text('Next word'), findsNothing);
      expect(find.text('Say it again'), findsOneWidget);
      expect(find.textContaining('rong'), findsNothing);
    });

    testWidgets('after a hint about length the next take is sent as a second try', (tester) async {
      final service = FakeCoach(checks: [_hint, _right]);
      await showPage(tester, TeacherScreen(service: service, mic: FakeMic(), player: FakePlayer()));
      await sayInto(tester, 'Say it');
      expect(find.textContaining('Almost. The madd was short.'), findsOneWidget);
      await sayInto(tester, 'Say it again');
      expect(service.again, [false, true]);
    });

    testWidgets('no microphone, or half a second of nothing, says so and sends nothing', (tester) async {
      final service = FakeCoach(), mic = FakeMic()..allowed = false;
      await showPage(tester, TeacherScreen(service: service, mic: mic, player: FakePlayer()));
      await tapOn(tester, 'Say it');
      expect(find.textContaining('Allow the microphone'), findsOneWidget);
      mic
        ..allowed = true
        ..bytes = 100;
      await sayInto(tester, 'Say it');
      expect(find.textContaining('too short'), findsOneWidget);
      expect(service.again, isEmpty);
    });

    testWidgets('a take left running ends by itself', (tester) async {
      final mic = FakeMic();
      await showPage(tester, TeacherScreen(service: FakeCoach(checks: [_right]), mic: mic, player: FakePlayer()));
      await tapOn(tester, 'Say it');
      mic.limit!();
      await tester.pump();
      await tester.pump();
      expect(find.text('That was right.'), findsOneWidget);
    });

    testWidgets('someone with nothing to put right is given hard letters', (tester) async {
      const lesson = TeacherLesson(kind: LessonKind.starter, words: [LessonWord(surah: 1, ayah: 2, wordIndex: 0, word: 'ٱلْحَمْدُ', letter: 'ح')]);
      await showPage(tester, TeacherScreen(service: FakeCoach(given: lesson, checks: [_right]), mic: FakeMic(), player: FakePlayer()));
      expect(find.textContaining('we start with 1 word'), findsOneWidget);
      expect(find.textContaining('For the letter ح'), findsOneWidget);
    });

    test('a first lesson does not speak of mistakes nobody made', () {
      const lesson = TeacherLesson(kind: LessonKind.starter, words: [LessonWord(surah: 1, ayah: 1, wordIndex: 0, word: 'x', letter: 'ح')]);
      expect(greetingFor(lesson), isNot(contains('still')));
      expect(reasonFor(lesson.words.first), 'For the letter ح');
    });
  });

  group('Mumtahin', () {
    Future<void> begin(WidgetTester tester, CoachService service) async {
      await showPage(tester, ExaminerScreen(service: service, qariId: 'yasser_ad_dussary', mic: FakeMic(), player: FakePlayer()));
      await tapOn(tester, 'Al-Ikhlas');
    }

    testWidgets('the chosen Qari begins, and the rest of the ayah stays covered', (tester) async {
      final service = FakeCoach();
      await begin(tester, service);
      expect(service.clips, ['yasser_ad_dussary 112:1:0+2']);
      expect(find.text('هُوَ'), findsOneWidget);
      expect(find.text('أَحَدٌ'), findsNothing);
      expect(find.bySemanticsLabel('3 covered words'), findsOneWidget);
    });

    testWidgets('a word left out is named, and the count is of the first try', (tester) async {
      final service = FakeCoach(answers: const [
        ExamAnswer(words: [Recalled.said, Recalled.missed, Recalled.said]),
        ExamAnswer(words: [Recalled.said, Recalled.said, Recalled.said]),
      ]);
      await begin(tester, service);
      await sayInto(tester, 'Go on from here');
      expect(find.textContaining('One word was not heard'), findsOneWidget);
      expect(find.bySemanticsLabel('أَحَدٌ, not heard'), findsOneWidget);
      await sayInto(tester, 'Say it again from memory');
      expect(find.text('Every word was there.'), findsOneWidget);
      await tapOn(tester, 'Finish');
      expect(find.text('2 of 3 words remembered'), findsOneWidget);
    });

    testWidgets('asking to see the words counts them as not remembered', (tester) async {
      await begin(tester, FakeCoach());
      await tapOn(tester, 'Show me the words');
      expect(find.text('أَحَدٌ'), findsOneWidget);
      await tapOn(tester, 'Finish');
      expect(find.text('0 of 3 words remembered'), findsOneWidget);
    });

    testWidgets('each question is another ayah, and the count runs on', (tester) async {
      const all = ExamAnswer(words: [Recalled.said, Recalled.said, Recalled.said]);
      await begin(tester, FakeCoach(questions: 2, answers: const [all, all]));
      await sayInto(tester, 'Go on from here');
      await tapOn(tester, 'Next');
      expect(find.text('Ayah 2'), findsOneWidget);
      expect(find.text('أَحَدٌ'), findsNothing);
      await sayInto(tester, 'Go on from here');
      await tapOn(tester, 'Finish');
      expect(find.text('6 of 6 words remembered'), findsOneWidget);
    });

    testWidgets('the next question is begun by the Qari, also when he was still at the last one', (tester) async {
      final service = FakeCoach(questions: 3), player = FakePlayer()..hold = Completer<void>();
      await showPage(tester, ExaminerScreen(service: service, mic: FakeMic(), player: player));
      await tester.tap(find.text('Al-Fatihah'));
      await tester.pump();
      await tester.pump();
      expect(player.played, 1);
      await tester.tap(find.text('Show me the words'));
      await tester.pump();
      await tester.tap(find.text('Next'));
      await tester.pump();
      await tester.pump();
      expect(service.clips, hasLength(2));
      expect(player.played, 2);
      // What the first one leaves behind does not end the second.
      expect(find.text('The Qari recites'), findsOneWidget);
    });

    testWidgets('tapping twice opens the microphone once', (tester) async {
      final mic = FakeMic()..wait = Completer<void>();
      await showPage(tester, ExaminerScreen(service: FakeCoach(), mic: mic, player: FakePlayer()));
      await tester.tap(find.text('Al-Fatihah'));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.text('Go on from here'));
      await tester.tap(find.text('Go on from here'));
      await tester.pump();
      expect(mic.opened, 1);
      mic.wait!.complete();
      await tester.pump();
      expect(find.text('Tap when done'), findsOneWidget);
    });

    testWidgets('silence is not an answer', (tester) async {
      await begin(tester, FakeCoach(answers: const [ExamAnswer(message: 'Nothing was heard.')]));
      await sayInto(tester, 'Go on from here');
      expect(find.text('Nothing was heard.'), findsOneWidget);
      expect(find.text('أَحَدٌ'), findsNothing);
      expect(find.text('Go on from here'), findsOneWidget);
    });

    test('what is said about an answer', () {
      const w = ['a', 'b', 'c'];
      expect(remarkOn(const [Recalled.said, Recalled.unclear, Recalled.said], w).$1, contains('Nothing was left out'));
      expect(remarkOn(const [Recalled.missed, Recalled.missed, Recalled.missed], w).$1, contains('could not match'));
      expect(remarkOn(const [Recalled.said, Recalled.missed, Recalled.missed], w).$2, LineTone.again);
    });
  });

  testWidgets('both pages fit a narrow phone with large text', (tester) async {
    await showPage(tester, TeacherScreen(service: FakeCoach(checks: [_notYet]), mic: FakeMic(), player: FakePlayer()), size: const Size(320, 640), text: 1.3);
    await sayInto(tester, 'Say it');
    expect(tester.takeException(), isNull);
    await showPage(tester, ExaminerScreen(service: FakeCoach(), mic: FakeMic(), player: FakePlayer()), size: const Size(320, 640), text: 1.3);
    await tester.ensureVisible(find.text('Al-Ikhlas'));
    await tester.pump();
    await tapOn(tester, 'Al-Ikhlas');
    expect(find.text('Go on from here'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
