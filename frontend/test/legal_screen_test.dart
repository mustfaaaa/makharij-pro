// The Terms and Privacy pages, and the line on sign-up that links to them.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:frontend/features/authentication/presentation/screens/register_screen.dart';
import 'package:frontend/features/settings/presentation/screens/legal_screen.dart';
import 'package:frontend/routes/route_names.dart';

void main() {
  Future<void> pumpSignUp(WidgetTester tester) async {
    // Wide, because the test font's letters are far wider than the app's.
    tester.view.physicalSize = const Size(2400, 3600);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final router = GoRouter(initialLocation: RoutePaths.register, routes: [
      GoRoute(path: RoutePaths.register, builder: (c, s) => const RegisterScreen()),
      GoRoute(path: RoutePaths.terms, builder: (c, s) => const LegalScreen.terms()),
      GoRoute(path: RoutePaths.privacy, builder: (c, s) => const LegalScreen.privacy()),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  bool? ticked(WidgetTester tester) => tester.widget<Checkbox>(find.byType(Checkbox)).value;

  for (final title in ['Terms of Service', 'Privacy Policy']) {
    testWidgets('$title opens from sign-up and leaves the tick as it was', (tester) async {
      await pumpSignUp(tester);
      await tester.enterText(find.byType(TextField).first, 'Amina');
      final before = ticked(tester);

      await tester.tapOnText(find.textRange.ofSubstring(title));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, title), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(ticked(tester), before);
      expect(find.text('Amina'), findsOneWidget, reason: 'the form must survive reading the page');
    });
  }

  testWidgets('the rest of the line still toggles the tick', (tester) async {
    await pumpSignUp(tester);
    final before = ticked(tester);
    await tester.tapOnText(find.textRange.ofSubstring('I agree'));
    await tester.pump();
    expect(ticked(tester), isNot(before));
  });

  testWidgets('both pages fit a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final page in const [LegalScreen.terms(), LegalScreen.privacy()]) {
      await tester.pumpWidget(MaterialApp(
        home: MediaQuery(data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.6)), child: page),
      ));
      await tester.scrollUntilVisible(find.text(page.sections.last.title), 300);
      expect(tester.takeException(), isNull);
    }
  });
}
