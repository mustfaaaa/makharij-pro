import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/data/letter_facts.dart';
import 'package:frontend/features/ask_ai/presentation/coach/letter_pair_screen.dart';
import 'package:frontend/features/ask_ai/presentation/coach/letter_steps_screen.dart';
import 'package:frontend/features/qaida/data/qaida_content.dart';
import 'package:frontend/features/qaida/data/qaida_service.dart';
import 'package:frontend/models/coach.dart';
import 'package:frontend/models/sound_time.dart';
import 'package:frontend/services/letter_request.dart';
import 'package:frontend/shared/widgets/makhraj/makhraj_head.dart';

import 'coach_fakes.dart';

class _Qaida extends Fake implements QaidaService {
  final List<QaidaComparison> takes;
  final List<String> clips = [];
  final List<String> said = [];
  bool recordings;
  _Qaida({this.takes = const [], this.recordings = true});

  @override
  bool get audioKnown => true;
  @override
  bool hasAudio(QaidaItem item) => recordings;
  @override
  Future<Uint8List?> clip(QaidaItem item) async {
    clips.add(item.id);
    return Uint8List(8);
  }

  @override
  Future<List<SoundTime>> times(QaidaItem item) async => const [];
  @override
  Future<QaidaComparison> compare(QaidaItem item, Uint8List pcm) async {
    said.add(item.id);
    return takes[said.length - 1];
  }
}

QaidaComparison _took({bool compared = true, bool passed = false, String? reason, String? message}) =>
    QaidaComparison(compared: compared, passed: passed, passMark: 0.6, reason: reason, message: message);

final _content = QaidaContent([
  for (final s in (jsonDecode(File('assets/qaida/qaida.json').readAsStringSync()) as Map)['stages'] as List)
    QaidaStage.fromJson(s as Map<String, dynamic>),
]);

const _word = LessonWord(surah: 1, ayah: 6, wordIndex: 1, word: 'ٱلصِّرَٰطَ', letter: 'ص');

void main() {
  group('letters asked about', () {
    test('by name, by sign, in English and in Roman Urdu', () {
      for (final (asked, letters) in [
        ('What is the difference between saad and seen?', ['ص', 'س']),
        ('ص aur س mein kya farq hai', ['ص', 'س']),
        ('toa aur taa ka farq', ['ط', 'ت']),
        ('difference between bari hay and choti hay', ['ح', 'ه']),
        ('qaaf vs kaaf', ['ق', 'ك']),
        ('ain and hamza', ['ع', 'ء']),
        ('difference between haa and ain', ['ح', 'ع']),
        ('ک اور ق میں فرق', ['ك', 'ق']),
        ('how do I pronounce the letter daad', ['ض']),
        ('makhraj of ض', ['ض']),
      ]) {
        expect(lettersAskedAbout(asked), letters, reason: asked);
      }
    });

    test('a surah, a rule or an everyday word is not a letter', () {
      for (final asked in [
        'Qaf',
        'play surah Sad',
        'surah qaf by sudais',
        'what is noon sakin',
        'difference between ikhfa and idgham',
        'What is Makhraj?',
        'ya-sin',
        'main ne aaj parha',
        'What should I practise next?',
        'Al-Kahf 1-10',
      ]) {
        expect(lettersAskedAbout(asked), isEmpty, reason: asked);
      }
    });

    test('every letter has a place, a name and an item in the Qaida', () {
      for (final l in letterIds.keys) {
        expect(letterNames[l], isNotNull, reason: l);
        expect(makhrajOfLetter(l).name, isNotEmpty, reason: l);
        expect(qaidaStepsFor(_content, l), hasLength(greaterThanOrEqualTo(2)), reason: l);
      }
      expect(makhrajOfLetter('و').id, 'ash_shafatain');
    });

    test('what is told apart', () {
      expect([for (final c in contrastOf('ص', 'س')) (c.about, c.same)], [('Where', true), ('Weight', false)]);
      expect([for (final c in contrastOf('ط', 'ت')) c.about], ['Where', 'Weight', 'Breath']);
      expect(contrastOf('ح', 'ه').single.same, isFalse);
      expect(contrastInWords('ص', 'س'), contains('ص is heavy'));
      expect(contrastInWords('س', 'ص'), contains('ص is heavy'));
      // Every pair on offer differs in something.
      for (final (a, b) in similarLetters) {
        expect(contrastOf(a, b).where((c) => !c.same), isNotEmpty, reason: '$a $b');
      }
    });
  });

  group('two letters', () {
    testWidgets('a drawing for each, and tapping one plays it', (tester) async {
      final qaida = _Qaida(), player = FakePlayer();
      await showPage(tester, LetterPairScreen(qaida: qaida, content: _content, mic: FakeMic(), player: player));
      expect(find.byType(MakhrajHead), findsNWidgets(2));
      expect(find.text('Where: the same'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(RegExp('^Seen, hear the Qari')));
      await tester.pump();
      await tester.pump();
      expect(qaida.clips, ['harakaat-seen']);
      expect(player.played, 1);
    });

    testWidgets('says the letter chosen, and is told which it was', (tester) async {
      final qaida = _Qaida(takes: [_took(message: 'ص was heard as س.'), _took(passed: true), _took(compared: false, reason: 'unsure')]);
      await showPage(tester, LetterPairScreen(qaida: qaida, content: _content, mic: FakeMic(), player: FakePlayer()));
      final button = find.textContaining('Say  ');
      for (final line in ['ص was heard as س.', 'That was ص.', 'I could not tell for sure. Say it once more, clearly.']) {
        await tester.tap(button);
        await tester.pump();
        await tapOn(tester, 'Tap when done');
        expect(find.text(line), findsOneWidget);
      }
      expect(qaida.said, ['harakaat-saad', 'harakaat-saad', 'harakaat-saad']);
    });

    testWidgets('another pair, and the hamza is said on its alif', (tester) async {
      final qaida = _Qaida();
      await showPage(tester, LetterPairScreen(first: 'ع', second: 'ء', qaida: qaida, content: _content, mic: FakeMic(), player: FakePlayer()));
      await tester.tap(find.bySemanticsLabel(RegExp('^Hamzah, hear the Qari')));
      await tester.pump();
      expect(qaida.clips, ['harakaat-alif']);
      await tester.tap(find.byTooltip('Taa (heavy) and Taa'));
      await tester.pump();
      expect(find.text('Breath'), findsOneWidget);
    });
  });

  group('a letter in steps', () {
    testWidgets('from the Qaida to the word it went wrong in', (tester) async {
      final qaida = _Qaida(takes: [_took(passed: true), _took(passed: true), _took(passed: true)]);
      final coach = FakeCoach(checks: const [WordCheck(WordOutcome.right)]);
      await showPage(tester, LetterStepsScreen(letter: 'ص', word: _word, service: coach, qaida: qaida, content: _content, mic: FakeMic(), player: FakePlayer()));
      expect(find.textContaining('ص in 4 steps'), findsOneWidget);
      for (final caption in ['The letter by its name', 'With zabar, zer and pesh', 'With jazm: no vowel of its own']) {
        expect(find.text(caption), findsOneWidget);
        expect(find.byType(MakhrajHead), findsOneWidget);
        await sayInto(tester, 'Say it');
        expect(find.text('That was right.'), findsOneWidget);
        await tapOn(tester, 'Next step');
      }
      expect(find.text(_word.word), findsOneWidget);
      await sayInto(tester, 'Say it');
      await tapOn(tester, 'Finish');
      expect(find.text('4 of 4 steps right'), findsOneWidget);
      expect(qaida.said, ['mufradaat-saad', 'harakaat-saad', 'jazm-saad']);
    });

    testWidgets('without the recordings it says so', (tester) async {
      await showPage(tester, LetterStepsScreen(letter: 'ص', service: FakeCoach(), qaida: _Qaida(recordings: false), content: _content, mic: FakeMic(), player: FakePlayer()));
      expect(find.textContaining('could not be reached'), findsOneWidget);
    });
  });

  testWidgets('the new pages fit a narrow phone with large text', (tester) async {
    const size = Size(320, 640);
    await showPage(tester, LetterPairScreen(qaida: _Qaida(), content: _content, mic: FakeMic(), player: FakePlayer()), size: size, text: 1.3);
    expect(tester.takeException(), isNull);
    await showPage(tester, LetterStepsScreen(letter: 'ض', word: _word, service: FakeCoach(), qaida: _Qaida(), content: _content, mic: FakeMic(), player: FakePlayer()), size: size, text: 1.3);
    expect(tester.takeException(), isNull);
  });
}
