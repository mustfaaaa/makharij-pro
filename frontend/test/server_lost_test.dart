// The cable came out as a recitation ended: the app waited minutes on a
// connection that no longer existed, with the recording in its hands.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:frontend/features/recitation/presentation/bloc/recitation_cubit.dart';
import 'package:frontend/features/recitation/presentation/bloc/recitation_state.dart';
import 'package:frontend/features/recitation/presentation/screens/processing_screen.dart';
import 'package:frontend/models/recitation_span.dart';
import 'package:frontend/services/live_recitation_channel.dart';
import 'package:frontend/services/server_watch.dart';

class _Waiting extends RecitationCubit {
  void show(RecitationState next) => emit(next);
}

void main() {
  const quick = Duration(milliseconds: 5);

  group('whileServerAnswers', () {
    test('gives the answer while the server is there', () async {
      final answer = Future.delayed(const Duration(milliseconds: 60), () => 'judged');
      expect(await whileServerAnswers(answer, answers: () async => true, every: quick), 'judged');
    });

    test('gives up soon after the server has gone', () async {
      final waited = Stopwatch()..start();
      await expectLater(
        whileServerAnswers(Completer<String>().future, answers: () async => false, every: quick),
        throwsA(isA<ServerLost>()),
      );
      expect(waited.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('one missed answer is not a lost server', () async {
      var asked = 0;
      final answer = Future.delayed(const Duration(milliseconds: 80), () => 'judged');
      expect(await whileServerAnswers(answer, answers: () async => ++asked % 3 == 0, every: quick), 'judged');
      expect(asked, greaterThan(3));
    });

    test('passes on what went wrong with the request itself', () async {
      await expectLater(
        whileServerAnswers(Future<String>.error(const SocketException('refused')), answers: () async => true),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('untilServerAnswers', () {
    test('waits, says so once, and goes on when the server is back', () async {
      var asked = 0, told = 0;
      final reached = await untilServerAnswers(
          answers: () async => ++asked == 4, wanted: () => true, onWaiting: () => told++, every: quick);
      expect((reached, asked, told), (true, 4, 1));
    });

    test('says nothing when the server is there', () async {
      var told = 0;
      await untilServerAnswers(answers: () async => true, wanted: () => true, onWaiting: () => told++, every: quick);
      expect(told, 0);
    });

    test('stops when the reciter leaves', () async {
      var asked = 0;
      final reached = await untilServerAnswers(answers: () async {
        asked++;
        return false;
      }, wanted: () => asked < 3, every: quick);
      expect((reached, asked), (false, 3));
    });
  });

  test('the live channel says when its socket has gone', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final theirs = Completer<WebSocket>();
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((_) {});
      theirs.complete(socket);
    });
    final channel = LiveRecitationChannel(
      idToken: () async => 'token',
      endpoint: () async => Uri.parse('ws://127.0.0.1:${server.port}/'),
    );
    expect(await channel.connect(span: RecitationSpan.inSurah(2, fromAyah: 1)), isTrue);
    expect(channel.isConnected, isTrue);
    await (await theirs.future).close();
    await channel.ended.timeout(const Duration(seconds: 5));
    expect(channel.isConnected, isFalse);
  });

  group('slow Wi-Fi is not a dead connection', () {
    const silence = Duration(milliseconds: 600);

    /// A server that has [receipts], and says every 100 ms that a little more
    /// of the voice has come, [times] times over, then nothing.
    Future<LiveRecitationChannel> reciting({required bool receipts, required int times}) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((_) {});
        socket.add('{"type": "ready", "finish": true${receipts ? ', "receipts": true' : ''}}');
        for (var i = 1; i <= times; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          socket.add('{"type": "received", "bytes": ${i * 100}}');
        }
      });
      final channel = LiveRecitationChannel(
        idToken: () async => 'token',
        endpoint: () async => Uri.parse('ws://127.0.0.1:${server.port}/'),
        silence: silence,
      );
      addTearDown(channel.close);
      expect(await channel.connect(span: RecitationSpan.inSurah(2, fromAyah: 1)), isTrue);
      for (var i = 0; i < 50; i++) {
        channel.sendAudio(Uint8List(6400));          // ten seconds of voice, nearly all still on its way
      }
      return channel;
    }

    test('it is kept while the voice still arrives', () async {
      final channel = await reciting(receipts: true, times: 20);
      await Future<void>.delayed(silence * 2.5);
      expect(channel.isConnected, isTrue);
    });

    test('it is given up when nothing arrives any more', () async {
      final channel = await reciting(receipts: true, times: 3);
      await channel.ended.timeout(silence * 4);
      expect(channel.isConnected, isFalse);
    });

    test('a recitation being judged is not waited for on a dead connection', () async {
      final channel = await reciting(receipts: true, times: 1);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(await channel.finish(timeout: const Duration(minutes: 5)).timeout(silence * 4), isNull);
    });

    test('voice is sent as it is taken, and "finish" after all of it', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final got = <Object>[];
      var ahead = 0, taken = 0, had = 0;
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((message) async {
          if (message is String && !message.contains('finish')) {
            socket.add('{"type": "ready", "finish": true, "receipts": true}');
            return;
          }
          got.add(message is String ? 'finish' : (message as List<int>).length);
          if (message is String) return socket.add('{"type": "result", "words": []}');
          had += (message as List<int>).length;
          if (had - taken > ahead) ahead = had - taken;
          final now = had;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          if (now ~/ 64000 > taken ~/ 64000) {
            taken = now;
            socket.add('{"type": "received", "bytes": $now}');
          }
        });
      });
      final channel = LiveRecitationChannel(
        idToken: () async => 'token',
        endpoint: () async => Uri.parse('ws://127.0.0.1:${server.port}/'),
      );
      addTearDown(channel.close);
      expect(await channel.connect(span: RecitationSpan.inSurah(2, fromAyah: 1)), isTrue);
      while (!channel.canFinish) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      for (var i = 0; i < 155; i++) {
        channel.sendAudio(Uint8List(6400));
      }
      final sending = <double>[];
      channel.sending.listen(sending.add);
      expect(await channel.finish(timeout: const Duration(seconds: 10)), {'words': <dynamic>[]});
      expect(sending, isNotEmpty);
      expect(sending, orderedEquals([...sending]..sort()));
      expect(sending.last, inExclusiveRange(0.5, 1));
      expect(got.last, 'finish');
      expect(got.whereType<int>().fold<int>(0, (a, b) => a + b), 155 * 6400);     // none lost
      expect(ahead, lessThanOrEqualTo(96000 + 6400));                             // never far ahead
    });

    test('an older server, which says nothing of it, is left alone', () async {
      final channel = await reciting(receipts: false, times: 0);
      await Future<void>.delayed(silence * 2.5);
      expect(channel.isConnected, isTrue);
    });
  });

  testWidgets('the waiting screen says the recitation is safe', (tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (_) async => null);
    final cubit = _Waiting();
    const checking = RecitationState(status: RecitationStatus.processing, surahNumber: 2);
    cubit.show(checking);
    await tester.pumpWidget(MaterialApp(
      home: BlocProvider<RecitationCubit>.value(value: cubit, child: const ProcessingScreen(surahNumber: 2)),
    ));
    expect(find.text('Checking your recitation'), findsOneWidget);

    cubit.show(checking.copyWith(waitingForServer: true));
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Waiting for the connection'), findsOneWidget);
    expect(find.textContaining('safe on this phone'), findsOneWidget);
    expect(find.textContaining('Taking longer than usual'), findsNothing);

    // Slow Wi-Fi: it says how much has gone, rather than only that it is slow.
    const slow = RecitationState(
        status: RecitationStatus.processing, surahNumber: 2, recordedDuration: Duration(seconds: 80));
    cubit.show(slow.copyWith(sendingProgress: 0.5));
    await tester.pump();
    expect(find.text('Sending your recitation'), findsOneWidget);
    expect(find.text('Sent 0:40 of 1:20'), findsOneWidget);
    cubit.show(cubit.state.copyWith(analysisProgress: 0.25));
    await tester.pump();
    expect(find.text('Checking your recitation'), findsOneWidget);
    expect(find.text('Checked 0:20 of 1:20'), findsOneWidget);

    cubit.show(checking.copyWith(waitingForServer: false));
    await tester.pump();
    expect(find.text('Checking your recitation'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
