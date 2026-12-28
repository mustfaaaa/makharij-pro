// The Noorani Qaida: its bundled lessons, the rule that opens them in order,
// and the head diagram that shows where each letter is made.
import 'package:audioplayers/audioplayers.dart' show BytesSource;
import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/core/audio/voice_take.dart';
import 'package:frontend/data/makharij.dart';
import 'package:frontend/features/qaida/data/qaida_content.dart';
import 'package:frontend/features/qaida/data/qaida_service.dart';
import 'package:frontend/features/qaida/presentation/widgets/qaida_result.dart';
import 'package:frontend/shared/widgets/makhraj/makhraj_head.dart';
import 'package:frontend/shared/widgets/makhraj/spoken_word.dart';
import 'package:frontend/theme/app_theme.dart';

import 'silent_player.dart';

Map<String, dynamic> _answer({bool passed = false, String? message, String? reason}) => {
      'compared': reason == null,
      'reason': reason,
      'message': message,
      'similarity': reason != null ? null : (passed ? 1.0 : 0.5),
      'passed': passed,
      'pass_mark': 0.7,
      if (reason == null) 'letters': {'heard': passed ? 6 : 3, 'expected': 6, 'of': 'sounds'},
      if (reason == null) 'envelopes': {'reference': [0.2, 0.9, 0.4], 'attempt': [0.3, 0.8, 0.5]},
    };

Future<void> _show(WidgetTester tester, Map<String, dynamic> answer) => tester.pumpWidget(MaterialApp(
    theme: AppTheme.build(),
    home: Scaffold(body: Padding(padding: const EdgeInsets.all(20), child: QaidaResult(result: QaidaComparison.fromJson(answer))))));

void main() {
  group('the result of a take', () {
    testWidgets('names the sound that was heard as another, and shows no percentage', (tester) async {
      await _show(tester, _answer(message: 'ص was heard as س.'));
      expect(find.text('Not yet'), findsOneWidget);
      expect(find.text('ص was heard as س.'), findsOneWidget);
      expect(find.text('Heard 3 of 6 sounds.'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('says a right take was said right', (tester) async {
      await _show(tester, _answer(passed: true));
      expect(find.text('Said right'), findsOneWidget);
      expect(find.text('Not yet'), findsNothing);
    });

    testWidgets('asks again when a sound could not be told, without calling it wrong', (tester) async {
      await _show(tester, _answer(reason: 'unsure', message: 'Not sure about ص. Say it once more, clearly.'));
      expect(find.text('Not sure about ص. Say it once more, clearly.'), findsOneWidget);
      expect(find.text('Not yet'), findsNothing);
      expect(find.textContaining('Heard'), findsNothing);
    });
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  late QaidaContent content;
  setUpAll(() async => content = await QaidaContent.load());
  final service = QaidaService.instance;

  group('lessons', () {
    test('load in the order of the book, every item written and unique', () {
      expect(content.stages, hasLength(5));
      expect(content.lessons.first.id, 'mufradaat');
      expect(content.lessons.first.items, hasLength(29));
      final ids = <String>{};
      for (final lesson in content.lessons) {
        expect(lesson.items, isNotEmpty, reason: lesson.id);
        for (final item in lesson.items) {
          expect(ids.add(item.id), isTrue, reason: 'duplicate ${item.id}');
          expect(item.text.trim(), isNotEmpty, reason: item.id);
          // Pause marks belong to a running ayah, never to a word taken out of it.
          expect(RegExp('[ۖ-ۜ]').hasMatch(item.text), isFalse, reason: item.id);
        }
      }
    });

    test('every makhraj an item names is one the diagram can draw', () {
      for (final item in content.lessons.expand((l) => l.items)) {
        for (final id in item.makhraj) {
          expect(makharij.containsKey(id), isTrue, reason: '${item.id} names $id');
        }
        if (item.rule != null && item.rule != 'izhar') {
          expect(MakhrajSceneCaption.forRule(item.rule), isNotNull, reason: '${item.id} rule ${item.rule}');
        }
      }
    });

    test('a single letter is shown said as its name is written, with no hamza after baa or taa', () {
      for (final item in content.lesson('mufradaat')!.items) {
        String letters(String text) => spokenSounds(text).map((s) => s.letter).join(' ');
        expect(spokenSounds(item.text).map((s) => s.letter).join(' '), letters(item.nameAr!), reason: item.id);
        final hamzas = spokenSounds(item.text).where((s) => s.letter == 'ء').length;
        expect(hamzas, item.id == 'mufradaat-alif' ? 1 : 0, reason: item.id);
      }
    });

    test('every item of every lesson can be shown said, sound by sound', () {
      final items = content.lessons.expand((l) => l.items).toList();
      expect(content.lessons, hasLength(24));
      expect(items, hasLength(347));
      for (final item in items) {
        final sounds = spokenSounds(item.text, quran: item.quran != null, reading: item.reading);
        expect(sounds, isNotEmpty, reason: item.id);
        for (final s in sounds) {
          expect(makharij.containsKey(s.makhraj), isTrue, reason: '${item.id}: $s at ${s.makhraj}');
        }
      }
    });
  });

  group('writing', () {
    test('khari zer and ulta pesh drills are set in a font that draws them', () {
      final khari = content.lesson('khari')!;
      // The Hafs font draws U+0656 as two zer and U+0657 as a tanween, so every
      // standing-vowel drill must leave it; no other drill may.
      expect(khari.items.every((i) => i.usesStandingMarks), isTrue);
      for (final lesson in content.lessons.where((l) => l.id != 'khari')) {
        for (final item in lesson.items.where((i) => i.quran == null)) {
          expect(item.usesStandingMarks, isFalse, reason: item.id);
        }
      }
      // A Quran word keeps the Hafs font: there U+0656/U+0657 are its own tanween.
      final quranWords = content.lessons.expand((l) => l.items).where((i) => i.quran != null);
      expect(quranWords.where((i) => i.usesStandingMarks), isEmpty);
    });

    test('a clip is played as the type its bytes are', () {
      expect(audioMimeType([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVE'.codeUnits]), 'audio/wav');
      expect(audioMimeType([0, 0, 0, 0x20, ...'ftypM4A '.codeUnits]), 'audio/mp4');
      expect(audioMimeType([...'ID3'.codeUnits, 4, 0]), 'audio/mpeg');
      expect(audioMimeType([0xFF, 0xFB, 0x90, 0x00]), 'audio/mpeg');
      expect(audioMimeType(const []), 'audio/mpeg');
    });

    // An iPhone plays nothing whose type it is not told: the clip is a file without a name to it.
    test('and every clip in memory is played with it', () async {
      final phone = SilentPlayer();
      final playing = ClipPlayer(player: phone).play(Uint8List.fromList([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVE'.codeUnits]));
      await pumpEventQueue();
      expect((phone.last! as BytesSource).mimeType, 'audio/wav');
      phone.ended.add(null);
      await playing;
    });
  });

  group('opening lessons', () {
    QaidaLesson lesson(String id) => content.lesson(id)!;

    test('a lesson with no Qari recordings yet does not hold the next back', () {
      service.debugReset(audio: const {});
      expect(service.accuracy(lesson('mufradaat')), isNull);
      expect(content.lessons.every((l) => service.isOpen(content, l)), isTrue);
    });

    test('a Quran word is scored like any item: when its recording is there', () {
      final mashq3 = lesson('mashq-3');
      service.debugReset(audio: {mashq3.items.first.id: '/media/qaida/x.mp3'});
      expect(service.scored(mashq3), [mashq3.items.first]);
      expect(service.accuracy(mashq3), 0);
      expect(service.isOpen(content, lesson('jazm')), isFalse);
    });

    test('a scored lesson opens the next at 80% of its items matched', () {
      final letters = lesson('mufradaat').items;
      service.debugReset(audio: {for (final i in letters) i.id: '/media/qaida/${i.id}.mp3'});
      expect(service.isOpen(content, lesson('murakkabaat')), isFalse);

      // 23 of 29 is 79%: not yet.
      service.debugReset(
        audio: {for (final i in letters) i.id: '/media/qaida/${i.id}.mp3'},
        best: {for (final i in letters.take(23)) i.id: 0.9},
      );
      expect(service.accuracy(lesson('mufradaat')), closeTo(23 / 29, 1e-9));
      expect(service.isOpen(content, lesson('murakkabaat')), isFalse);

      // 24 of 29 is 83%, and a take below the pass mark does not count.
      service.debugReset(
        audio: {for (final i in letters) i.id: '/media/qaida/${i.id}.mp3'},
        best: {for (final i in letters.take(24)) i.id: 0.9, letters.last.id: 0.5},
      );
      expect(service.isOpen(content, lesson('murakkabaat')), isTrue);
    });

    test('Continue points at the first lesson still to do', () {
      service.debugReset(audio: const {});
      expect(service.started, isFalse);
      expect(service.current(content).id, 'mufradaat');
      service.debugReset(audio: const {}, visited: {'mufradaat', 'murakkabaat'});
      expect(service.started, isTrue);
      expect(service.current(content).id, 'muqattaat');
    });
  });

  group('a result', () {
    Map<String, dynamic> json(Map<String, Object>? letters) =>
        {'compared': true, 'passed': true, 'similarity': 0.9, 'pass_mark': 0.7, 'letters': letters};

    test("says whether it was checked by letters or by sound", () {
      expect(QaidaComparison.fromJson(json({'heard': 2, 'expected': 3})).basis, 'Heard 2 of 3 letters');
      expect(QaidaComparison.fromJson(json({'heard': 1, 'expected': 1})).basis, 'Heard 1 of 1 letter');
      expect(QaidaComparison.fromJson(json({'heard': 5, 'expected': 6, 'of': 'sounds'})).basis, 'Heard 5 of 6 sounds');
      expect(QaidaComparison.fromJson(json(null)).basis, "Compared with the Qari's recording");
    });
  });

  group('makhraj diagram', () {
    for (final scene in MakhrajScene.values) {
      testWidgets('draws ${scene.name} through a full cycle', (tester) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                height: 360,
                child: MakhrajHead(
                  scene: scene,
                  makhraj: scene == MakhrajScene.letter ? makharij.keys.toList() : const [],
                  counts: scene == MakhrajScene.madd || scene == MakhrajScene.ghunnah ? 2 : null,
                  legend: scene == MakhrajScene.areas,
                ),
              ),
            ),
          ),
        ));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        expect(tester.takeException(), isNull);
        // Replace it, so its ticker is disposed before the test ends.
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final brightness in Brightness.values) {
      testWidgets('says words through every makhraj, ${brightness.name}', (tester) async {
        // Every letter, doubled ones, a madd, a hidden noon and a qalqalah.
        const words = ['أَبْجَدْ هَوَّزْ', 'حُطِّي كَلِمَنْ', 'سَعْفَصْ قَرَشَتْ', 'ثَخَذٌ ضَظَغٌ', 'مِنْ قَبْلُ', 'ٱلضَّآلِّينَ'];
        for (final word in words) {
          await tester.pumpWidget(MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(body: Center(child: SizedBox(width: 330, height: 520, child: MakhrajHead(key: ValueKey(word), scene: MakhrajScene.word, word: word)))),
          ));
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(milliseconds: 130));
          }
          expect(tester.takeException(), isNull, reason: word);
        }
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('the row of sounds follows along without moving the page it is on', (tester) async {
      final page = ScrollController();
      addTearDown(page.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: page,
            child: const Column(children: [
              SizedBox(height: 300),
              SizedBox(width: 330, height: 520, child: MakhrajHead(scene: MakhrajScene.word, word: 'ٱلضَّآلِّينَ')),
              SizedBox(height: 900),
            ]),
          ),
        ),
      ));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 130));
        expect(page.offset, 0);
      }
      await tester.pumpWidget(const SizedBox());
    });

    test('every makhraj but the open mouth has its spot, inside the drawing', () {
      for (final m in makharij.values.where((m) => m.id != 'jawf')) {
        expect(MakhrajHeadPainter.speech.contains(m.point!), isTrue, reason: m.id);
        expect(m.part, isNotNull, reason: m.id);
      }
    });

    testWidgets('shows a still frame when animations are off', (tester) async {
      await tester.pumpWidget(const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: MaterialApp(home: Scaffold(body: MakhrajHead(scene: MakhrajScene.ghunnah, counts: 2))),
      ));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isFalse);
      expect(find.text('Hold for 2 counts'), findsOneWidget);
    });
  });
}
