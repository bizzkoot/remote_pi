import 'dart:async';

import 'package:app/data/transport/relay_race.dart';
import 'package:flutter_test/flutter_test.dart';

/// Fake endpoint set: each url is answered (or hangs) by a Completer.
class _Endpoints {
  final dialled = <String>[];
  final _pending = <String, Completer<String>>{};

  Future<String> dial(String url) {
    dialled.add(url);
    return (_pending[url] = Completer<String>()).future;
  }

  void answer(String url) => _pending[url]!.complete('transport:$url');
  void fail(String url, Object error) => _pending[url]!.completeError(error);
}

void main() {
  test('fast first answer wins without dialling the second', () async {
    final ep = _Endpoints();
    final disposed = <String>[];
    final future = connectFirstAvailable<String>(
      candidates: ['lan', 'tailscale'],
      connect: ep.dial,
      dispose: (t) async => disposed.add(t),
      hedge: const Duration(milliseconds: 30),
    );
    ep.answer('lan');
    expect(await future, 'transport:lan');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(ep.dialled, ['lan']);
    expect(disposed, isEmpty);
  });

  test('blackholed first candidate → second wins after the hedge', () async {
    final ep = _Endpoints();
    final disposed = <String>[];
    final future = connectFirstAvailable<String>(
      candidates: ['lan', 'tailscale'],
      connect: ep.dial,
      dispose: (t) async => disposed.add(t),
      hedge: const Duration(milliseconds: 30),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(ep.dialled, ['lan', 'tailscale']);
    ep.answer('tailscale');
    expect(await future, 'transport:tailscale');

    // The loser resolving late must be closed, not leaked.
    ep.answer('lan');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(disposed, ['transport:lan']);
  });

  test('all candidates failing throws the last error', () async {
    final ep = _Endpoints();
    final future = connectFirstAvailable<String>(
      candidates: ['lan', 'tailscale'],
      connect: ep.dial,
      dispose: (_) async {},
      hedge: const Duration(milliseconds: 10),
    );
    ep.fail('lan', StateError('lan down'));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    ep.fail('tailscale', StateError('tailscale down'));
    await expectLater(future, throwsStateError);
  });

  test('no candidate answering within timeout throws TimeoutException', () async {
    final ep = _Endpoints();
    final disposed = <String>[];
    await expectLater(
      connectFirstAvailable<String>(
        candidates: ['lan'],
        connect: ep.dial,
        dispose: (t) async => disposed.add(t),
        timeout: const Duration(milliseconds: 40),
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('empty candidate list is a programming error', () async {
    await expectLater(
      connectFirstAvailable<String>(
        candidates: const [],
        connect: (_) async => 'x',
        dispose: (_) async {},
      ),
      throwsStateError,
    );
  });
}
