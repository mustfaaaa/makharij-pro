// A lesson of the Qaida as it is used: letters swiped, takes begun and left,
// the server away, and another learner on the same phone.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/core/audio/voice_take.dart';
import 'package:frontend/core/errors/app_exception.dart';
import 'package:frontend/features/qaida/data/qaida_content.dart';
import 'package:frontend/features/qaida/data/qaida_service.dart';
import 'package:frontend/features/qaida/presentation/screens/qaida_lesson_screen.dart';
import 'package:frontend/features/qaida/presentation/widgets/lesson_star.dart';
import 'package:frontend/features/qaida/presentation/widgets/qaida_home_card.dart';
import 'package:frontend/features/qaida/presentation/widgets/qaida_result.dart';
import 'package:frontend/services/api_client.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'coach_fakes.dart';
import 'silent_player.dart';

class _Api extends ApiClient {
  final List<String> items;
  _Api(this.items);

  bool up = true;
  Completer<void>? clipWait, checkWait;
  final List<String> checked = [];

  @override
  Future<Map<String, dynamic>> get(String path, {bool authRequired = true, Duration? timeout}) async {
    if (!up) throw const AppException('Could not reach the server.');
    return {
      'items': {for (final i in items) i: 'http://x/media/qaida/$i.mp3'},
      'pass_mark': 0.7,
    };
  }

  @override
  Future<Uint8List?> getBytes(String path, {bool authRequired = false}) async {
    await clipWait?.future;
    return up ? Uint8List(64) : null;
  }

  @override
  Future<Map<String, dynamic>> postAudio(String path, Uint8List audioBytes,
      {Map<String, String> fields = const {}, bool authRequired = true, Duration? timeout}) async {
    checked.add(fields['item_id']!);
    await checkWait?.future;
    return {'compared': true, 'similarity': 1.0, 'passed': true, 'pass_mark': 0.7};
  }
}

void main() {
  final service = QaidaService.instance;
  late QaidaContent content;
  late _Api api;
  late SilentPlayer player;
  late FakeMic mic;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    content = await QaidaContent.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _Api([for (final l in content.lessons) for (final i in l.items) i.id]);
    service.debugReset(client: api);
    service.debugUid = null;
    player = SilentPlayer();
    mic = FakeMic();
  });
  tearDown(() => service.debugUid = null);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(390, 900), disableAnimations: true),
        child: QaidaLessonScreen(lessonId: 'mufradaat', player: player, mic: mic),
      ),
    ));
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  Finder micButton() => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_MicButton');

  testWidgets('a clip still loading is not played under the next letter', (tester) async {
    await open(tester);
    api.clipWait = Completer<void>();
    await tester.tap(find.text('Play'));
    await tester.pump();
    await tester.tap(find.byTooltip('Next'));
    await settle(tester);
    api.clipWait!.complete();
    await settle(tester);
    expect(player.played, isEmpty);
    await tester.tap(find.text('Play'));
    await settle(tester);
    expect(player.played, hasLength(1));
    await close(tester);
  });

  testWidgets('leaving "Say it" ends the take, and nothing is checked', (tester) async {
    await open(tester);
    await tester.tap(find.text('Say it'));
    await settle(tester);
    await tester.tap(micButton());
    await settle(tester);
    expect(find.textContaining('Listening'), findsOneWidget);
    await tester.tap(find.text('Qari'));
    await settle(tester);
    expect(player.played, hasLength(1));
    await tester.tap(find.text('Say it'));
    await settle(tester);
    expect(find.text('Tap the microphone and say it once.'), findsOneWidget);
    expect(api.checked, isEmpty);
    await close(tester);
  });

  testWidgets('a late answer is not put under the next letter', (tester) async {
    await open(tester);
    await tester.tap(find.text('Say it'));
    await settle(tester);
    await tester.tap(micButton());
    await settle(tester);
    api.checkWait = Completer<void>();
    await tester.tap(micButton());
    await settle(tester);
    expect(api.checked, [content.lesson('mufradaat')!.items.first.id]);
    await tester.tap(find.byTooltip('Next'));
    await settle(tester);
    api.checkWait!.complete();
    await settle(tester);
    expect(find.byType(QaidaResult), findsNothing);
    expect(find.text('Tap the microphone and say it once.'), findsOneWidget);
    // It counts for the letter that was said.
    expect(service.passed(content.lesson('mufradaat')!.items.first.id), isTrue);
    await close(tester);
  });

  testWidgets('passing the lesson fills the star of the next one and opens it, once', (tester) async {
    final first = content.lesson('mufradaat')!.items.first.id;
    api = _Api([first]);
    service.debugReset(client: api);
    // Wide enough for the test's own font, every letter of which is a square.
    tester.view.physicalSize = const Size(560 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: QaidaLessonScreen(lessonId: 'mufradaat', player: player, mic: mic)));
    await settle(tester);
    LessonStar star() => tester.widget(find.byType(LessonStar, skipOffstage: false));
    expect(star().passed, 0);
    await tester.tap(find.text('Say it'));
    await settle(tester);
    await tester.tap(micButton());
    await settle(tester);
    await tester.tap(micButton());
    var last = 0.0, partly = false;
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 50));
      expect(star().passed, greaterThanOrEqualTo(last));
      last = star().passed;
      if (last > 0 && last < 1) partly = true;
    }
    expect(partly, isTrue);
    expect(last, 1);
    expect(find.textContaining('unlocked'), findsOneWidget);
    await close(tester);
    // Opened again it is simply open.
    await tester.pumpWidget(MaterialApp(home: QaidaLessonScreen(lessonId: 'mufradaat', player: player, mic: mic)));
    await settle(tester);
    expect(star().passed, 1);
    await close(tester);
  });

  testWidgets('two quick taps open the microphone once; a refused one says so', (tester) async {
    await open(tester);
    await tester.tap(find.text('Say it'));
    await settle(tester);
    mic.wait = Completer<void>();
    await tester.tap(micButton());
    await tester.pump();
    await tester.tap(micButton());
    await tester.pump();
    expect(mic.opened, 1);
    mic.allowed = false;
    mic.wait!.complete();
    await settle(tester);
    expect(find.textContaining('Allow the microphone'), findsOneWidget);
    await close(tester);
  });

  testWidgets('without the server it does not say the recordings were never added', (tester) async {
    api.up = false;
    await open(tester);
    expect(find.textContaining('not been added'), findsNothing);
    expect(find.textContaining('could not be fetched'), findsOneWidget);
    api.up = true;
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Play'), findsOneWidget);
    await close(tester);
  });

  group('lessons without the server', () {
    final letters = <QaidaItem>[];
    setUp(() => letters
      ..clear()
      ..addAll(content.lesson('mufradaat')!.items));

    test('open as far as they were passed, and no further', () {
      service.debugReset(best: {for (final i in letters) i.id: 0.9}, visited: {'mufradaat'});
      expect(service.isOpen(content, content.lesson('murakkabaat')!), isTrue);
      expect(service.isOpen(content, content.lesson('muqattaat')!), isFalse);
      expect(service.current(content).id, 'murakkabaat');
    });

    test('what the server has is remembered from the last visit', () async {
      await service.refreshAudio();
      await Future<void>.delayed(Duration.zero);
      service.debugReset(client: api..up = false);
      expect(service.hasAudio(letters.first), isFalse);
      await service.loadProgress();
      expect(service.hasAudio(letters.first), isTrue);
    });

    testWidgets('Home goes on with the lesson that is not done', (tester) async {
      SharedPreferences.setMockInitialValues({
        'qaida.best': jsonEncode({letters.first.id: 0.9}),
        'qaida.visited': ['mufradaat'],
      });
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: QaidaHomeCard()))));
      await settle(tester);
      expect(find.text('Continue lesson 1'), findsOneWidget);
    });
  });

  test("another learner on the phone does not get the first one's progress", () async {
    final first = content.lesson('mufradaat')!.items.first;
    SharedPreferences.setMockInitialValues({
      'qaida.best': jsonEncode({first.id: 0.9}),
      'qaida.visited': ['mufradaat'],
    });
    var uid = 'amna';
    service.debugUid = () => uid;
    await service.loadProgress();
    expect(service.passed(first.id), isTrue);
    uid = 'bilal';
    await service.loadProgress();
    expect(service.passed(first.id), isFalse);
    expect(service.started, isFalse);
    uid = 'amna';
    await service.loadProgress();
    expect(service.passed(first.id), isTrue);
    expect(service.started, isTrue);
  });

  test('what plays is stopped as a take begins', () async {
    var stopped = 0;
    await OneSound.begin(Object(), () async => stopped++);
    await OneSound.silence();
    expect(stopped, 1);
  });
}
