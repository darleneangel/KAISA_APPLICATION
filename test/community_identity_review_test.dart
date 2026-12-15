import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/integrated_identity_review_page.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/pending_applications_page.dart';
import 'package:kaisa_application/features/resident/verification/integrated_identity_api.dart';
import 'package:kaisa_application/features/resident/verification/local_identity_api.dart';

class _IdentityApiFixture extends IntegratedIdentityApi {
  final item = LocalVerificationCase.fromJson({
    'id': 'application-fixture',
    'id_type': 'Government ID',
    'status': 'pending_review',
    'submitted_at': 1797318000,
    'screening': {'outcome': 'passed', 'ocr': 'matched'},
  });
  final decisions = <(String, bool, bool)>[];
  int queueReads = 0;

  @override
  Future<List<LocalVerificationCase>> queue() async {
    queueReads++;
    return decisions.isEmpty ? [item] : [];
  }

  @override
  Future<void> decide(
    LocalVerificationCase item, {
    required bool approve,
    required bool evidenceChecked,
  }) async {
    decisions.add((item.id, approve, evidenceChecked));
  }
}

void main() {
  Future<void> mount(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(1280, 1000),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(body: page),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> openListing(WidgetTester tester, String label) async {
    final row = find.text(label).hitTestable();
    await tester.scrollUntilVisible(
      row,
      280,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tap(tester, row);
  }

  testWidgets('demo application opens the summary and review modals', (
    tester,
  ) async {
    await mount(
      tester,
      const PendingApplicationsPage(),
      size: const Size(390, 844),
    );
    expect(find.text('Verification Applications'), findsOneWidget);
    await openListing(tester, 'Demo Resident B');
    final dialog = find.byType(Dialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Fictional application')),
      findsOneWidget,
    );
    await tap(tester, find.text('Open Review'));
    expect(find.text('ID evidence unavailable'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    await tap(tester, find.text('Save decision'));
    expect(
      find.text('Enter at least 10 characters explaining your decision.'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byType(TextField).last,
      'Synthetic record requires a recapture.',
    );
    await tap(tester, find.text('Save decision'));
    await tap(tester, find.text('Confirm'));
    expect(dialog, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'live review requires manual confirmation and reloads after saving',
    (tester) async {
      final api = _IdentityApiFixture();
      await mount(tester, IntegratedIdentityReviewPage(api: api));
      await openListing(tester, 'Government ID');
      expect(find.text('Application Summary'), findsOneWidget);
      expect(api.decisions, isEmpty);
      await tap(tester, find.text('Open Review'));
      expect(find.text('Identity & Credential Review'), findsOneWidget);
      expect(
        find.text('Name and birth date matched the profile'),
        findsOneWidget,
      );
      final save = find.widgetWithText(FilledButton, 'Save decision');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      final choice = find.byType(DropdownButtonFormField<bool>);
      await tap(tester, choice);
      await tap(tester, find.text('Approve Tier 2').hitTestable());
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tap(tester, find.byType(CheckboxListTile));
      await tap(tester, save);
      expect(api.decisions, [('application-fixture', true, true)]);
      expect(api.queueReads, 2);
      expect(find.text('Review decision recorded.'), findsOneWidget);
      expect(
        find.text('No screened applications match this view.'),
        findsOneWidget,
      );
    },
  );
}
