import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/features/practice_plan/presentation/screens/practice_plan_screen.dart';
import 'package:frontend/features/quran/presentation/widgets/juz_list.dart';
import 'package:frontend/models/tajweed_error.dart';
import 'package:frontend/services/practice_plan_service.dart';
import 'package:frontend/services/service_locator.dart';
import 'package:frontend/shared/ui/geometric_pattern.dart';
import 'package:frontend/shared/ui/system_bars.dart';
import 'package:frontend/shared/ui/tajweed_marks.dart';
import 'package:frontend/theme/app_colors.dart';
import 'package:frontend/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What was wrong when the app was looked through on the phone itself.
void main() {
  Color shade(WidgetTester tester) => (tester
          .widget<AnimatedContainer>(find.byKey(const ValueKey('status-bar-shade')))
          .decoration! as BoxDecoration)
      .color!;

  Brightness? clock(WidgetTester tester) => tester
      .widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.byType(AnnotatedRegion<SystemUiOverlayStyle>).first)
      .value
      .statusBarIconBrightness;

  testWidgets('a photo header has a light clock, and the page under it a dark one on a strip of its own',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(800, 600), padding: EdgeInsets.only(top: 30), disableAnimations: true),
        child: StatusBarShade(
          headerExtent: 200,
          headerColor: Colors.black,
          darkHeader: true,
          child: ListView(children: const [SizedBox(height: 3000)]),
        ),
      ),
    ));
    expect(clock(tester), Brightness.light);
    expect(shade(tester).a, 0);

    await tester.drag(find.byType(ListView), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(clock(tester), Brightness.light);
    expect(shade(tester).a, greaterThan(0.8));

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(clock(tester), Brightness.dark);
    expect(shade(tester), AppColors.background);
  });

  testWidgets("a list that scrolls sideways inside the page does not move the clock's strip", (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: StatusBarShade(
        headerExtent: 200,
        headerColor: Colors.black,
        child: ListView(children: [
          SizedBox(height: 80, child: ListView(scrollDirection: Axis.horizontal, children: const [SizedBox(width: 3000)])),
        ]),
      ),
    ));
    await tester.drag(find.byType(ListView).last, const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(shade(tester).a, 0);
  });

  testWidgets("the practice plan's back arrow is light on its dark header", (tester) async {
    SharedPreferences.setMockInitialValues({});
    Services.practicePlan = DummyPracticePlanService();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.build(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PracticePlanScreen())),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    final arrow = find.descendant(of: find.byType(BackButton), matching: find.byType(Icon));
    expect(IconTheme.of(tester.element(arrow)).color, AppColors.textOnPhoto);
  });

  testWidgets('the star lattice stays inside its own box', (tester) async {
    await tester.pumpWidget(const Center(
      child: SizedBox(width: 100, height: 70, child: GeometricPattern(color: Colors.green)),
    ));
    expect(
      find.descendant(of: find.byType(GeometricPattern), matching: find.byType(CustomPaint)),
      paints..clipRect(rect: const Rect.fromLTWH(0, 0, 100, 70)),
    );
  });

  testWidgets("a juz's Arabic name stands against the edge", (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.build(), home: const Scaffold(body: CustomScrollView(slivers: [JuzSliverList()]))));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    final names = find.byWidgetPredicate((w) => w is Text && w.textDirection == TextDirection.rtl);
    expect(names, findsWidgets);
    final edges = {for (final e in names.evaluate()) tester.getRect(find.byWidget(e.widget)).right.round()};
    expect(edges, hasLength(1));
  });

  test('a ghunnah made where none belongs is not headed "may need more hold"', () {
    const said = 'The "ن" is said clearly here, with no ghunnah (izhar). A nasal hum came through.';
    expect(TajweedCopy.headline(TajweedErrorType.ghunnah, said), 'No ghunnah here');
    expect(TajweedCopy.headline(TajweedErrorType.ghunnah, 'Hold it for two counts.'), 'Ghunnah may need more hold');
  });
}
