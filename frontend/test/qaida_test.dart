// The Noorani Qaida: its bundled lessons, the rule that opens them in order,
// and the head diagram that shows where each letter is made.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/data/makharij.dart';
import 'package:frontend/features/qaida/data/qaida_content.dart';
import 'package:frontend/features/qaida/data/qaida_service.dart';
import 'package:frontend/features/qaida/presentation/screens/qaida_lesson_screen.dart' show audioMimeType;
import 'package:frontend/shared/widgets/makhraj/makhraj_head.dart';
import 'package:frontend/shared/widgets/makhraj/spoken_word.dart';

void main() {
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

    test('Quran words come from the reciters the backend holds', () {
      for (final item in content.lessons.expand((l) => l.items)) {
        if (item.audio != QaidaAudioSource.word) continue;
        final q = item.quran!;
        expect(q.surah == 1 || (q.surah >= 101 && q.surah <= 114), isTrue, reason: item.id);
      }
    });

    test('every item can be shown said, sound by sound', () {
      for (final item in content.lessons.expand((l) => l.items)) {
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
  });

  group('opening lessons', () {
    QaidaLesson lesson(String id) => content.lesson(id)!;

    test('a lesson with no Qari recordings yet does not hold the next back', () {
      service.debugReset(audio: const {});
      expect(service.accuracy(lesson('mufradaat')), isNull);
      expect(service.isOpen(content, lesson('murakkabaat')), isTrue);
      // Lessons of Quran words always have a recording, so the first of them
      // (stage 3's mashq) is scored and gates the lesson after it.
      expect(service.isOpen(content, lesson('mashq-3')), isTrue);
      expect(service.accuracy(lesson('mashq-3')), 0);
      expect(service.isOpen(content, lesson('jazm')), isFalse);
    });

    test('a Quran word is scored only when the server holds its ayah', () {
      final mashq3 = lesson('mashq-3');
      // An older server says nothing about its recitations: words count, as before.
      service.debugReset(audio: const {});
      expect(service.scored(mashq3), hasLength(mashq3.items.length));
      // A server without these recitations: nothing to score, and nothing locked.
      service.debugReset(audio: const {}, wordAyahs: const {});
      expect(service.accuracy(mashq3), isNull);
      expect(service.isOpen(content, lesson('jazm')), isTrue);
      // A server with them scores exactly those words.
      final first = mashq3.items.first.quran!;
      service.debugReset(audio: const {}, wordAyahs: {'${first.surah}:${first.ayah}'});
      expect(service.scored(mashq3).every((i) => i.quran!.surah == first.surah && i.quran!.ayah == first.ayah), isTrue);
      expect(service.scored(mashq3), isNotEmpty);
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
    Map<String, dynamic> json(Map<String, int>? letters) =>
        {'compared': true, 'passed': true, 'similarity': 0.9, 'pass_mark': 0.7, 'letters': letters};

    test("says whether it was checked by letters or by sound", () {
      expect(QaidaComparison.fromJson(json({'heard': 2, 'expected': 3})).basis, 'Heard 2 of 3 letters');
      expect(QaidaComparison.fromJson(json({'heard': 1, 'expected': 1})).basis, 'Heard 1 of 1 letter');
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
