import 'package:app/ui/onboarding/states/onboarding_state.dart';
import 'package:app/ui/onboarding/widgets/relay_step.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('custom relay field keeps typed text across parent rebuilds', (
    tester,
  ) async {
    var state = const OnboardingInProgress(
      relayChoice: RelayChoice.custom,
      customRelayUrl: '',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => RelayStep(
              state: state,
              onChoice: (c) => setState(() => state = state.copyWith(relayChoice: c)),
              onCustomUrl: (u) => setState(() => state = state.copyWith(customRelayUrl: u)),
              onBack: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), 'http://192.168.1.140:3000');
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, 'http://192.168.1.140:3000');
    expect(state.customRelayUrl, 'http://192.168.1.140:3000');
  });

  testWidgets('external url change (relay choice switch) updates the field', (
    tester,
  ) async {
    var state = const OnboardingInProgress(
      relayChoice: RelayChoice.custom,
      customRelayUrl: 'http://a:1',
    );
    late StateSetter setParent;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setParent = setState;
              return RelayStep(
                state: state,
                onChoice: (c) {},
                onCustomUrl: (u) {},
                onBack: () {},
                onNext: () {},
              );
            },
          ),
        ),
      ),
    );
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'http://a:1',
    );

    setParent(() => state = state.copyWith(customRelayUrl: 'https://b.example'));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'https://b.example',
    );
  });
}
