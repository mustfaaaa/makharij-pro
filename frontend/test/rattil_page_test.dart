// Rattil's page: what is played, what is typed at it, and what it does when
// the server is away.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/errors/app_exception.dart';
import 'package:frontend/features/ask_ai/presentation/rattil_player.dart';
import 'package:frontend/features/ask_ai/presentation/screens/ask_ai_screen.dart';
import 'package:frontend/models/after_clip.dart';
import 'package:frontend/models/assistant_answer.dart';
import 'package:frontend/models/qari.dart';
import 'package:frontend/services/rattil_request_parser.dart';
import 'package:frontend/services/rattil_service.dart';
import 'package:frontend/shared/audio/qari_player_controller.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/services/service_locator.dart';

import 'silent_player.dart';

RecitationResult _surah(int number, int ayat) => RecitationResult(
      qariId: 'alafasy',
      qariName: 'Mishary Rashid Alafasy',
      surah: number,
      surahNameEnglish: 'Surah',
      clips: [for (var a = 1; a <= ayat; a++) RecitationClip(ayah: a, url: '$number:$a')],
    );

class _Server implements RattilService {
  bool up = true;
  AppException? failure;
  AssistantAnswer answer = const AssistantAnswer(reply: 'An answer.');
  final List<List<Map<String, String>>> histories = [];
  final List<(String, String, ReportReason)> reports = [];

  @override
  Future<void> reportAnswer({required String question, required String answer, required ReportReason reason}) async {
    if (failure case final failure?) throw failure;
    reports.add((question, answer, reason));
  }

  @override
  Future<List<Qari>> getQaris() async {
    if (!up) throw const AppException('Could not reach the server.');
    return [
      Qari(
        qariId: 'alafasy',
        nameEnglish: 'Mishary Rashid Alafasy',
        nameArabic: 'مشاري راشد العفاسي',
        availableSurahs: [for (var i = 1; i <= 114; i++) i],
      ),
    ];
  }

  @override
  Future<RecitationResult> getRecitation({required String qariId, required int surah, int? ayahStart, int? ayahEnd}) async =>
      _surah(surah, 4);

  @override
  Future<AssistantAnswer> ask(String message, {List<Map<String, String>> history = const []}) async {
    histories.add(history);
    if (failure case final failure?) throw failure;
    return answer;
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    await Services.prefs.load();
  });

  group('the player', () {
    late SilentPlayer phone;
    late QariPlayerController player;
    setUp(() {
      phone = SilentPlayer();
      player = QariPlayerController(player: phone)..open(_surah(112, 4));
      player.setAfterClip(AfterClip.stop);
    });
    tearDown(() => player.dispose());
    Future<void> end() async {
      phone.ended.add(null);
      await Future<void>.delayed(Duration.zero);
    }

    test('goes on from where it was paused', () async {
      await player.toggle();
      await player.toggle();
      await player.toggle();
      expect(phone.did, ['play 112:1', 'pause', 'resume']);
      expect(await carryOut(player, {RattilCommand.pause}), 'Paused.');
      expect(await carryOut(player, {RattilCommand.resume}), 'Playing.');
      expect(phone.did.last, 'resume');
    });

    test('"3 times" is three times', () async {
      expect(await carryOut(player, {RattilCommand.replay}, times: 3), 'This ayah, 3 times.');
      await end();
      expect(player.playing, isTrue);
      await end();
      await end();
      expect(phone.played, ['112:1', '112:1', '112:1']);
      expect(player.playing, isFalse);
      // And the next ayah is heard once again.
      await player.next();
      await end();
      expect(phone.played, hasLength(4));
    });

    test('a passage twice is all of it, twice', () async {
      player.open(_surah(103, 3));
      player.repeatFor(2, whole: true);
      await player.toggle();
      for (var i = 0; i < 8; i++) {
        await end();
      }
      expect(phone.played, ['103:1', '103:2', '103:3', '103:1', '103:2', '103:3']);
      expect(player.playing, isFalse);
    });

    test('says when a recording could not be played, and plays once it can', () async {
      phone.broken = true;
      await player.toggle();
      expect(player.playing, isFalse);
      expect(player.error, contains('could not be played'));
      expect(await carryOut(player, {RattilCommand.replay}), contains('could not be played'));
      phone.broken = false;
      await player.toggle();
      expect(player.error, isNull);
      expect(player.playing, isTrue);
    });

    test('paused while it is loading, it does not begin', () async {
      phone.loading = Completer<void>();
      final opening = player.toggle();
      await Future<void>.delayed(Duration.zero);
      expect(player.loading, isTrue);
      await player.toggle();
      phone.loading!.complete();
      await opening;
      expect(player.playing, isFalse);
      expect(player.loading, isFalse);
    });

    test('only one is heard at a time', () async {
      final other = QariPlayerController(player: SilentPlayer())..open(_surah(1, 7));
      await player.toggle();
      await other.toggle();
      expect(player.playing, isFalse);
      expect(other.playing, isTrue);
      await player.toggle();
      expect(phone.did, ['play 112:1', 'pause', 'resume']);
      expect(other.playing, isFalse);
      other.dispose();
    });
  });

  group('the page', () {
    late _Server server;
    late List<SilentPlayer> phones;
    setUp(() {
      server = _Server();
      phones = [];
    });

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), disableAnimations: true),
          child: AskAiScreen(
            service: server,
            newPlayer: () {
              phones.add(SilentPlayer());
              return QariPlayerController(player: phones.last);
            },
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    Future<void> send(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    testWidgets('without the server a rule and a letter are still explained', (tester) async {
      server.up = false;
      await open(tester);
      expect(find.text('Offline'), findsOneWidget);
      await send(tester, 'what is ghunnah?');
      expect(find.textContaining('Read about Ghunnah'), findsOneWidget);
      await send(tester, 'makhraj of ض');
      expect(find.textContaining('Practise ض'), findsOneWidget);
      await send(tester, 'Al-Ikhlas');
      expect(find.textContaining('could not be reached'), findsWidgets);
      expect(find.textContaining('No reciter here'), findsNothing);
    });

    testWidgets('the first question is part of what the second is asked with', (tester) async {
      await open(tester);
      await send(tester, 'which surah should I learn first');
      expect(server.histories.single, isEmpty);
      await send(tester, 'and after that one');
      expect(server.histories.last, [
        {'role': 'user', 'text': 'which surah should I learn first'},
        {'role': 'model', 'text': 'An answer.'},
      ]);
    });

    testWidgets('an answer Google wrote can be reported, and the app\'s own cannot', (tester) async {
      await open(tester);
      await send(tester, 'what is ghunnah?');
      expect(find.text('Report this answer'), findsNothing);
      await send(tester, 'which surah should I learn first');
      Future<void> tap(String text) async {
        await tester.ensureVisible(find.text(text));
        await tester.pump();
        await tester.tap(find.text(text));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }
      }

      server.failure = const AppException('Your report could not be sent just now.');
      await tap('Report this answer');
      await tap('Offensive or harmful');
      expect(find.text('Your report could not be sent just now.'), findsOneWidget);
      expect(find.text('Reported'), findsNothing);
      server.failure = null;
      await tap('Report this answer');
      await tap('Wrong about the Quran or Tajweed');
      expect(server.reports, [('which surah should I learn first', 'An answer.', ReportReason.wrong)]);
      expect(find.text('Reported'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a failure is told as it is', (tester) async {
      await open(tester);
      server.failure = const AppException('The server took too long to answer.', statusCode: 504);
      await send(tester, 'which surah should I learn first');
      expect(find.text('The server took too long to answer.'), findsOneWidget);
      await send(tester, 'which surah ${'really ' * 100}');
      expect(find.textContaining('too long for me to read'), findsOneWidget);
      expect(server.histories, hasLength(1));
    });

    testWidgets('typed commands reach a recitation that was scrolled away', (tester) async {
      await open(tester);
      await send(tester, 'Al-Ikhlas');
      await send(tester, 'play');
      expect(phones.single.played, ['112:1']);
      for (var i = 0; i < 6; i++) {
        await send(tester, 'what is ghunnah?');
      }
      expect(find.byType(RecitationCard), findsNothing);
      await send(tester, 'next');
      expect(phones.single.played, ['112:1', '112:2']);
      expect(find.textContaining('scrolled'), findsNothing);
      // The header says so for as long as he recites.
      expect(find.text('Reciting'), findsOneWidget);
      await send(tester, "don't play");
      expect(phones.single.did.last, 'pause');
      expect(find.text('Reciting'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('how often is set as it was asked', (tester) async {
      await open(tester);
      await send(tester, 'Al-Ikhlas 3 times');
      expect(find.textContaining('3 times.'), findsOneWidget);
      expect(find.text('Continue · 3 left'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
