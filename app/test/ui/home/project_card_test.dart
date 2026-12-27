// Home project card — nested sessions + expand/collapse behavior.

import 'package:app/pairing/storage.dart';
import 'package:app/protocol/protocol.dart';
import 'package:app/ui/home/states/home_state.dart';
import 'package:app/ui/home/widgets/project_card.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_test/flutter_test.dart';

const _peer = PeerRecord(
  remoteEpk: 'epk',
  sessionName: 'mac',
  relayUrl: 'wss://relay',
  pairedAt: '2026-01-01T00:00:00Z',
);

HomeProject _project(List<RoomInfo> sessions) =>
    HomeProject(peer: _peer, cwd: '/Users/me/proj', sessions: sessions);

Future<void> _pump(
  WidgetTester tester, {
  required HomeProject project,
  bool Function(RoomInfo room)? isLive,
  void Function(RoomInfo room)? onOpen,
  VoidCallback? Function(RoomInfo room)? onActivate,
}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: ProjectCard(
        project: project,
        isLive: isLive ?? (_) => false,
        isReconnecting: false,
        isWorking: (_) => false,
        isSelected: (_) => false,
        onOpen: onOpen ?? (_) {},
        onLongPress: (_) {},
        onActivate: onActivate ?? (_) => null,
      ),
    ),
  ),
);

void main() {
  testWidgets('2 sessions show nested rows expanded by default', (tester) async {
    final opened = <String>[];
    await _pump(
      tester,
      project: _project(const [
        RoomInfo(roomId: 'r1', startedAt: 2, cwd: '/Users/me/proj', name: 'proj'),
        RoomInfo(roomId: 'r2', startedAt: 1, cwd: '/Users/me/proj', name: 'proj#2'),
      ]),
      onOpen: (r) => opened.add(r.roomId),
    );
    expect(find.text('proj#2'), findsOneWidget);
    await tester.tap(find.text('proj#2'));
    expect(opened, ['r2']);
  });

  testWidgets('3 sessions collapse by default; header tap expands', (tester) async {
    await _pump(
      tester,
      project: _project(const [
        RoomInfo(roomId: 'r1', startedAt: 3, cwd: '/Users/me/proj', name: 'proj'),
        RoomInfo(roomId: 'r2', startedAt: 2, cwd: '/Users/me/proj', name: 'proj#2'),
        RoomInfo(roomId: 'r3', startedAt: 1, cwd: '/Users/me/proj', name: 'proj#3'),
      ]),
    );
    expect(find.text('3 sessions'), findsOneWidget);
    expect(find.text('proj#3'), findsNothing);
    await tester.tap(find.byKey(const Key('project-header')));
    await tester.pump();
    expect(find.text('proj#3'), findsOneWidget);
  });

  testWidgets('offline session row shows the terminal activate icon', (tester) async {
    var taps = 0;
    await _pump(
      tester,
      project: _project(const [
        RoomInfo(roomId: 'r1', startedAt: 2, cwd: '/Users/me/proj', name: 'proj'),
        RoomInfo(roomId: 'r2', startedAt: 1, cwd: '/Users/me/proj', name: 'proj#2'),
      ]),
      isLive: (r) => r.roomId == 'r1',
      onActivate: (r) => r.roomId == 'r2' ? () => taps++ : null,
    );
    expect(find.byIcon(LucideIcons.terminal), findsOneWidget);
    await tester.tap(find.byIcon(LucideIcons.terminal));
    expect(taps, 1);
  });
}
