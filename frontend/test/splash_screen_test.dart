import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/features/splash/presentation/screens/splash_screen.dart';
import 'package:frontend/features/splash/presentation/widgets/makharij_launch.dart';

void main() {
  testWidgets('every fresh splash uses the full makhraj animation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));

    final launch = tester.widget<MakharijLaunch>(find.byType(MakharijLaunch));
    expect(launch.full, isTrue);
  });
}
