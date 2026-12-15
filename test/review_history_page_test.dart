import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/review_history_page.dart';

void main() {
  Future<void> mount(WidgetTester tester, Size size, ThemeData theme) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(body: ReviewHistoryPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'desktop history shows details and archives and restores a record',
    (tester) async {
      await mount(tester, const Size(1440, 1600), AppTheme.lightTheme);
      expect(find.text('Verification Review History'), findsOneWidget);
      expect(find.text('Copy filtered CSV'), findsOneWidget);

      await tap(tester, find.byTooltip('Inspect review details').first);
      expect(find.text('Verification Review Details'), findsOneWidget);
      expect(find.text('REV-DEMO-001'), findsWidgets);
      expect(find.text('No facial comparison performed'), findsOneWidget);

      await tap(tester, find.widgetWithText(FilledButton, 'Archive'));
      expect(find.text('Archive review record?'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Archive'));
      expect(find.text('Select an archive reason.'), findsOneWidget);

      await tap(tester, find.text('Archive reason'));
      await tap(tester, find.text('Other reason').last);
      await tap(tester, find.widgetWithText(FilledButton, 'Archive'));
      expect(find.text('Enter at least 10 characters.'), findsOneWidget);
      await tester.enterText(
        find.byType(TextFormField),
        'Completed audit review.',
      );
      await tap(tester, find.widgetWithText(FilledButton, 'Archive'));
      expect(find.text('Archive review record?'), findsNothing);
      expect(find.text('Demo Resident D'), findsNothing);

      await tap(tester, find.text('Archived'));
      await tester.enterText(find.byType(TextField), 'REV-DEMO-001');
      await tester.pumpAndSettle();
      expect(find.text('Demo Resident D'), findsOneWidget);
      await tap(tester, find.byTooltip('Inspect review details'));
      expect(find.text('Completed audit review.'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Restore'));
      expect(find.text('Restore archived record?'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Restore'));
      await tap(tester, find.text('Active history'));
      expect(find.text('Demo Resident D'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact dark history supports filtering and opening details', (
    tester,
  ) async {
    await mount(tester, const Size(390, 844), AppTheme.darkTheme);
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final search = find.byType(TextField);
    await tester.scrollUntilVisible(search, 250, scrollable: scrollable);
    await tester.enterText(search, 'REV-DEMO-001');
    await tester.pumpAndSettle();

    final row = find.text('Demo Resident D');
    await tester.scrollUntilVisible(row, 200, scrollable: scrollable);
    expect(find.text('Demo Resident E'), findsNothing);
    await tap(tester, row);
    expect(find.text('Verification Review Details'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
