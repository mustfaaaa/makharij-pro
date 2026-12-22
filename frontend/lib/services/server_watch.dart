import 'dart:async';

/// The server stopped answering while something was being waited for.
class ServerLost implements Exception {
  const ServerLost();
}

/// Waits until [answers] says the server can be reached, asking again [every]
/// so often. False when the answer is no longer [wanted].
///
/// [onWaiting] is called once, when the first try fails.
Future<bool> untilServerAnswers({
  required Future<bool> Function() answers,
  required bool Function() wanted,
  void Function()? onWaiting,
  Duration every = const Duration(seconds: 2),
}) async {
  var told = false;
  while (wanted()) {
    if (await answers()) return wanted();
    if (!told && wanted()) {
      told = true;
      onWaiting?.call();
    }
    await Future<void>.delayed(every);
  }
  return false;
}

/// [request], or [ServerLost] once the server has failed to answer [misses]
/// times in a row.
///
/// A connection that dies without a word -- the cable pulled out, the Wi-Fi
/// gone -- reports nothing to the side that is waiting. A recitation finished
/// just as that happened was waited for until every time limit had passed.
Future<T> whileServerAnswers<T>(
  Future<T> request, {
  required Future<bool> Function() answers,
  Duration every = const Duration(seconds: 3),
  int misses = 3,
}) {
  final done = Completer<T>();
  var missed = 0;
  var asking = false;
  final timer = Timer.periodic(every, (_) async {
    if (asking) return;
    asking = true;
    final answered = await answers();
    asking = false;
    missed = answered ? 0 : missed + 1;
    if (missed >= misses && !done.isCompleted) done.completeError(const ServerLost());
  });
  request.then(
    (value) {
      if (!done.isCompleted) done.complete(value);
    },
    onError: (Object error, StackTrace stack) {
      if (!done.isCompleted) done.completeError(error, stack);
    },
  );
  return done.future.whenComplete(timer.cancel);
}
