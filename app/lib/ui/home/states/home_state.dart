import 'package:app/data/transport/connection_manager.dart'
    show ConnectionManager;
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;

sealed class HomeState {
  const HomeState();
}

/// Plan-38 Fase 3 — which presence slice of the Home list is shown.
/// Pure view filter over the existing (peer → room) list; the tabs never
/// reload or regroup data. Default is [all] (see [HomeList.filter]).
///
///   - [all]     — every known session (live + cached/offline).
///   - [online]  — only sessions live on the relay right now.
///   - [offline] — only cached sessions that aren't live.
enum HomeFilter { all, online, offline }

class HomeLoading extends HomeState {
  const HomeLoading();
}

class HomeNoPeer extends HomeState {
  const HomeNoPeer();
}

/// Plan 17 — single row on Home: a Pi room (per-cwd session) bound to
/// a paired Mac. Multiple HomeItems per peer when the Mac runs more
/// than one Pi session. When `roomId == 'main'` (the only room from a
/// legacy/single-cwd Pi), the UI may collapse the cwd subtitle.
class HomeItem {
  final PeerRecord peer;
  final RoomInfo room;

  const HomeItem({required this.peer, required this.room});

  /// Display name preference: explicit room.name → cwd basename →
  /// `<peer-nickname>` → fallback session_name.
  String get displayName {
    if (room.name != null && room.name!.isNotEmpty) return room.name!;
    final cwd = room.cwd;
    if (cwd != null && cwd.isNotEmpty) {
      final last = cwd.split('/').where((s) => s.isNotEmpty).toList();
      if (last.isNotEmpty) return last.last;
    }
    if (peer.nickname != null && peer.nickname!.isNotEmpty) {
      return peer.nickname!;
    }
    return peer.sessionName;
  }

  @override
  bool operator ==(Object other) =>
      other is HomeItem &&
      other.peer.remoteEpk == peer.remoteEpk &&
      other.room == room;

  @override
  int get hashCode => Object.hash(peer.remoteEpk, room);
}

/// Paired peers + their live rooms + presence. Items are derived from
/// `roomsByPeer`: a peer with no announced rooms yet still gets one
/// synthetic item (`roomId='main'`) so the user can enter chat — that
/// covers legacy Pis and the pre-room-announce window after reconnect.
class HomeList extends HomeState {
  final List<PeerRecord> peers;
  final Map<String, PresenceState> statusByEpk;
  final Map<String, List<RoomInfo>> roomsByPeer;

  /// Plan-38 Fase 3 — the selected presence tab. Part of the immutable
  /// state (per the `ViewModel<T>` pattern) so the choice is reactive and
  /// survives presence/rooms/status re-emits. Default [HomeFilter.all].
  final HomeFilter filter;

  const HomeList({
    required this.peers,
    this.statusByEpk = const {},
    this.roomsByPeer = const {},
    this.filter = HomeFilter.all,
  });

  HomeList copyWith({
    List<PeerRecord>? peers,
    Map<String, PresenceState>? statusByEpk,
    Map<String, List<RoomInfo>>? roomsByPeer,
    HomeFilter? filter,
  }) => HomeList(
    peers: peers ?? this.peers,
    statusByEpk: statusByEpk ?? this.statusByEpk,
    roomsByPeer: roomsByPeer ?? this.roomsByPeer,
    filter: filter ?? this.filter,
  );

  /// Flatten to a single ordered list of items: one row per (peer, room).
  /// **Plan-17 follow-up**: peers without any currently-announced rooms
  /// produce ZERO items. Earlier behaviour created a synthetic 'main'
  /// tile for legacy compatibility, but that tile pointed at a (peer,
  /// 'main') destination the Pi was no longer listening on — sending
  /// there got dropped by the relay AND the row felt like a ghost. The
  /// user only wants live rooms in the list.
  ///
  /// Ordering: peers are sorted by display name (nickname → sessionName
  /// → epk prefix), case-insensitive. Within each peer, rooms are
  /// sorted by their display name (room.name → cwd basename → roomId),
  /// also case-insensitive. Keeps the list stable and predictable as
  /// the relay reorders its push payloads.
  List<HomeItem> items({
    String Function(String)? normalizeEpk,
  }) {
    final sortedPeers = [...peers]
      ..sort(
        (a, b) =>
            _peerLabel(a).toLowerCase().compareTo(_peerLabel(b).toLowerCase()),
      );
    final out = <HomeItem>[];
    for (final p in sortedPeers) {
      final key = normalizeEpk != null
          ? normalizeEpk(p.remoteEpk)
          : p.remoteEpk;
      final rooms = roomsByPeer[key];
      if (rooms == null || rooms.isEmpty) continue;
      // The `__supervisor__` control room is an internal plumbing room (host
      // actions with 0 sessions) — never list it as a session the user could
      // open and close by mistake.
      final sortedRooms = [
        ...rooms.where((r) => r.roomId != ConnectionManager.supervisorRoomId),
      ]
        ..sort(
          (a, b) => _roomLabel(
            a,
          ).toLowerCase().compareTo(_roomLabel(b).toLowerCase()),
        );
      for (final r in sortedRooms) {
        out.add(HomeItem(peer: p, room: r));
      }
    }
    return out;
  }

  static String _peerLabel(PeerRecord p) {
    if (p.nickname != null && p.nickname!.isNotEmpty) return p.nickname!;
    if (p.sessionName.isNotEmpty) return p.sessionName;
    return p.remoteEpk;
  }

  static String _roomLabel(RoomInfo r) => HomeProject.sessionLabel(r);

  @override
  bool operator ==(Object other) =>
      other is HomeList &&
      other.filter == filter &&
      listEquals(other.peers, peers) &&
      mapEquals(other.statusByEpk, statusByEpk) &&
      mapEquals(other.roomsByPeer, roomsByPeer);

  @override
  int get hashCode => Object.hash(
    filter,
    Object.hashAll(peers),
    Object.hashAllUnordered(
      statusByEpk.entries.map((e) => '${e.key}:${e.value.runtimeType}'),
    ),
    Object.hashAllUnordered(
      roomsByPeer.entries.map((e) => '${e.key}:${e.value.length}'),
    ),
  );
}

/// One project card on Home: every session (room) of the same folder under a
/// paired peer. Rooms without a `cwd` can't be grouped, so each becomes its own
/// single-session project.
class HomeProject {
  final PeerRecord peer;

  /// Folder path shared by [sessions], or null for an ungrouped room.
  final String? cwd;
  final List<RoomInfo> sessions;

  const HomeProject({required this.peer, required this.sessions, this.cwd});

  /// Project label: folder basename → first session name → peer label.
  String get displayName {
    final path = cwd;
    if (path != null && path.isNotEmpty) {
      final segs = path.split('/').where((s) => s.isNotEmpty).toList();
      if (segs.isNotEmpty) return segs.last;
    }
    if (sessions.isNotEmpty) {
      final first = sessionLabel(sessions.first);
      if (first.isNotEmpty) return first;
    }
    return HomeList._peerLabel(peer);
  }

  /// Session row label: room name → cwd basename → roomId.
  static String sessionLabel(RoomInfo r) {
    if (r.name != null && r.name!.isNotEmpty) return r.name!;
    final cwd = r.cwd;
    if (cwd != null && cwd.isNotEmpty) {
      final segs = cwd.split('/').where((s) => s.isNotEmpty).toList();
      if (segs.isNotEmpty) return segs.last;
    }
    return r.roomId;
  }

  /// Group [items] by (peer, cwd). Sessions inside a project: live first, then
  /// most recent, then label. Projects: peer label, then project label.
  static List<HomeProject> group(
    List<HomeItem> items, {
    bool Function(String epk, String roomId)? isLive,
  }) {
    final byKey = <String, HomeProject>{};
    final order = <String>[];
    for (final it in items) {
      final cwd = it.room.cwd;
      final grouped = cwd != null && cwd.isNotEmpty;
      final key = grouped
          ? '${it.peer.remoteEpk}|cwd|$cwd'
          : '${it.peer.remoteEpk}|room|${it.room.roomId}';
      final existing = byKey[key];
      if (existing == null) {
        byKey[key] = HomeProject(
          peer: it.peer,
          cwd: grouped ? cwd : null,
          sessions: [it.room],
        );
        order.add(key);
      } else {
        existing.sessions.add(it.room);
      }
    }
    final projects = [for (final k in order) byKey[k]!];
    for (final p in projects) {
      p.sessions.sort((a, b) {
        final al = isLive?.call(p.peer.remoteEpk, a.roomId) ?? false;
        final bl = isLive?.call(p.peer.remoteEpk, b.roomId) ?? false;
        if (al != bl) return al ? -1 : 1;
        if (a.startedAt != b.startedAt) {
          return b.startedAt.compareTo(a.startedAt);
        }
        return sessionLabel(
          a,
        ).toLowerCase().compareTo(sessionLabel(b).toLowerCase());
      });
      if (isLive != null) {
        final hasLive = p.sessions.any(
          (r) => isLive(p.peer.remoteEpk, r.roomId),
        );
        if (hasLive) {
          p.sessions.removeWhere((r) => !isLive(p.peer.remoteEpk, r.roomId));
        }
      }
    }
    projects.sort((a, b) {
      final peerCmp = HomeList._peerLabel(
        a.peer,
      ).toLowerCase().compareTo(HomeList._peerLabel(b.peer).toLowerCase());
      if (peerCmp != 0) return peerCmp;
      if (isLive != null) {
        final aLive = a.sessions.any((r) => isLive(a.peer.remoteEpk, r.roomId));
        final bLive = b.sessions.any((r) => isLive(b.peer.remoteEpk, r.roomId));
        if (aLive != bLive) return aLive ? -1 : 1;
      }
      return a.displayName.toLowerCase().compareTo(
        b.displayName.toLowerCase(),
      );
    });
    return projects;
  }
}
