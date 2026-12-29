// Plan/32 — the compaction system bubble renders the label, the recap summary
// and the reclaimed token count (distinct from user/assistant bubbles).

import 'package:app/domain/session_state.dart';
import 'package:app/ui/chat/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, CompactionMsg msg) {
    return tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CompactionBubble(msg))),
    );
  }

  testWidgets('shows label + summary + token count', (tester) async {
    await pump(
      tester,
      const CompactionMsg(
        id: 'c1',
        summary: 'Recapped the long thread',
        tokensBefore: 12000,
      ),
    );

    expect(find.text('Context compacted'), findsOneWidget);
    expect(find.text('Recapped the long thread'), findsOneWidget);
    expect(find.text('~12000 tokens'), findsOneWidget);
  });

  testWidgets('omits the token line when tokensBefore is null', (tester) async {
    await pump(
      tester,
      const CompactionMsg(id: 'c2', summary: 'done'),
    );

    expect(find.text('Context compacted'), findsOneWidget);
    expect(find.text('done'), findsOneWidget);
    expect(find.textContaining('tokens'), findsNothing);
  });

  testWidgets('copy icon copies the summary markdown', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') calls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pump(
      tester,
      const CompactionMsg(
        id: 'c3',
        summary: '## Recap\n- point **one**',
      ),
    );
    await tester.tap(find.byKey(const Key('summary-copy')));
    await tester.pump();

    expect(calls, isNotEmpty, reason: 'Clipboard.setData was invoked');
    expect((calls.first.arguments as Map)['text'], '## Recap\n- point **one**');
  });
}
