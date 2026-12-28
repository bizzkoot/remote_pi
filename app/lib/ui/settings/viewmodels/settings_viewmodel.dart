import 'package:app/data/actions/actions_repository.dart';
import 'package:app/data/mesh/mesh_sync_service.dart';
import 'package:app/data/preferences/preferences.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/data/transport/relay_config.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/ui/core/viewmodel/viewmodel.dart';
import 'package:app/ui/settings/states/settings_state.dart';

/// Settings is config-only (nickname + revoke). The peer switcher moved
/// to Home; the connection itself is shared and owned by
/// [ConnectionManager] from app boot (plano 12). Revoke side-effect:
/// re-subscribe the relay's presence push so the removed epk is dropped.
class SettingsViewModel extends ViewModel<SettingsState> {
  final PairingStorage _storage;
  final Preferences _prefs;
  final ConnectionManager _conn;

  /// Optional in tests; required in production. The revoke flow drives
  /// it explicitly with `allowEmpty:true` so a revoke of the last
  /// remaining peer still propagates to the relay — without it, the
  /// safety net in [MeshSyncService] refuses to publish members=[] and
  /// the next `pullOnDemand` resurrects the peer from the stale blob.
  final MeshSyncService? _meshSync;
  /// Plan/74 — optional in tests; required in production for "Shut down Mac".
  final IActionsRepository? _actions;
  bool _disposed = false;

  SettingsViewModel(this._storage, this._prefs, this._conn, [this._meshSync, this._actions])
    : super(const SettingsLoading()) {
    _load();
  }

  Future<void> _load() async {
    final peers = await _storage.listPeers();
    if (_disposed) return;
    if (peers.isEmpty) {
      emit(const SettingsNoPeer());
      return;
    }
    emit(SettingsList(peers: peers));
  }

  /// Set or clear the local nickname for the peer at [epk].
  Future<void> setNickname(String epk, String? nickname) async {
    final s = state;
    if (s is! SettingsList) return;
    PeerRecord? target;
    for (final p in s.peers) {
      if (p.remoteEpk == epk) {
        target = p;
        break;
      }
    }
    if (target == null) return;
    final trimmed = nickname?.trim();
    final normalized = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final updated = target.copyWith(nickname: normalized);
    await _storage.savePeer(updated);
    await _load();
  }

  /// Effective relay URL the app is connecting to right now.
  String get effectiveRelayUrl => resolveRelayUrl(_prefs);

  /// User-set override for the relay URL. If `null`, the app is using the
  /// default endpoint [kDefaultRelayUrl].
  String get relayUrlOverride => _prefs.relayUrl ?? kDefaultRelayUrl;

  /// Optional fallback relay URL (e.g. the Mac's Tailscale URL). '' when unset.
  String get fallbackRelayUrlOverride => _prefs.fallbackRelayUrl ?? '';

  Future<String?> saveRelayUrl(String? value) =>
      saveRelayUrls(primary: value ?? '', fallback: _prefs.fallbackRelayUrl);

  /// Persist the primary relay URL and the optional fallback, then reconnect
  /// so the new endpoints are tried immediately. Empty [fallback] clears it.
  Future<String?> saveRelayUrls({
    required String primary,
    String? fallback,
  }) async {
    final p = primary.trim();
    if (p.isEmpty) {
      return 'Enter a URL or clear the field to use the default relay.';
    }
    final reason = relayUrlValidationMessage(p);
    if (reason != null) return reason;
    final f = (fallback ?? '').trim();
    if (f.isNotEmpty) {
      final fbReason = relayUrlValidationMessage(f);
      if (fbReason != null) return 'Fallback: $fbReason';
    }
    await _prefs.setRelayUrl(p);
    await _prefs.setFallbackRelayUrl(f.isEmpty ? null : f);

    await _conn.disconnect();
    _conn.boot(preferredEpk: _prefs.selectedPeerEpk);
    return null;
  }

  /// Ask the Mac for its Tailscale fallback relay URL and store it as the
  /// fallback (so off-LAN reconnects work without typing it). Returns null on
  /// success or an error message for the UI.
  Future<String?> detectTailscaleUrl() async {
    final actions = _actions;
    if (actions == null) return 'Not connected';
    try {
      final url = await actions.getTailscaleUrl();
      if (url == null || url.isEmpty) {
        return 'Tailscale not detected on the Mac (is it running there?)';
      }
      final reason = relayUrlValidationMessage(url);
      if (reason != null) return reason;
      await _prefs.setFallbackRelayUrl(url);
      await _conn.disconnect();
      _conn.boot(preferredEpk: _prefs.selectedPeerEpk);
      return null;
    } on ActionFailure catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  /// Revoke pairing locally. Drops the peer from the relay's presence
  /// subscription too so we stop receiving updates about a peer that no
  /// longer exists on this device. Clears the selected pointer when it
  /// matches. If this was the LAST peer, also resets
  /// `onboardingCompleted=false` so the next boot lands on /onboarding
  /// (matches user expectation of "revoke = start fresh").
  Future<void> revoke(String epk) async {
    final wasActive = _conn.activePeer?.remoteEpk == epk;
    if (_prefs.selectedPeerEpk == epk) {
      await _prefs.setSelectedPeerEpk(null);
    }
    // Use the SILENT delete so the storage mutation hook does not
    // auto-publish a members=[] blob through the safety-net guard
    // (which would refuse it for the last-peer case and leave the
    // relay holding stale state). We publish ourselves below with
    // `allowEmpty:true` — the only place in the app that opts out of
    // the empty-on-existing safety net.
    await _storage.deletePeerSilent(epk);
    final remaining = await _storage.listPeers();
    if (_meshSync != null) {
      // ignore: unawaited_futures
      _meshSync.publish(allowEmpty: remaining.isEmpty);
    }
    _conn.subscribeToPeers(remaining.map((p) => p.remoteEpk).toList());
    // If the revoked peer was the one currently driving the connection,
    // tear it down so we don't keep talking to a peer the user just
    // removed. If others remain, fall back to one of them; otherwise
    // disconnect cleanly.
    if (wasActive) {
      await _conn.disconnect();
      if (remaining.isNotEmpty) {
        final fallback = remaining.first;
        await _prefs.setSelectedPeerEpk(fallback.remoteEpk);
        // ignore: unawaited_futures
        _conn.boot(preferredEpk: fallback.remoteEpk);
      }
    }
    if (remaining.isEmpty) {
      await _prefs.setOnboardingCompleted(false);
    }
    await _load();
  }

  /// Plan/74 — power off the Mac running the paired Pi. Returns an error
  /// message, or null when the Pi ACKed (it powers off right after).
  Future<String?> shutdownHost() async {
    final actions = _actions;
    if (actions == null) return 'Actions unavailable';
    try {
      await actions.shutdownHost();
      return null;
    } on ActionFailure catch (e) {
      return e.message;
    } catch (e) {
      return '$e';
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
