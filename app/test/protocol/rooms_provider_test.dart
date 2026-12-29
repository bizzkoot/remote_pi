// Provider slug of the active model: seeded at connect, broadcast on model
// changes, forwarded by the relay and parsed into RoomInfo/RoomAnnounced.

import 'package:app/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('room_meta_updated parses provider + presence flag', () {
    final withProvider = ControlInbound.tryFromJson({
      'type': 'room_meta_updated',
      'peer': 'peer1',
      'room_id': 'r1',
      'meta': {'model': 'Claude Opus 4.7', 'provider': 'anthropic'},
    })! as RoomMetaUpdated;
    expect(withProvider.provider, 'anthropic');
    expect(withProvider.hasProvider, isTrue);

    final modelOnly = ControlInbound.tryFromJson({
      'type': 'room_meta_updated',
      'peer': 'peer1',
      'room_id': 'r1',
      'meta': {'model': 'Claude Opus 4.7'},
    })! as RoomMetaUpdated;
    expect(modelOnly.provider, isNull);
    expect(modelOnly.hasProvider, isFalse);
  });

  test('room_announced parses provider top-level or under meta', () {
    final flat = ControlInbound.tryFromJson({
      'type': 'room_announced',
      'peer': 'peer1',
      'room_id': 'r1',
      'started_at': 1,
      'model': 'Claude Opus 4.7',
      'provider': 'anthropic',
    })! as RoomAnnounced;
    expect(flat.provider, 'anthropic');

    final nested = ControlInbound.tryFromJson({
      'type': 'room_announced',
      'peer': 'peer1',
      'room_id': 'r1',
      'started_at': 1,
      'meta': {'provider': 'openai'},
    })! as RoomAnnounced;
    expect(nested.provider, 'openai');
  });

  test('rooms snapshot RoomInfo keeps provider and equality sees it', () {
    RoomInfo parse(Map<String, dynamic> j) => RoomInfo.fromJson(j);
    final a = parse({
      'room_id': 'r1',
      'started_at': 1,
      'model': 'gpt-4o',
      'provider': 'openai',
    });
    final b = a.copyWith(provider: 'anthropic');
    expect(a.provider, 'openai');
    expect(a.toJson()['provider'], 'openai');
    expect(b.provider, 'anthropic');
    expect(a == b, isFalse);
  });
}
