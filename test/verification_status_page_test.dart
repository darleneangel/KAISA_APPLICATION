import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/features/resident/verification/resident_verification_request.dart';
import 'package:kaisa_application/features/resident/verification/verification_status_page.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets(
    'narrow status page scrolls and refreshes a pending request to approved',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 480);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      var loads = 0;
      final refresh = Completer<ResidentVerificationStatus>();
      await tester.pumpWidget(
        MaterialApp(
          home: VerificationStatusPage(
            loadStatus: () {
              loads++;
              if (loads > 1) return refresh.future;
              return Future.value((
                request: ResidentVerificationRequest(
                  decision: ResidentVerificationDecision.pending,
                  submittedAt: DateTime(2026, 12, 12),
                ),
                tier2: false,
              ));
            },
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Verification Pending'), findsOneWidget);
      expect(find.text('Tier 1'), findsOneWidget);
      await tester.ensureVisible(find.text('Refresh status'));
      await tester.pump();
      await tester.tap(find.text('Refresh status'));
      await tester.pump();
      expect(find.text('Checking verification status…'), findsOneWidget);
      refresh.complete((
        request: ResidentVerificationRequest(
          decision: ResidentVerificationDecision.approved,
          reviewedAt: DateTime(2026, 12, 13),
        ),
        tier2: true,
      ));
      await tester.pump();
      expect(find.text('Identity Verified'), findsOneWidget);
      expect(find.text('Tier 2'), findsOneWidget);
      expect(find.text('Verification Pending'), findsNothing);
      await tester.ensureVisible(find.text('Back to Profile'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a failed lookup can retry and show that there is no request', (
    tester,
  ) async {
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: VerificationStatusPage(
          loadStatus: () async {
            loads++;
            if (loads == 1) throw StateError('simulated backend failure');
            return (request: null, tier2: false);
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Verification status unavailable'), findsOneWidget);
    expect(find.text('Verification Pending'), findsNothing);
    await tester.ensureVisible(find.text('Retry'));
    await tester.pump();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(loads, 2);
    expect(find.text('No verification request yet'), findsOneWidget);
    expect(find.text('Start verification'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
