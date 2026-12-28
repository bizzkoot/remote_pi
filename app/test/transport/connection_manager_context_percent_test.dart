// `context_percent` from the relay (room_announced / rooms snapshot /
// room_meta_updated) must land on RoomInfo.contextPercent — the Session info
// sheet renders it as "Context".

import 'dart:async';

import 'package:app/data/transport/channel.dart';
import 'package:app/data/transport/connection_manager.dart';
import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

PeerRecord _fakePeer() => const PeerRecord(
  remoteEpk: 'epk_test',
  sessionName: 'pi',
  relayUrl: 'ws://localhost',
  pairedAt: '2026-01-01T00:00:00Z',
);

class _FakeStorage extends PairingStorage {
  final List<PeerRecord> peers;
  _FakeStorage(this.peers);

  @override
  Future<List<PeerRecord>> listPeers() async => peers;

  @override
  Future<void> savePeer(PeerRecord r) async {}

  @override
  Future<void> saveRooms(String epk, List<PersistedRoom> rooms) async {}

  @override
  Future<List<PersistedRoom>> loadRooms(String epk) async => const [];

  @override
  Future<void> deleteRooms(String epk) async {}
}

class _ControllableChannel implements IChannel, IControlLink {
  final _serverCtrl = StreamController<ServerMessage>.broadcast();
  final _controlCtrl = StreamController<ControlInbound>.broadcast();

  @override
  Stream<ServerMessage> get serverMessages => _serverCtrl.stream;

  @override
  Stream<ControlInbound> get controlFrames => _controlCtrl.stream;

  @override
  Future<void> send(ClientMessage msg) async {}

  @override
  void sendControl(Map<String, dynamic> json) {}

  @override
  Future<void> close() async {
    await _serverCtrl.close();
    await _controlCtrl.close();
  }

  void pushControl(ControlInbound m) => _controlCtrl.add(m);
}

Future<ConnectionManager> _connected(_ControllableChannel ch) async {
  final cm = ConnectionManager(
    factory: (_, _) async => ch,
    storage: _FakeStorage([_fakePeer()]),
    emitDebounce: Duration.zero,
  );
  await cm.connectTo(_fakePeer());
  await Future<void>.delayed(const Duration(milliseconds: 10));
  return cm;
}

void main() {
  group('ConnectionManager — context_percent propagation', () {
    test('RoomAnnounced seeds RoomInfo.contextPercent', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomAnnounced(
        peer: 'epk_test',
        roomId: 'r1',
        startedAt: 1,
        contextPercent: 26,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(cm.roomsFor('epk_test').single.contextPercent, 26);
      cm.dispose();
    });

    test('rooms snapshot keeps context_percent (not wiped to null)', () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomsSnapshot(
        peer: 'epk_test',
        rooms: [RoomInfo(roomId: 'r1', startedAt: 1, contextPercent: 42)],
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(cm.roomsFor('epk_test').single.contextPercent, 42);
      cm.dispose();
    });

    test('room_meta_updated sets context_percent; a model-only update keeps it',
        () async {
      final ch = _ControllableChannel();
      final cm = await _connected(ch);

      ch.pushControl(const RoomAnnounced(
        peer: 'epk_test',
        roomId: 'r1',
        startedAt: 1,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));

      ch.pushControl(const RoomMetaUpdated(
        peer: 'epk_test',
        roomId: 'r1',
        contextPercent: 55,
        hasModel: false,
        hasThinking: false,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(cm.roomsFor('epk_test').single.contextPercent, 55);

      ch.pushControl(const RoomMetaUpdated(
        peer: 'epk_test',
        roomId: 'r1',
        model: 'some-model',
        hasThinking: false,
      ));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(cm.roomsFor('epk_test').single.contextPercent, 55,
          reason: 'model-only update must not clobber context_percent');
      cm.dispose();
    });

    test('room_announced wire frame parses context_percent', () {
      final msg = ControlInbound.tryFromJson({
        'type': 'room_announced',
        'peer': 'epk_test',
        'room_id': 'r1',
        'name': 'remote-pi',
        'started_at': 1,
        'context_percent': 26,
      });
      expect(msg, isA<RoomAnnounced>());
      expect((msg! as RoomAnnounced).contextPercent, 26);
    });
  });
}
