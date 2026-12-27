import 'dart:async';

import 'package:flutter/foundation.dart';

import '../features/qaida/data/qaida_service.dart';
import 'server_cache.dart';
import 'service_locator.dart';

/// Whoever signs in on this phone sees their own history, Qaida and place in
/// the Quran, and nothing of whoever signed out.
///
/// The pages behind the tabs are built anew at sign-in, but what the services
/// keep between pages outlives them.
class AccountWatch {
  AccountWatch._();

  static StreamSubscription<String?>? _subscription;
  static String? _uid;
  static bool _known = false;

  /// Called once, from `main()`.
  static void start() {
    _subscription ??= Services.auth.authStateChanges.map((user) => user?.uid).listen(changed);
  }

  @visibleForTesting
  static void changed(String? uid) {
    if (_known && uid == _uid) return;
    final starting = !_known;
    _known = true;
    _uid = uid;
    if (uid != null) unawaited(Services.prefs.openedBy(uid));
    if (starting) return;                              // nothing has been asked for yet
    ServerCache.invalidate();
    unawaited(QaidaService.instance.loadProgress());
  }
}
