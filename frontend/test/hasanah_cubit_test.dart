import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/app/cubit/hasanah_cubit.dart';

void main() {
  group('HasanahCubit account isolation', () {
    test('resets and loads the total for the newly signed-in account', () async {
      final authChanges = StreamController<String?>.broadcast();
      var currentUid = 'old-user';
      final writes = <(String, int)>[];
      final cubit = HasanahCubit(
        authUids: authChanges.stream,
        currentUid: () => currentUid,
        loadTotal: (uid) async => uid == 'old-user' ? 120 : 10,
        writeIncrement: (uid, amount) async => writes.add((uid, amount)),
      );

      await _flushAsync();
      expect(cubit.state, 120);

      currentUid = 'new-user';
      authChanges.add(currentUid);
      await _flushAsync();
      expect(cubit.state, 10);

      cubit.addHasanah(5);
      await _flushAsync();
      expect(cubit.state, 15);
      expect(writes, [('new-user', 5)]);

      await cubit.close();
      await authChanges.close();
    });

    test('ignores a slow response from the previously signed-in account', () async {
      final authChanges = StreamController<String?>.broadcast();
      final oldTotal = Completer<int>();
      final newTotal = Completer<int>();
      var currentUid = 'old-user';
      final cubit = HasanahCubit(
        authUids: authChanges.stream,
        currentUid: () => currentUid,
        loadTotal: (uid) => uid == 'old-user' ? oldTotal.future : newTotal.future,
        writeIncrement: (_, _) async {},
      );

      currentUid = 'new-user';
      authChanges.add(currentUid);
      await _flushAsync();
      expect(cubit.state, isNull);

      oldTotal.complete(999);
      await _flushAsync();
      expect(cubit.state, isNull);

      newTotal.complete(7);
      await _flushAsync();
      expect(cubit.state, 7);

      await cubit.close();
      await authChanges.close();
    });

    test('clears the total on sign out and refuses unsigned increments', () async {
      final authChanges = StreamController<String?>.broadcast();
      String? currentUid = 'user';
      var writeCount = 0;
      final cubit = HasanahCubit(
        authUids: authChanges.stream,
        currentUid: () => currentUid,
        loadTotal: (_) async => 45,
        writeIncrement: (_, _) async => writeCount++,
      );

      await _flushAsync();
      expect(cubit.state, 45);

      currentUid = null;
      authChanges.add(null);
      await _flushAsync();
      expect(cubit.state, isNull);

      cubit.addHasanah(10);
      expect(cubit.state, isNull);
      expect(writeCount, 0);

      await cubit.close();
      await authChanges.close();
    });

    test('a total that could not be read is unknown, not 0, and is asked for again', () async {
      var online = false;
      final written = <int>[];
      final cubit = HasanahCubit(
        authUids: const Stream.empty(),
        currentUid: () => 'user',
        loadTotal: (_) async => online ? 300 + written.fold(0, (a, b) => a + b) : throw Exception('offline'),
        writeIncrement: (_, amount) async => written.add(amount),
      );
      await _flushAsync();
      expect(cubit.state, isNull);

      online = true;
      cubit.addHasanah(20);
      await _flushAsync();
      await _flushAsync();
      expect(cubit.state, 320);
      cubit.retry();
      await _flushAsync();
      expect(cubit.state, 320);
      await cubit.close();
    });
  });
}

Future<void> _flushAsync() => Future<void>.delayed(Duration.zero);
