import 'dart:async';
import 'dart:io' show NetworkInterface, InternetAddressType;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'service_locator.dart';

/// Where the backend is. Resolved at runtime, because "the backend" sits at a
/// different address depending on how the app was started:
///
///   - VS Code's "App on phone (Wi-Fi backend)": the address is baked in with
///     --dart-define.
///   - Android Studio, or plain `flutter run`: nothing is baked in, so the app
///     uses the last address that answered on this device.
///   - A phone reached through `adb reverse tcp:8000 tcp:8000`: 127.0.0.1.
///   - The Android emulator: 10.0.2.2 is the machine it runs on.
///   - Desktop or web beside the server: 127.0.0.1.
///
/// Order: what someone set by hand on the device, then the last address that
/// answered, then the build's address, then the local defaults -- and each is
/// only adopted if something really answers /health there. A build made for a
/// server on the internet (an https address) looks nowhere else, unless an
/// address was set by hand in that same build: on a weak network a laptop
/// answered first, or was still set from weeks before, and the phone used that. A failed request
/// re-runs the search once, so starting the server, or plugging in adb,
/// recovers without restarting the app.
///
/// When none answers, the server may only have moved: a home router gave the
/// laptop another address within half an hour. If this device is on the same
/// network as an address it knew, it asks the addresses around that one.
///
/// Release builds do none of this: they take the --dart-define (or
/// [_fallback]) and nothing else, so a shipped app can only talk to the server
/// it was built for.
const String _defineBaseUrl = String.fromEnvironment('API_BASE_URL');

/// Used when nothing else is known. Localhost covers desktop, web, and a phone
/// with `adb reverse` up.
const String _fallback = 'http://127.0.0.1:8000';

/// The port the backend listens on, and the port a local search looks for.
const int _port = 8000;

/// Tried when the configured address does not answer. 10.0.2.2 is the Android
/// emulator's route to the machine it runs on.
const List<String> _probeCandidates = [
  'http://127.0.0.1:8000',
  'http://10.0.2.2:8000',
];

class ApiConfig {
  ApiConfig._();

  static String _base = _defineBaseUrl.isNotEmpty ? normalize(_defineBaseUrl) : _fallback;
  static Future<bool>? _probing;
  static DateTime? _probedAt;
  static final Completer<void> _ready = Completer<void>();

  /// Completes once the first search for the server has finished, or after
  /// [_startupBudget], whichever comes first. Every request waits on it, so no
  /// screen can fire at an address that was only a guess -- and nothing waits
  /// longer than the budget, so a server that is simply down never holds the
  /// app in a loading state.
  static Future<void> get ready => _ready.future;

  static const Duration _startupBudget = Duration(milliseconds: 2500);

  /// The first candidate is the one this device last agreed on, so it gets a
  /// short exclusive try before the rest are raced.
  static const Duration _preferredTimeout = Duration(milliseconds: 700);
  static const Duration _raceTimeout = Duration(milliseconds: 2500);

  /// A failed search is not repeated for this long, so a burst of failing
  /// requests cannot turn into a burst of searches.
  static const Duration _probeCooldown = Duration(seconds: 3);

  /// The base URL every request is built on, without a trailing slash.
  static String get baseUrl => _base;

  /// Whether the address can be changed on the device: in debug builds, and in
  /// profile builds, which are the ones to test and show on a phone because
  /// they run at full speed. True even when the build carried its own address,
  /// so an app installed from VS Code can still be re-pointed from the phone.
  static bool get isConfigurable => !kReleaseMode;

  /// Where the current address came from, for the developer screen.
  static String get source {
    if (_base == Services.prefs.backendBaseUrl) return 'Set on this device';
    if (_defineBaseUrl.isNotEmpty && _base == normalize(_defineBaseUrl)) return 'From this build';
    if (_base == Services.prefs.backendLastGoodUrl) return 'Last address that worked';
    return 'Default';
  }

  /// Called once at startup, after preferences are loaded. Takes the best
  /// address known without touching the network, then checks in the background
  /// that something answers there.
  static void init() {
    if (!isConfigurable) {
      _markReady();
      return;
    }
    _base = candidates().first;
    unawaited(ensureReachable().whenComplete(_markReady));
    // Whatever the network does, requests start no later than this.
    Future<void>.delayed(_startupBudget).then((_) => _markReady());
  }

  static void _markReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  /// Every address worth trying, best first, without duplicates.
  static List<String> candidates({@visibleForTesting String buildAddress = _defineBaseUrl}) {
    var chosen = Services.prefs.backendBaseUrl;
    final lastGood = Services.prefs.backendLastGoodUrl;
    final built = normalize(buildAddress);
    if (built.startsWith('https://') && Services.prefs.backendBaseUrlSetFor != built) chosen = null;
    return <String>{
      // What someone typed into Settings wins: it is the most deliberate.
      if (chosen != null && chosen.isNotEmpty) chosen,
      if (built.startsWith('https://'))
        built
      else ...[
        if (lastGood != null && lastGood.isNotEmpty) lastGood,
        if (built.isNotEmpty) built,
        for (final c in _probeCandidates)
          // The emulator address means nothing anywhere but Android.
          if (c != 'http://10.0.2.2:8000' || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)) c,
        _fallback,
      ],
    }.toList();
  }

  /// Tries the candidates in order and keeps the first that answers. False when
  /// none did. Concurrent calls share one search, so a burst of failed requests
  /// does not start a burst of searches.
  /// [force] is for a search someone asked for -- the Retry beside "Offline",
  /// or Settings testing an address they just typed. Those must really look,
  /// even if a search has just failed; only the app's own automatic retries
  /// respect the cooldown.
  static Future<bool> ensureReachable({bool force = false}) {
    if (!isConfigurable) return Future.value(true);
    final running = _probing;
    if (running != null) return running;
    final last = _probedAt;
    if (!force && last != null && DateTime.now().difference(last) < _probeCooldown) {
      return Future.value(false);
    }
    return _probing = _probe().whenComplete(() {
      _probing = null;
      _probedAt = DateTime.now();
    });
  }

  /// Asks the candidates for /health: the one this device last agreed on
  /// first, on its own, then all the others at once. Racing them matters --
  /// asked one at a time, an address that is merely unreachable costs the full
  /// timeout before the next is tried, and that wait is what the reciter feels.
  static Future<bool> _probe() async {
    final all = <String>{_base, ...candidates()}.toList();
    final preferred = all.first;
    // A server on the internet needs 0.4 to 1 s for its first answer (Mumbai, from Pakistan).
    final patience = preferred.startsWith('https://') ? _raceTimeout : _preferredTimeout;
    if (await canReach(preferred, timeout: patience)) {
      await _use(preferred);
      return true;
    }

    // The preferred one again as well: on slow Wi-Fi it may only have been late.
    final rest = all;
    final winner = Completer<String?>();
    var pending = rest.length;
    for (final candidate in rest) {
      unawaited(canReach(candidate, timeout: _raceTimeout).then((reachable) {
        if (reachable && !winner.isCompleted) winner.complete(candidate);
        pending -= 1;
        if (pending == 0 && !winner.isCompleted) winner.complete(null);
      }));
    }
    final found = await winner.future ?? await _findMoved();
    if (found == null) return false;
    await _use(found);
    return true;
  }

  /// Not looked for more often than this: it asks a whole network.
  static const Duration _movedEvery = Duration(seconds: 20);
  static DateTime? _movedLookedAt;

  /// The server at a new address, on the network where it was last known.
  /// Never on any other network: that takes someone tapping "Find it for me".
  static Future<String?> _findMoved() async {
    if (kIsWeb) return null;
    final last = _movedLookedAt;
    if (last != null && DateTime.now().difference(last) < _movedEvery) return null;
    final here = await _networkPrefixes();
    final near = addressesNear(candidates(), here);
    if (near.isEmpty) return null;
    _movedLookedAt = DateTime.now();
    return firstServerAmong(near);
  }

  /// The addresses of each network in [here] that one of [known] is on: that
  /// one itself, which may only have been slow to answer, then the nearest to
  /// it, as a router mostly hands out one close by.
  @visibleForTesting
  static List<String> addressesNear(Iterable<String> known, Set<String> here) {
    final found = <String>{};
    for (final address in known) {
      final parts = (Uri.tryParse(address)?.host ?? '').split('.');
      final host = parts.length == 4 ? int.tryParse(parts[3]) : null;
      final prefix = parts.take(3).join('.');
      if (host == null || !here.contains(prefix)) continue;
      found.add(address);
      for (var away = 1; away < 255; away++) {
        for (final other in [host - away, host + away]) {
          if (other >= 1 && other <= 254) found.add('http://$prefix.$other:$_port');
        }
      }
    }
    return found.toList();
  }

  /// "192.168.1" for each network this device is on.
  static Future<Set<String>> _networkPrefixes() async {
    final prefixes = <String>{};
    try {
      for (final interface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final address in interface.addresses) {
          if (address.isLoopback) continue;
          final parts = address.address.split('.');
          if (parts.length == 4) prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
        }
      }
    } catch (_) {
      // No list of networks: nowhere to look.
    }
    return prefixes;
  }

  /// The first of [addresses] where a MakharijPro server answers, or null.
  ///
  /// They are asked a few more at a time, [every] so often, and each is given
  /// [patience]: over home Wi-Fi that had been quiet, the laptop's first answer
  /// took up to 6.2 s (0.04 s from then on), and a search that waited 0.9 s for
  /// each address went past it.
  @visibleForTesting
  static Future<String?> firstServerAmong(
    List<String> addresses, {
    Future<bool> Function(String address, Duration patience)? isServer,
    int together = 32,
    Duration every = const Duration(milliseconds: 600),
    Duration patience = const Duration(seconds: 9),
  }) async {
    final ask = isServer ?? _isServer;
    final found = Completer<String?>();
    final asked = <Future<void>>[];
    for (var start = 0; start < addresses.length && !found.isCompleted; start += together) {
      for (final address in addresses.skip(start).take(together)) {
        asked.add(ask(address, patience).then((ours) {
          if (ours && !found.isCompleted) found.complete(address);
        }));
      }
      await Future.any([found.future, Future<void>.delayed(every)]);
    }
    unawaited(Future.wait(asked).then((_) {
      if (!found.isCompleted) found.complete(null);
    }));
    return found.future;
  }

  /// Whether what answers at [address] is this app's server, and not some
  /// other machine that happens to use the same port.
  static Future<bool> _isServer(String address, Duration patience) async {
    try {
      final response = await http.get(Uri.parse('$address/health')).timeout(patience);
      return response.statusCode == 200 && response.body.contains('"analysis_version"');
    } catch (_) {
      return false;
    }
  }

  /// Uses [address] from the next call on, and remembers it as the last one
  /// that worked. That is what lets an Android Studio run -- which carries no
  /// address of its own -- find the server a VS Code run had found.
  static Future<void> _use(String address) async {
    _base = address;
    if (Services.prefs.backendLastGoodUrl != address) {
      await Services.prefs.setBackendLastGoodUrl(address);
    }
  }

  /// Whether the server answers right now, wherever it is found.
  static Future<bool> serverAnswers() => isConfigurable
      ? ensureReachable(force: true)
      : canReach(_base, timeout: const Duration(seconds: 5));

  /// Whether the address in use is still there, asked patiently: with a
  /// recording on its way over slow Wi-Fi the answer has taken 3.4 s.
  static Future<bool> stillThere([String? address]) =>
      canReach(address ?? _base, timeout: const Duration(seconds: 6));

  /// One quick health check. Short timeout: this runs while someone waits.
  static Future<bool> canReach(String candidate, {Duration timeout = const Duration(milliseconds: 1500)}) async {
    try {
      final response = await http.get(Uri.parse('$candidate/health')).timeout(timeout);
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Looks for the server on the network this device is on: the machine running
  /// it is nearly always another address in the same range. Only ever started
  /// by someone tapping "Find it for me", and never in a release build. Returns the
  /// address it found, or null.
  static Future<String?> findOnLocalNetwork() async {
    if (!isConfigurable || kIsWeb) return null;
    final found = await firstServerAmong([
      for (final prefix in await _networkPrefixes())
        for (var host = 1; host < 255; host++) 'http://$prefix.$host:$_port',
    ]);
    if (found != null) await setBaseUrl(found);
    return found;
  }

  /// Saves an address typed (or found) on the device and uses it from the next
  /// call on. An empty value clears it and falls back to the other candidates.
  ///
  /// A typed address is not recorded as "the last one that worked" -- that
  /// title belongs to an address something actually answered on, and is what
  /// a later build with no address of its own falls back to.
  static Future<void> setBaseUrl(String? value) async {
    final cleaned = normalize(value ?? '');
    await Services.prefs.setBackendBaseUrl(cleaned.isEmpty ? null : cleaned, setFor: normalize(_defineBaseUrl));
    _base = cleaned.isEmpty ? candidates().first : cleaned;
    _probedAt = null; // the next failure may search again straight away
  }

  /// Accepts what a person would actually type -- "192.168.18.178",
  /// "192.168.18.178:8000", a trailing slash -- and returns a usable base URL.
  static String normalize(String input) {
    var value = input.trim();
    if (value.isEmpty) return '';
    if (!value.contains('://')) value = 'http://$value';
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return '';
    if (uri.hasPort) return '${uri.scheme}://${uri.host}:${uri.port}';
    // Only a plain http address gets the development port. An https address
    // with no port is a deployed server on 443, and appending 8000 to it would
    // quietly point a release build at nothing.
    return uri.scheme == 'http' ? '${uri.scheme}://${uri.host}:$_port' : '${uri.scheme}://${uri.host}';
  }
}
