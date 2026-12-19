import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/security_logs_page.dart';

void main() {
  testWidgets(
    'renders Stitch audit table, Asia/Manila time, filters, clear, and View Record modal',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1250, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final requests = <Map<String, dynamic>>[];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecurityLogsPage(
              loadLogs: (params) async {
                requests.add(params);
                final found = params['p_search'] == null;
                return {
                  'summary': {'total': 1, 'auth': 0, 'staff': 1},
                  'total': found ? 1 : 0,
                  'rows': found
                      ? [
                          {
                            'source': 'staff',
                            'event_id': 'fixture-1',
                            'action': 'invitation_created',
                            'created_at': '2026-12-16T01:00:00Z',
                            'actor_id': '1cba4223-471c-4de8-b19e-b00e9dd40750',
                            'actor_email': 'it.admin@kaisa.example.com',
                            'actor_name': 'R. Mendoza',
                            'actor_role': 'Systems Administrator',
                            'subject': 'Test Organization',
                            'previous_status': 'none',
                            'new_status': 'invited',
                            'reason': 'Authorized officer onboarding',
                          },
                        ]
                      : [],
                };
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Exact Stitch column headers inside Table
      final table = find.byType(Table);
      expect(
        find.descendant(
          of: table,
          matching: find.text('Administrator / Actor'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: table, matching: find.text('Action')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: table, matching: find.text('Subject')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: table, matching: find.text('Date & Time')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: table, matching: find.text('Details')),
        findsOneWidget,
      );

      // Asia/Manila formatting: 2026-12-16T01:00:00Z -> December 16, 2026 9:00 AM
      expect(find.text('December 16, 2026 9:00 AM'), findsOneWidget);
      expect(find.text('Invitation Created'), findsOneWidget);
      expect(
        find.text('it.admin@kaisa.example.com (Systems Administrator)'),
        findsOneWidget,
      );
      expect(find.text('1cba4223-471c-4de8-b19e-b00e9dd40750'), findsNothing);
      expect(find.text('Test Organization'), findsOneWidget);
      expect(find.textContaining('No authentication rows'), findsOneWidget);

      // Open Security Audit Record Details Modal
      await tester.tap(find.text('View Record'));
      await tester.pumpAndSettle();
      expect(find.text('Security Audit Record Details'), findsOneWidget);
      expect(find.text('Immutable read-only'), findsOneWidget);
      expect(find.text('Authorized officer onboarding'), findsOneWidget);
      expect(find.text('status: "none"'), findsOneWidget);
      expect(find.text('status: "invited"'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Search & Clear Filters
      await tester.enterText(find.byType(TextField), 'not found');
      await tester.tap(find.byTooltip('Search logs'));
      await tester.pumpAndSettle();
      expect(requests.last['p_search'], 'not found');
      expect(
        find.text('No recorded events match these filters.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Clear Filters'));
      await tester.pumpAndSettle();
      expect(requests.last['p_search'], isNull);
      expect(find.text('Invitation Created'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('does not display fabricated counts on failure', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecurityLogsPage(
            loadLogs: (_) async => throw StateError('Denied'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Unable to load security logs. Check your Systems access and connection.',
      ),
      findsOneWidget,
    );
    expect(find.text('Audit records'), findsOneWidget);
  });
  testWidgets(
    'action filter includes matching records beyond the current audit page',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1250, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final offsets = <int>[];
      final records = List.generate(
        52,
        (i) => {
          'event_id': 'fixture-$i',
          'source': 'staff',
          'action': i == 0 || i == 51 ? 'invitation_created' : 'other_action',
          'subject': 'Audit subject $i',
          'created_at': '2026-12-16T01:00:00Z',
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecurityLogsPage(
              loadLogs: (params) async {
                final offset = params['p_offset'] as int;
                offsets.add(offset);
                return {
                  'summary': {'total': records.length, 'staff': records.length},
                  'total': records.length,
                  'rows': records
                      .skip(offset)
                      .take(params['p_limit'] as int)
                      .toList(),
                };
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('act--3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invitation Created').last);
      await tester.pumpAndSettle();
      expect(offsets, contains(50));
      expect(find.text('Audit subject 51'), findsOneWidget);
      expect(find.textContaining('of 2 audit records'), findsOneWidget);
    },
  );
}
