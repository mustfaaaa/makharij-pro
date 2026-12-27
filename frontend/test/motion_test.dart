// What moves, and when it does not: rows that arrive, cards that grow into
// pages, the lock that opens, and the mouth between its painted steps.
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shimmer/shimmer.dart';

import 'package:frontend/features/qaida/presentation/widgets/lesson_star.dart';
import 'package:frontend/models/tajweed_error.dart';
import 'package:frontend/routes/growing_card.dart';
import 'package:frontend/shared/ui/tajweed_marks.dart';
import 'package:frontend/shared/widgets/animated/arriving.dart';
import 'package:frontend/shared/widgets/animated/when_seen.dart';
import 'package:frontend/shared/widgets/loading/shimmer_placeholder.dart';
import 'package:frontend/shared/widgets/makhraj/makhraj_head.dart';

Widget _app(Widget child, {bool still = false}) => MaterialApp(
      builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: app!),
      home: Scaffold(body: child),
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('rows', () {
    Widget list() => ArrivingList(
          child: ListView.builder(
            itemExtent: 100,
            itemCount: 60,
            itemBuilder: (_, i) => Arriving(index: i, child: Text('row $i')),
          ),
        );
    double seen(WidgetTester tester, int i) {
      final fade = find.ancestor(of: find.text('row $i'), matching: find.byType(FadeTransition));
      // The page's own transition is a FadeTransition of another kind.
      final own = fade.evaluate().where((e) => find.descendant(of: find.byWidget(e.widget), matching: find.byType(ListView)).evaluate().isEmpty);
      return own.isEmpty ? 1 : (own.first.widget as FadeTransition).opacity.value;
    }

    testWidgets('arrive one after another, and then are simply there', (tester) async {
      await tester.pumpWidget(_app(list()));
      expect(seen(tester, 0), 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(seen(tester, 0), greaterThan(seen(tester, 1)));
      expect(seen(tester, 1), greaterThan(seen(tester, 3)));
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 5; i++) {
        expect(seen(tester, i), 1);
      }
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('come to by scrolling are there at once', (tester) async {
      await tester.pumpWidget(_app(list()));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.byType(ListView), const Offset(0, -2500));
      await tester.pump();
      final shown = [for (var i = 20; i < 40; i++) if (find.text('row $i').evaluate().isNotEmpty) i];
      expect(shown, isNotEmpty);
      for (final i in shown) {
        expect(seen(tester, i), 1);
      }
    });

    testWidgets('do not move when animations are off', (tester) async {
      await tester.pumpWidget(_app(list(), still: true));
      expect(seen(tester, 0), 1);
      expect(seen(tester, 5), 1);
    });
  });

  testWidgets('what is below the page starts only when it is scrolled to', (tester) async {
    var seen = 0;
    await tester.pumpWidget(_app(SingleChildScrollView(
        child: Column(children: [
      const SizedBox(height: 1500),
      WhenSeen(onSeen: () => seen++, child: const SizedBox(height: 200, width: 400)),
      const SizedBox(height: 1500),
    ]))));
    await tester.pump(const Duration(seconds: 1));
    expect(seen, 0);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -1200));
    await tester.pump();
    expect(seen, 1);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 1200));
    await tester.pump();
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -1200));
    await tester.pump();
    expect(seen, 1);
  });

  group('a card', () {
    const at = Rect.fromLTWH(40, 200, 300, 120);
    Future<void> open(WidgetTester tester, {bool still = false}) async {
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: Stack(children: [
              Positioned.fromRect(
                rect: at,
                child: GrowingCard(
                  builder: (context) => TextButton(onPressed: () => context.openFromCard('/page'), child: const Text('open')),
                ),
              ),
            ]),
          ),
        ),
        GoRoute(path: '/page', pageBuilder: (_, s) => pageFromCard(s, const Scaffold(body: Center(child: Text('the page'))))),
      ]);
      await tester.pumpWidget(MaterialApp.router(
        routerConfig: router,
        builder: (context, app) => MediaQuery(data: MediaQuery.of(context).copyWith(disableAnimations: still), child: app!),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump();
    }

    Rect shape(WidgetTester tester) {
      final clip = tester.widget<ClipRRect>(find.ancestor(of: find.text('the page'), matching: find.byType(ClipRRect)).first);
      return clip.clipper!.getClip(tester.getSize(find.byType(MaterialApp))).outerRect;
    }

    testWidgets('grows into its page, and the page goes back into it', (tester) async {
      await open(tester);
      final whole = Offset.zero & tester.getSize(find.byType(MaterialApp));
      expect(shape(tester), at);
      await tester.pump(const Duration(milliseconds: 100));
      final half = shape(tester);
      expect(half.width, inExclusiveRange(at.width, whole.width));
      expect(half.height, inExclusiveRange(at.height, whole.height));
      await tester.pump(const Duration(milliseconds: 400));
      expect(shape(tester), whole);
      // The page is itself: neither enlarged nor under anything.
      expect(tester.getCenter(find.text('the page')).dx, moreOrLessEquals(whole.center.dx));
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(shape(tester).width, closeTo(at.width, 12));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('the page'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens its page at once when animations are off', (tester) async {
      await open(tester, still: true);
      expect(find.ancestor(of: find.text('the page'), matching: find.byType(ClipRRect)), findsNothing);
      expect(tester.getTopLeft(find.byType(Scaffold).last), Offset.zero);
    });

    testWidgets('keeps the swipe back on an iPhone', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        await open(tester);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.ancestor(of: find.text('the page'), matching: find.byType(ClipRRect)), findsNothing);
        await tester.pump(const Duration(seconds: 1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  testWidgets('a review word gets its mark after the word itself', (tester) async {
    Future<Uint8List> look() async => (await tester.runAsync(() async {
          final box = tester.renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('word')));
          return (await (await box.toImage()).toByteData())!.buffer.asUint8List();
        }))!;
    Widget word({Duration? after, bool still = false}) => _app(
          still: still,
          Center(
            child: RepaintBoundary(
              key: const ValueKey('word'),
              child: MarkedWord(word: 'قُلْ', rule: TajweedErrorType.madd, color: Colors.red, drawAfter: after),
            ),
          ),
        );
    await tester.pumpWidget(word());
    final whole = await look();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(word(after: const Duration(milliseconds: 500)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(listEquals(await look(), whole), isFalse);
    await tester.pump(const Duration(milliseconds: 600));
    expect(listEquals(await look(), whole), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(word(after: const Duration(milliseconds: 500), still: true));
    expect(listEquals(await look(), whole), isTrue);
  });

  testWidgets('the lock of the next lesson opens as its star fills', (tester) async {
    Future<IconData> lock(double passed) async {
      await tester.pumpWidget(_app(LessonStar(passed: passed)));
      return tester.widget<Icon>(find.byType(Icon)).icon!;
    }

    expect(await lock(0), Icons.lock_outline_rounded);
    expect(await lock(0.4), Icons.lock_outline_rounded);
    expect(await lock(1), Icons.lock_open_rounded);
  });

  testWidgets('the shapes shown while loading are still when animations are off, and fit a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final page in [const ShimmerCoachPage(), const ShimmerWords()]) {
      await tester.pumpWidget(_app(page, still: true));
      expect(find.byType(ShimmerBox), findsWidgets);
      expect(find.byType(Shimmer), findsNothing);
      await tester.pumpWidget(_app(page));
      expect(find.byType(Shimmer), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('the mouth moves between its painted steps, and rests where it is held', (tester) async {
    tester.view.physicalSize = const Size(660, 1000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const Center(child: MakhrajHead(scene: MakhrajScene.word, word: 'قُلْ'))));
    final painter = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is MakhrajHeadPainter);
    // The tongue alone: no close-up, no streaks, no words.
    Future<Uint8List> mouth() async => (await tester.runAsync(() async {
          final box = tester.renderObject(find.ancestor(of: painter, matching: find.byType(RepaintBoundary)).first) as RenderRepaintBoundary;
          final image = await box.toImage();
          final recorder = ui.PictureRecorder();
          final w = image.width * 0.2, h = image.height * 0.2;
          Canvas(recorder).drawImage(image, Offset(-image.width * 0.4, -image.height * 0.32), Paint());
          final part = await recorder.endRecording().toImage(w.round(), h.round());
          return (await part.toByteData())!.buffer.asUint8List();
        }))!;
    // From the lips' rest to the back of the tongue for the qaf.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 530));
    final looks = <Uint8List>[await mouth()];
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      looks.add(await mouth());
    }
    // 15 painted steps a second are 67 ms each: these are within one or two.
    for (var i = 1; i < looks.length; i++) {
      expect(listEquals(looks[i], looks[i - 1]), isFalse, reason: 'frame $i');
    }
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump(const Duration(milliseconds: 20));
    final held = await mouth();
    await tester.pump(const Duration(milliseconds: 300));
    expect(listEquals(await mouth(), held), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a drawing opened after another starts from the same images', (tester) async {
    tester.view.physicalSize = const Size(610, 1000);
    tester.view.devicePixelRatio = 2; // a width no other test has painted for
    addTearDown(tester.view.reset);
    MakhrajHeadPainter painter() => tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter).whereType<MakhrajHeadPainter>().first;
    await tester.pumpWidget(_app(const Center(child: MakhrajHead(key: ValueKey(1), scene: MakhrajScene.word, word: 'سِرْ'))));
    final first = painter().shapesPainted;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(const Center(child: MakhrajHead(key: ValueKey(2), scene: MakhrajScene.word, word: 'قُلْ'))));
    expect(painter().shapesPainted, lessThan(first));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a page about to show the drawing has its first look painted', (tester) async {
    tester.view.physicalSize = const Size(660, 1000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    late BuildContext page;
    await tester.pumpWidget(_app(Builder(builder: (context) {
      page = context;
      return const SizedBox();
    })));
    MakhrajHead.prepare(page, 211);
    await tester.pumpAndSettle();
    await tester.pumpWidget(_app(const Center(child: SizedBox(width: 211, child: MakhrajHead(scene: MakhrajScene.word, word: 'قُلْ')))));
    final painter = tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter).whereType<MakhrajHeadPainter>().first;
    // One shape ahead of the mouth is all there is left to do.
    expect(painter.shapesPainted, lessThanOrEqualTo(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a word said again paints no shape again', (tester) async {
    tester.view.physicalSize = const Size(660, 1000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const Center(child: MakhrajHead(scene: MakhrajScene.word, word: 'قُلْ'))));
    MakhrajHeadPainter painter() => tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter).whereType<MakhrajHeadPainter>().first;
    Future<void> play(double seconds) async {
      for (var t = 0.0; t < seconds; t += 0.033) {
        await tester.pump(const Duration(milliseconds: 33));
      }
    }

    await play(7);
    final painted = painter().shapesPainted;
    expect(painted, greaterThan(10));
    await play(7);
    expect(painter().shapesPainted, painted);
    await tester.pumpWidget(const SizedBox());
  });
}
