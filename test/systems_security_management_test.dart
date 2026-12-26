import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/security_management_page.dart';

void main() {
  testWidgets('records and investigates an incident with a reason', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final calls = <String>[];
    Map<String, dynamic>? incident;
    Map<String, dynamic>? transition;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecurityManagementPage(
            callRpc: (name, params) async {
              calls.add(name);
              switch (name) {
                case 'kaisa_systems_incident_create':
                  incident = {
                    'id': 'fixture-id',
                    'title': params['p_title'],
                    'description': params['p_description'],
                    'category': params['p_category'],
                    'severity': params['p_severity'],
                    'status': 'open',
                    'version': 1,
                    'created_at': '2026-12-16T00:00:00Z',
                    'updated_at': '2026-12-16T00:00:00Z',
                  };
                  return 'fixture-id';
                case 'kaisa_systems_incident_transition':
                  transition = Map<String, dynamic>.from(params);
                  incident!['status'] = params['p_status'];
                  incident!['version'] = 2;
                  incident!['latest_reason'] = params['p_reason'];
                  return null;
                case 'kaisa_systems_incident_history':
                  expect(params['p_id'], 'fixture-id');
                  return [
                    {
                      'previous_status': null,
                      'new_status': 'open',
                      'reason': 'Incident recorded',
                      'performed_by_name': 'Test Administrator',
                      'created_at': '2026-12-16T00:00:00Z',
                    },
                  ];
                case 'kaisa_systems_incident_list':
                  return {
                    'summary': {
                      'open': incident?['status'] == 'open' ? 1 : 0,
                      'investigating': incident?['status'] == 'investigating'
                          ? 1
                          : 0,
                      'critical_active': 0,
                      'resolved': 0,
                      'dismissed': 0,
                    },
                    'total': incident == null ? 0 : 1,
                    'rows': [if (incident != null) incident!],
                  };
                default:
                  throw StateError('Unexpected RPC');
              }
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('No recorded incidents match these filters.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Create Incident'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Create Incident'),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, isNot(contains('kaisa_systems_incident_create')));
    for (final (hint, option) in [
      ('Select incident type', 'System Malfunction'),
      ('Select category', 'Other'),
      ('Select severity', 'Medium'),
    ]) {
      await tester.tap(
        find.ancestor(
          of: find.text(hint),
          matching: find.byType(DropdownButtonFormField<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }
    await tester.enterText(
      find.byType(TextFormField).last,
      'Test incident description only.',
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Create Incident'),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, contains('kaisa_systems_incident_create'));
    expect(find.text('System Malfunction'), findsOneWidget);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Incident created'), findsOneWidget);
    expect(find.textContaining('Test Administrator'), findsOneWidget);
    await tester.tap(find.text('Update Status'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(transition, isNull);

    await tester.tap(
      find
          .descendant(
            of: find.byType(Dialog).last,
            matching: find.byType(DropdownButtonFormField<String>),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Investigating').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('R03').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).last,
      'Reviewing recorded evidence.',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Confirm'));
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(transition?['p_status'], 'investigating');
    expect(transition?['p_expected_version'], 1);
    expect(transition?['p_reason'], endsWith('Reviewing recorded evidence.'));
  });

  testWidgets('denied read disables incident creation', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SecurityManagementPage(
            callRpc: (_, _) async => throw StateError('Denied'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Unable to load incidents. Check your Systems access and connection.',
      ),
      findsOneWidget,
    );
    final button = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Create Incident'),
        matching: find.byWidgetPredicate((w) => w is FilledButton),
      ),
    );
    expect(button.onPressed, isNull);
  });
  testWidgets(
    'database capability enables server-side category and severity filters',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final requests = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecurityManagementPage(
              callRpc: (name, params) async {
                requests.add({'rpc': name, ...params});
                return {
                  'summary': <String, int>{},
                  'total': 0,
                  'rows': [],
                  'advanced_filters': true,
                };
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<(String, String?)>(('All severities', null))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('High').last);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<(String, String?)>(('All categories', null))),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Data Security Concern').last);
      await tester.pumpAndSettle();
      expect(
        requests.last,
        containsPair('rpc', 'kaisa_systems_incident_list_filtered'),
      );
      expect(requests.last, containsPair('p_severity', 'high'));
      expect(requests.last, containsPair('p_category', 'data_privacy'));
      await tester.tap(find.text('Clear Filters'));
      await tester.pumpAndSettle();
      expect(requests.last, containsPair('rpc', 'kaisa_systems_incident_list'));
    },
  );
}
