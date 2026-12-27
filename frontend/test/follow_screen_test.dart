import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/audio/wav_encoder.dart';
import 'package:frontend/features/ask_ai/presentation/coach/follow_screen.dart';
import 'package:frontend/models/coach.dart';
import 'package:frontend/models/sound_time.dart';
import 'package:frontend/shared/widgets/makhraj/makhraj_head.dart';
import 'package:frontend/shared/widgets/voice_wave.dart';
import 'package:frontend/shared/ui/mushaf_text.dart';

import 'coach_fakes.dart';

RecitedPart _part(int ayah, List<String> words) => RecitedPart(
      surah: 1,
      ayah: ayah,
      first: 0,
      ayahCount: 2,
      words: words,
      sounds: const [
        SoundTime(word: 0, letter: 'ب', at: 0, vowelAt: 0.1, end: 0.4),
        SoundTime(word: 1, letter: 'ل', at: 0.4, vowelAt: 0.5, end: 1),
      ],
    );

FakeCoach _coach() => FakeCoach()..parts = {'1:0': _part(1, ['بِسْمِ', 'ٱللَّهِ', 'ٱلرَّحْمَٰنِ']), '2:0': _part(2, ['ٱلْحَمْدُ', 'لِلَّهِ'])};

/// The Qari's clip ends, and the page goes on.
Future<void> _ends(WidgetTester tester, FakePlayer player) async {
  final clip = player.hold!;
  player.hold = Completer<void>();
  clip.complete();
  await tester.pump();
  await tester.pump();
}

double _done(WidgetTester tester) => tester.widget<VoiceWave>(find.byType(VoiceWave)).done.value;

void main() {
  group('the shape of a recording', () {
    test('its length, and where it is loud', () {
      final pcm = Int16List(16000);
      for (var i = 8000; i < 16000; i++) {
        pcm[i] = i.isEven ? 9000 : -9000;
      }
      final shape = VoiceShape.of(pcm16ToWav(pcm.buffer.asUint8List()));
      expect(shape.seconds, 1);
      expect(shape.bars.first, 0);
      expect(shape.bars.last, 1);
    });

    test('silence, half a file and no file at all give bars without a crash', () {
      expect(VoiceShape.of(pcm16ToWav(Uint8List(3200))).bars, everyElement(0));
      final whole = pcm16ToWav(Uint8List(3200));
      for (final cut in [null, Uint8List(0), Uint8List(200), Uint8List.sublistView(whole, 0, 60)]) {
        expect(VoiceShape.of(cut).seconds, 0);
        expect(VoiceShape.of(cut).bars, isNotEmpty);
      }
    });
  });

  group('reciting after the Qari', () {
    testWidgets('he says a part, waits for the learner, and goes on to the end', (tester) async {
      final coach = _coach(), player = FakePlayer()..hold = Completer<void>();
      await showPage(tester, FollowScreen(qariId: 'yasser_ad_dussary', service: coach, player: player));
      expect(find.text('Ayah 1 of 2'), findsOneWidget);
      expect(find.text('The Qari'), findsOneWidget);
      expect(find.byType(MakhrajHead), findsNothing);

      await _ends(tester, player);
      expect(find.text('Your turn'), findsOneWidget);
      expect(find.text('Ayah 1 of 2'), findsOneWidget);
      expect(player.played, 1);
      await tester.pump(const Duration(seconds: 1));
      expect(_done(tester), closeTo(0.5, 0.05));
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();
      expect(find.text('Ayah 2 of 2'), findsOneWidget);
      expect(player.played, 2);

      await _ends(tester, player);
      await tapOn(tester, 'I have said it');
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('The Qari'), findsOneWidget);
      expect(coach.clips, ['yasser_ad_dussary 1:1:0+3', 'yasser_ad_dussary 1:2:0+2']);
    });

    testWidgets('only listening, he goes on without a wait', (tester) async {
      final player = FakePlayer()..hold = Completer<void>();
      await showPage(tester, FollowScreen(service: _coach(), player: player));
      await tapOn(tester, 'Only listen');
      await _ends(tester, player);
      expect(find.text('Ayah 2 of 2'), findsOneWidget);
      expect(find.text('The Qari'), findsOneWidget);
    });

    testWidgets('what has been said is in ink, what is to come is pale', (tester) async {
      final player = FakePlayer()..hold = Completer<void>();
      await showPage(tester, FollowScreen(service: _coach(), player: player));
      Color? ink(String w) => tester.widget<Text>(find.text(mushaf(w))).style?.color;
      expect(ink('بِسْمِ'), ink('ٱللَّهِ'));
      player.position = 0.6;
      await tester.pump(const Duration(milliseconds: 50));
      final colours = {ink('بِسْمِ'), ink('ٱللَّهِ'), ink('ٱلرَّحْمَٰنِ')};
      expect(colours, hasLength(3));
      await tester.tap(find.byTooltip('Slower'));
      await tester.pump();
      expect(player.rates.last, 0.6);
      await tapOn(tester, 'Stop');
      expect(find.text('Play'), findsOneWidget);
      expect({ink('بِسْمِ'), ink('ٱللَّهِ'), ink('ٱلرَّحْمَٰنِ')}, hasLength(1));
    });

    testWidgets('stopping in the learner\'s turn, leaving, and another ayah leave nothing running', (tester) async {
      final player = FakePlayer()..hold = Completer<void>();
      await showPage(tester, FollowScreen(service: _coach(), player: player));
      await _ends(tester, player);
      await tapOn(tester, 'Stop');
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Ayah 1 of 2'), findsOneWidget);
      expect(player.played, 1);
      await tapOn(tester, 'Play');
      await _ends(tester, player);
      await tester.tap(find.byTooltip('Next ayah'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Ayah 2 of 2'), findsOneWidget);
      await _ends(tester, player);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a narrow phone with large text, in his turn and in the learner\'s', (tester) async {
      final player = FakePlayer()..hold = Completer<void>();
      await showPage(tester, FollowScreen(service: _coach(), player: player), size: const Size(320, 640), text: 1.3);
      expect(tester.takeException(), isNull);
      await _ends(tester, player);
      expect(tester.takeException(), isNull);
      await tapOn(tester, 'Stop');
    });
  });
}
