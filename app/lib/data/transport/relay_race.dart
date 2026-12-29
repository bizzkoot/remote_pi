// Happy-eyeballs relay connect.
//
// The app has up to two relay endpoints for the SAME relay: the LAN address
// (primary) and the Mac's Tailscale address (fallback). Only one is reachable
// from a given network, and the unreachable one usually BLACKHOLES (no RST) —
// so a sequential try burns the whole timeout before the working endpoint is
// even dialled.
//
// Instead: start the first candidate; if it hasn't answered within [hedge],
// start the next one in parallel; the first success wins and every other
// in-flight attempt is closed when it eventually resolves.

import 'dart:async';

/// Delay before the runner-up candidate is dialled. On a working LAN the
/// first endpoint answers in tens of ms, so the second one is never started.
const Duration kRelayHedgeDelay = Duration(milliseconds: 350);

/// Hard cap for the whole race (all attempts included).
const Duration kRelayRaceTimeout = Duration(seconds: 10);

/// Connects to the first candidate that answers.
///
/// - [candidates] is tried in order, staggered by [hedge].
/// - [connect] produces the transport; [dispose] closes a transport that lost
///   the race or resolved after the race already gave up.
/// - Throws the last error when every candidate fails, or a [TimeoutException]
///   when nothing answers within [timeout].
Future<T> connectFirstAvailable<T>({
  required List<String> candidates,
  required Future<T> Function(String url) connect,
  required Future<void> Function(T value) dispose,
  void Function(String url)? onWin,
  Duration hedge = kRelayHedgeDelay,
  Duration timeout = kRelayRaceTimeout,
}) async {
  if (candidates.isEmpty) {
    throw StateError('connectFirstAvailable: no relay candidate');
  }
  final winner = Completer<T>();
  var abandoned = false;
  Object? lastError;
  var failures = 0;

  void launch(String url) {
    unawaited(
      connect(url).timeout(timeout).then<void>(
        (t) {
          if (winner.isCompleted || abandoned) {
            unawaited(dispose(t).catchError((_) {}));
            return;
          }
          onWin?.call(url);
          winner.complete(t);
        },
        onError: (Object e) {
          lastError = e;
          failures++;
          if (!winner.isCompleted && failures == candidates.length) {
            winner.completeError(lastError!);
          }
        },
      ),
    );
  }

  launch(candidates.first);
  for (var i = 1; i < candidates.length; i++) {
    final url = candidates[i];
    unawaited(
      Future<void>.delayed(hedge * i).then((_) {
        if (!winner.isCompleted && !abandoned) launch(url);
      }),
    );
  }

  try {
    return await winner.future.timeout(timeout);
  } on TimeoutException {
    abandoned = true;
    throw TimeoutException(
      'No relay candidate answered within ${timeout.inSeconds}s',
    );
  } catch (_) {
    abandoned = true;
    rethrow;
  }
}
