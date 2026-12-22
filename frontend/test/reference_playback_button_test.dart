// "Hear the Qari" vanished under the finger when its clip could not be had.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frontend/features/recitation/presentation/widgets/reference_playback_button.dart';

void main() {
  testWidgets('stays, says it did not load, and can be tried again', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['xyz.luan/audioplayers.global', 'xyz.luan/audioplayers']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    final asked = <String>[];
    var answer = Completer<Uint8List?>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReferencePlaybackButton(
          surahNumber: 2,
          ayahNumber: 4,
          wordIndex: 2,
          fetch: (path) {
            asked.add(path);
            return answer.future;
          },
        ),
      ),
    ));

    await tester.tap(find.text('Hear the Qari'));
    await tester.pump();
    expect(find.text('Loading…'), findsOneWidget);
    answer.complete(null);
    await tester.pump();
    await tester.pump();
    expect(find.text('Qari not loaded. Try again'), findsOneWidget);

    answer = Completer<Uint8List?>();
    await tester.tap(find.text('Qari not loaded. Try again'));
    await tester.pump();
    expect(find.text('Loading…'), findsOneWidget);
    expect(asked, hasLength(2));
    expect(asked.first, '/api/v1/rattil/word?surah=2&ayah=4&word_index=2&index_base=display&qari_id=alafasy');
    answer.complete(null);
    await tester.pump();
  });
}
