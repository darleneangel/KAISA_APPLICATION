import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/resident/verification/verification_selfie_section.dart';

void main() {
  Future<void> show(WidgetTester tester, VerificationSelfieSection section) =>
      tester.pumpWidget(MaterialApp(home: Scaffold(body: section)));

  testWidgets('shows both selfie steps before capture is available', (
    tester,
  ) async {
    await show(
      tester,
      const VerificationSelfieSection(
        description: 'Add your ID and acknowledge the privacy notice.',
      ),
    );
    expect(find.text('Live selfie'), findsOneWidget);
    for (final label in [
      'Capture front-facing selfie',
      'Capture prompted selfie',
    ]) {
      final button = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate(
            (widget) => widget is OutlinedButton,
          ),
        ),
      );
      expect(button.onPressed, isNull);
    }
  });

  testWidgets('starts the available camera action and labels a retake', (
    tester,
  ) async {
    var front = 0;
    var prompted = 0;
    await show(
      tester,
      VerificationSelfieSection(
        description: 'Follow the head-turn prompt.',
        frontCaptured: true,
        onFrontCapture: () => front++,
        onPromptedCapture: () => prompted++,
      ),
    );
    await tester.tap(find.text('Retake front-facing selfie'));
    await tester.tap(find.text('Capture prompted selfie'));
    expect(front, 1);
    expect(prompted, 1);
  });

  testWidgets('the manual fallback explains the unavailable selfie service', (
    tester,
  ) async {
    await show(
      tester,
      const VerificationSelfieSection(
        description: 'Selfie screening is unavailable in this build.',
        showPrompted: false,
      ),
    );
    expect(
      find.text('Selfie screening is unavailable in this build.'),
      findsOneWidget,
    );
    expect(find.text('Capture front-facing selfie'), findsOneWidget);
    expect(find.text('Capture prompted selfie'), findsNothing);
  });
}
