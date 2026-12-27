// The reading page follows the reciter to every word, not only to every ayah:
// 2:25 and 2:26 are taller than a phone's page, and the words being recited used
// to go on out of sight, under the recording dock.
import 'dart:async';

import 'package:firebase_core/firebase_core.dart' show FirebaseException;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/features/quran/presentation/screens/surah_details_screen.dart';
import 'package:frontend/features/quran/presentation/widgets/mushaf_paragraph.dart';
import 'package:frontend/features/recitation/presentation/bloc/recitation_cubit.dart';
import 'package:frontend/features/recitation/presentation/bloc/recitation_state.dart';
import 'package:frontend/app/cubit/quran_script_cubit.dart';
import 'package:frontend/app/cubit/verse_text_size_cubit.dart';
import 'package:frontend/services/live_recitation_channel.dart';
import 'package:frontend/services/quran_script_repository.dart';
import 'package:frontend/services/service_locator.dart';

class _Reciting extends RecitationCubit {
  void at(int ayah, int word) => emit(state.copyWith(
        status: RecitationStatus.listening,
        liveConnected: true,
        livePosition: LivePosition(surah: 2, ayah: ayah, wordIndex: word, globalIndex: word),
      ));
}

/// [page], with its text on it, and what closes it again.
Future<(_Reciting, Future<void> Function())> _open(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  await tester.runAsync(() async {
    await Services.prefs.load();
    await QuranScriptRepository.instance.ensureLoaded();
  });
  // No sign-in and no audio plugin here: the page shows the text without them.
  final report = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exception is! MissingPluginException) report?.call(details);
  };
  final cubit = _Reciting();
  await runZonedGuarded(() => tester.pumpWidget(MultiBlocProvider(
    providers: [
      BlocProvider<RecitationCubit>.value(value: cubit),
      BlocProvider(create: (_) => VerseTextSizeCubit()),
      BlocProvider(create: (_) => QuranScriptCubit()),
    ],
    child: MaterialApp(home: page),
  )), (error, _) {
    if (error is! FirebaseException) throw error;
  });
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 50));
    if (cubit.state.ayahs.isNotEmpty && find.byType(MushafParagraph).evaluate().isNotEmpty) break;
  }
  expect(cubit.state.ayahs, isNotEmpty);
  return (
    cubit,
    () async {
      await tester.pumpWidget(const SizedBox());
      await cubit.close();
      FlutterError.onError = report;
    },
  );
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    GoogleFonts.config.allowRuntimeFetching = false;
    // The Qari player and the microphone are not part of this.
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['xyz.luan/audioplayers.global', 'xyz.luan/audioplayers', 'com.llfbandit.record/messages']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
  });

  testWidgets('every word of ayat 1 to 30 of Al-Baqarah is on screen when it is recited', (tester) async {
    final (cubit, close) = await _open(tester, const SurahDetailsScreen(surahNumber: 2));

    final hidden = <(int, int)>[];
    for (final ayah in cubit.state.ayahs.take(30)) {
      final words = ayah.arabicText.split(' ').length;
      for (var word = 0; word < words; word++) {
        cubit.at(ayah.number, word);
        await tester.pump();
        // The page takes a few frames to reach text it had not laid out yet.
        for (var frame = 0; frame < (word == 0 ? 12 : 4); frame++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        Rect? line;
        for (final state in tester.stateList<MushafParagraphState>(find.byType(MushafParagraph))) {
          final spot = state.locate(ayah.number, word: word);
          if (spot != null) line = spot.rect.shift(spot.box.localToGlobal(Offset.zero));
        }
        if (line == null || line.top < 56 || line.bottom > 844 - 150) hidden.add((ayah.number, word));
      }
    }
    await close();
    expect(hidden, isEmpty);
  });

  // An ayah mostly begins on the line the one before it ends on, and that line
  // is what is at the top once the page has gone to it: each "Continue reading"
  // put the reader an ayah further back.
  for (final ayah in [3, 4, 5, 6, 40]) {
    testWidgets('opened at ayah $ayah, that is the ayah remembered', (tester) async {
      final (_, close) = await _open(tester, SurahDetailsScreen(surahNumber: 25, scrollToAyah: ayah));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      final last = Services.prefs.lastRead;
      expect((last?.surah, last?.ayah), (25, ayah));

      // Read on from there, past the end of the ayah, the place is the
      // reader's own again.
      for (var i = 0; i < 2; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -600));
        await tester.pumpAndSettle();
      }
      expect(Services.prefs.lastRead!.ayah, greaterThan(ayah));
      await close();
    });
  }
}
