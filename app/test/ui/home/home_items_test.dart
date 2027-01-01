// Plan 17 — HomeList.items() flattens peers × rooms into tile rows.

import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/home/states/home_state.dart';
import 'package:flutter_test/flutter_test.dart';

PeerRecord _peer(String epk, {String name = 'Pi'}) => PeerRecord(
      remoteEpk: epk,
      sessionName: name,
      relayUrl: 'ws://x',
      pairedAt: '2026-01-01T00:00:00Z',
    );

void main() {
  group('HomeList.items()', () {
    test('hides the internal __supervisor__ control room', () {
      final list = HomeList(
        peers: [_peer('A')],
        roomsByPeer: {
          'A': [
            const RoomInfo(roomId: 'r1', startedAt: 1, cwd: '/one'),
            const RoomInfo(roomId: '__supervisor__', startedAt: 2),
          ],
        },
      );
      expect(list.items().map((i) => i.room.roomId).toList(), ['r1']);
    });

    test(
      'peer without announced rooms produces ZERO items — Home only '
      'shows what is currently live on the relay (no ghost "main" tile)',
      () {
        final list = HomeList(peers: [_peer('A')]);
        final items = list.items();
        expect(items, isEmpty);
      },
    );

    test('peer with N rooms produces N items (one row per cwd)', () {
      final list = HomeList(
        peers: [_peer('A')],
        roomsByPeer: {
          'A': [
            const RoomInfo(roomId: 'r1', startedAt: 1, cwd: '/one'),
            const RoomInfo(roomId: 'r2', startedAt: 2, cwd: '/two'),
          ],
        },
      );
      final items = list.items();
      expect(items, hasLength(2));
      expect(items.map((i) => i.room.roomId).toList(), ['r1', 'r2']);
    });

    test(
      'multiple peers each contribute their own group of rows; the '
      'flat list keeps peer-order from `peers`',
      () {
        final list = HomeList(
          peers: [_peer('A'), _peer('B')],
          roomsByPeer: {
            'A': [const RoomInfo(roomId: 'a1', startedAt: 1)],
            'B': [
              const RoomInfo(roomId: 'b1', startedAt: 1),
              const RoomInfo(roomId: 'b2', startedAt: 2),
            ],
          },
        );
        final items = list.items();
        expect(items.map((i) => i.peer.remoteEpk).toList(),
            ['A', 'B', 'B']);
        expect(items.map((i) => i.room.roomId).toList(),
            ['a1', 'b1', 'b2']);
      },
    );

    test('HomeItem.displayName prefers room.name → cwd basename', () {
      final namedRoom = HomeItem(
        peer: _peer('A'),
        room: const RoomInfo(
          roomId: 'r1',
          startedAt: 1,
          name: 'project-alpha',
          cwd: '/whatever',
        ),
      );
      expect(namedRoom.displayName, 'project-alpha');

      final cwdRoom = HomeItem(
        peer: _peer('A'),
        room: const RoomInfo(
          roomId: 'r1',
          startedAt: 1,
          cwd: '/Users/jacob/projects/remote_pi/app',
        ),
      );
      expect(cwdRoom.displayName, 'app');
    });

    test('one item per room — same-cwd sessions are NOT collapsed', () {
      final list = HomeList(
        peers: [_peer('A')],
        roomsByPeer: {
          'A': [
            const RoomInfo(roomId: 'old', startedAt: 1, cwd: '/x/kommuai'),
            const RoomInfo(roomId: 'dup2', startedAt: 2, cwd: '/x/kommuai'),
            const RoomInfo(roomId: 'other', startedAt: 1, cwd: '/x/other'),
          ],
        },
      );
      final items = list.items();
      expect(items, hasLength(3));
      expect(
        items.map((i) => i.room.roomId).toSet(),
        {'old', 'dup2', 'other'},
      );
    });
  });

  group('HomeProject.group()', () {
    test('groups same-cwd sessions into one project card', () {
      final items = [
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(roomId: 'r1', startedAt: 1, cwd: '/x/proj'),
        ),
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(
            roomId: 'r2',
            startedAt: 2,
            cwd: '/x/proj',
            name: 'proj#2',
          ),
        ),
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(roomId: 'r3', startedAt: 1, cwd: '/x/other'),
        ),
      ];
      final projects = HomeProject.group(items);
      expect(projects, hasLength(2));
      final proj = projects.firstWhere((p) => p.cwd == '/x/proj');
      expect(proj.displayName, 'proj');
      expect(proj.sessions.map((r) => r.roomId).toSet(), {'r1', 'r2'});
    });

    test('hides offline sessions in a project when at least one is live', () {
      final projects = HomeProject.group([
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(roomId: 'newer', startedAt: 9, cwd: '/x/proj'),
        ),
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(roomId: 'live_old', startedAt: 1, cwd: '/x/proj'),
        ),
      ], isLive: (_, roomId) => roomId == 'live_old');
      expect(
        projects.single.sessions.map((r) => r.roomId).toList(),
        ['live_old'],
      );
    });

    test('keeps offline sessions in a project when none are live', () {
      final projects = HomeProject.group([
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(roomId: 'old', startedAt: 1, cwd: '/x/proj'),
        ),
        HomeItem(
          peer: _peer('A'),
          room: const RoomInfo(roomId: 'newer', startedAt: 9, cwd: '/x/proj'),
        ),
      ], isLive: (_, _) => false);
      expect(
        projects.single.sessions.map((r) => r.roomId).toList(),
        ['newer', 'old'],
      );
    });

    test('rooms without cwd stay standalone projects', () {
      final projects = HomeProject.group([
        HomeItem(peer: _peer('A'), room: const RoomInfo(roomId: 'a', startedAt: 1)),
        HomeItem(peer: _peer('A'), room: const RoomInfo(roomId: 'b', startedAt: 2)),
      ]);
      expect(projects, hasLength(2));
      expect(projects.every((p) => p.cwd == null), isTrue);
    });
  });
}
