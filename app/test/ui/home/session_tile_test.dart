// The terminal icon on an offline tile: the only way to re-activate a
// folder session from Home without re-browsing via "Open folder".

import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/home/widgets/session_tile.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_test/flutter_test.dart';

const _peer = PeerRecord(
  remoteEpk: 'epk',
  sessionName: 'mac',
  relayUrl: 'wss://relay',
  pairedAt: '2026-01-01T00:00:00Z',
);

const _room = RoomInfo(roomId: 'r1', startedAt: 0, cwd: '/Users/me/proj');

Future<void> _pump(WidgetTester tester, {VoidCallback? onActivate}) =>
    tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionTile(
            peer: _peer,
            room: _room,
            isLive: false,
            onOpen: () {},
            onActivate: onActivate,
          ),
        ),
      ),
    );

void main() {
  testWidgets('shows terminal icon when onActivate is wired', (tester) async {
    var taps = 0;
    await _pump(tester, onActivate: () => taps++);
    expect(find.byIcon(LucideIcons.terminal), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.terminal));
    expect(taps, 1);
  });

  testWidgets('hides terminal icon when onActivate is null', (tester) async {
    await _pump(tester);
    expect(find.byIcon(LucideIcons.terminal), findsNothing);
  });
}
