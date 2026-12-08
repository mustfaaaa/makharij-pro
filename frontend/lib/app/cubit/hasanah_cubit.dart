import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../services/service_locator.dart';

typedef HasanahTotalLoader = Future<int> Function(String uid);
typedef HasanahIncrementWriter = Future<void> Function(String uid, int amount);

/// Real, persisted running hasanah total for the currently signed-in user.
///
/// The cubit follows auth changes for its entire lifetime because it is
/// provided above the auth flow. This prevents one account's in-memory total
/// from remaining visible after logout and login with another account.
class HasanahCubit extends Cubit<int> {
  HasanahCubit({
    Stream<String?>? authUids,
    String? Function()? currentUid,
    HasanahTotalLoader? loadTotal,
    HasanahIncrementWriter? writeIncrement,
  }) : _currentUid = currentUid ?? (() => Services.auth.currentUser?.uid),
       _loadTotal = loadTotal ?? ((_) => Services.user.getHasanahTotal()),
       _writeIncrement =
           writeIncrement ?? ((_, amount) => Services.user.addHasanahTotal(amount)),
       super(0) {
    final uidStream =
        authUids ?? Services.auth.authStateChanges.map((user) => user?.uid);
    _authSubscription = uidStream.listen(_onAuthChanged);

    // Load immediately as well. Firebase's stream normally emits its current
    // value on listen; duplicate UIDs are ignored by [_onAuthChanged].
    _onAuthChanged(_currentUid());
  }

  final String? Function() _currentUid;
  final HasanahTotalLoader _loadTotal;
  final HasanahIncrementWriter _writeIncrement;
  late final StreamSubscription<String?> _authSubscription;

  String? _activeUid;
  bool _hasAuthState = false;
  int _loadGeneration = 0;

  void _onAuthChanged(String? uid) {
    if (_hasAuthState && uid == _activeUid) return;

    _hasAuthState = true;
    _activeUid = uid;
    final generation = ++_loadGeneration;

    // Never show the previous account's value while the next one is loading.
    emit(0);
    if (uid == null) return;

    unawaited(_loadForUser(uid, generation));
  }

  Future<void> _loadForUser(String uid, int generation) async {
    try {
      final total = await _loadTotal(uid);
      if (!isClosed &&
          generation == _loadGeneration &&
          _activeUid == uid &&
          _currentUid() == uid) {
        emit(total);
      }
    } catch (_) {
      // Keep the safe zero state. A later auth event/app launch can retry.
    }
  }

  void addHasanah(int amount) {
    final uid = _activeUid;
    if (amount <= 0 || uid == null || _currentUid() != uid) return;

    emit(state + amount);
    unawaited(_writeIncrement(uid, amount));
  }

  @override
  Future<void> close() async {
    ++_loadGeneration;
    await _authSubscription.cancel();
    return super.close();
  }
}
