import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/shared/ui/ornaments.dart';

void main() {
  testWidgets("a surah's name stands in the middle of its frame", (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [SurahCartouche(nameArabic: 'سورة', subtitle: '4 ayahs')],
      ),
    ));
    final frame = tester.getCenter(find.byType(SurahCartouche)).dx;
    expect(tester.getCenter(find.text('سورة')).dx, moreOrLessEquals(frame, epsilon: 0.5));
    expect(tester.getCenter(find.text('4 ayahs')).dx, moreOrLessEquals(frame, epsilon: 0.5));
  });
}
