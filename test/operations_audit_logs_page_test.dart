import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_audit_logs_page.dart';
import 'package:kaisa_application/features/lgu_admin/operations/operations_audit_service.dart';

OperationsAuditRecord record(int i) => OperationsAuditRecord.fromJson({
  'id': 'audit-$i',
  'created_at': '2026-12-16T01:00:00Z',
  'administrator_name': 'Test Administrator',
  'administrator_email': 'tester@example.invalid',
  'module': i < 7 ? 'Official Announcements' : 'Event Management',
  'action': i.isEven ? 'published' : 'updated',
  'subject': i == 7 ? '=sample, "event"' : 'Notice $i',
  'reference': 'reference-$i',
  'previous_values': {'status': 'draft', 'password': 'not-for-display'},
  'updated_values': {'status': 'published'},
});

void main() {
  testWidgets(
    'audits load, filter, paginate, open details and export matching rows',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pending = Completer<OperationsAuditFeed>();
      final calls = <List<OperationsAuditRecord>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LguAuditLogsPage(
              load: () => pending.future,
              export: (rows) async => calls.add(rows),
            ),
          ),
        ),
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      pending.complete(
        OperationsAuditFeed(List.generate(8, record), extended: true),
      );
      await tester.pumpAndSettle();
      expect(find.text('Showing 1–6 of 8 records'), findsOneWidget);
      expect(find.text('December 16, 2026 9:00 AM'), findsNWidgets(6));
      await tester.tap(find.text('Export CSV'));
      await tester.pumpAndSettle();
      expect(calls.single, hasLength(8));

      await tester.ensureVisible(find.text('Next'));
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Showing 7–8 of 8 records'), findsOneWidget);
      await tester.ensureVisible(find.text('View Details').last);
      await tester.tap(find.text('View Details').last);
      await tester.pumpAndSettle();
      expect(find.text('Audit Record Details'), findsOneWidget);
      expect(find.text('audit-7'), findsOneWidget);
      expect(find.text('Status: draft'), findsOneWidget);
      expect(find.textContaining('not-for-display'), findsNothing);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Module: All'));
      await tester.tap(find.text('Module: All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Event Management').last);
      await tester.pumpAndSettle();
      expect(find.text('Showing 1–1 of 1 records'), findsOneWidget);
      await tester.tap(find.text('Action: All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Published').last);
      await tester.pumpAndSettle();
      expect(
        find.text('No audit records match these filters.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Clear Filters'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'reference-2 tester');
      await tester.pumpAndSettle();
      expect(find.text('Showing 1–1 of 1 records'), findsOneWidget);
      await tester.tap(find.text('Export CSV'));
      await tester.pumpAndSettle();
      expect(calls.last.single.id, 'audit-2');
      await tester.tap(find.text('Clear Filters'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );

      await tester.binding.setSurfaceSize(const Size(760, 900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('distinguishes a retrieval error from an empty feed', (
    tester,
  ) async {
    var fail = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LguAuditLogsPage(
            load: () async {
              if (fail) throw StateError('offline');
              return const OperationsAuditFeed([], extended: false);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load audit records'), findsOneWidget);
    fail = false;
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No recorded Operations audit activity.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('handles Manila day boundaries and escapes exported cells', () {
    final row = record(7);
    final day = DateTime(2026, 12, 16);
    expect(
      row.matches(
        query: 'REFERENCE-7',
        range: DateTimeRange(start: day, end: day),
      ),
      isTrue,
    );
    final earlier = day.subtract(const Duration(days: 1));
    expect(
      row.matches(
        query: '',
        range: DateTimeRange(start: earlier, end: earlier),
      ),
      isFalse,
    );
    expect(operationsAuditCsv([row]), contains('"\'=sample, ""event"""'));
    expect(operationsAuditCsv([row]), isNot(contains('not-for-display')));
  });
}
