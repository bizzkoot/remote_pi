// Transport hint used to order relay candidates (LAN vs Tailscale).
//
// This is only a HINT: Android/iOS report Wi-Fi while the LAN relay may be
// blackholed, and report Wi-Fi+mobile together. `connectFirstAvailable`
// hedges the wrong guess within a few hundred ms, so a bad hint costs latency,
// never correctness. Only the radio TYPE is read — never the SSID — so no
// location permission is involved.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Whether the phone is currently on a LAN-like link (Wi-Fi / Ethernet).
/// `false` means mobile data or no link at all.
typedef OnLanReader = Future<bool> Function();

/// Overridable in tests: `readOnLan = () async => true;`
OnLanReader readOnLan = _defaultReadOnLan;

Future<bool> _defaultReadOnLan() async {
  final results = await Connectivity().checkConnectivity();
  return results.any(
    (r) => r == ConnectivityResult.wifi || r == ConnectivityResult.ethernet,
  );
}

/// Emits whenever the OS reports a connectivity change (Wi-Fi ↔ mobile ↔
/// offline). Never throws; a platform without support yields an empty stream.
Stream<void> onNetworkChanged() {
  try {
    return Connectivity().onConnectivityChanged.map<void>((_) {});
  } catch (_) {
    return const Stream<void>.empty();
  }
}

void resetNetworkHintForTest() {
  readOnLan = _defaultReadOnLan;
}
