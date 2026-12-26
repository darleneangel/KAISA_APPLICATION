import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:kaisa_application/features/lgu_admin/systems/account_management_dialogs.dart';
import 'package:kaisa_application/features/lgu_admin/systems/account_management_page.dart';

void main() {
  Map<String, dynamic> response({List<Map<String, dynamic>> rows = const []}) =>
      {
        'summary': {
          'total': rows.length,
          'enabled': rows.length,
          'suspended': 0,
          'unconfirmed': 0,
          'archived': 0,
        },
        'total': rows.length,
        'rows': rows,
      };

  testWidgets(
    'renders account data and sends search to the authorized loader',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SharedPreferences.setMockInitialValues({});
      const links = MethodChannel('com.llfbandit.app_links/events');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(links, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(links, null));
      final requests = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccountManagementPage(
              loadDirectory: (params) async {
                requests.add(params);
                if (params['p_search'] != null) return response();
                return response(
                  rows: [
                    {
                      'id': 'test-uuid',
                      'display_name': 'Test account',
                      'masked_email': 't***@example.test',
                      'role': 'resident',
                      'status': 'enabled',
                      'created_at': '2026-01-01T00:00:00Z',
                    },
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Test account'), findsOneWidget);
      expect(find.text('t***@example.test'), findsOneWidget);
      expect(requests.first['p_offset'], 0);
      final metricY = tester.getTopLeft(find.text('Registered Accounts')).dy;
      for (final label in [
        'Active Accounts',
        'Suspended Accounts',
        'Archived Accounts',
      ]) {
        expect(tester.getTopLeft(find.text(label)).dy, metricY);
      }
      await tester.tap(find.text('View Details'));
      await tester.pumpAndSettle();
      expect(find.text('Account Information'), findsOneWidget);
      expect(find.text('Suspend'), findsNothing);
      expect(find.text('Lifecycle history is unavailable.'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'not found');
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      expect(requests.last['p_search'], 'not found');
      expect(
        find.text('No accounts match the selected filters.'),
        findsOneWidget,
      );
      expect(find.text('Test account'), findsNothing);
    },
  );

  testWidgets('access failure never renders fake accounts', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AccountManagementPage(
            loadDirectory: (_) async => throw StateError('Denied'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Unable to load accounts. Check your Systems access and connection.',
      ),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Total accounts'), findsNothing);
  });
  testWidgets(
    'suspension form has its own fields and cancels on a narrow screen',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () async {
                    result = await showSystemsAccountDecision(
                      context,
                      row: {
                        'display_name': 'Test account',
                        'status': 'enabled',
                      },
                      role: 'Resident',
                      action: 'suspend',
                    );
                  },
                  child: const Text('Open suspension form'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open suspension form'));
      await tester.pumpAndSettle();
      expect(find.text('Suspend Account'), findsOneWidget);
      expect(find.text('Suspension reason'), findsOneWidget);
      expect(find.text('Suspension duration'), findsOneWidget);
      expect(find.text('Confirm Suspension'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(find.text('Suspend Account'), findsNothing);
    },
  );
  testWidgets(
    'reactivation reads suspension history and submits verified remarks',
    (tester) async {
      final requests = <Map<String, dynamic>>[];
      await tester.runAsync(
        () => Supabase.initialize(
          url: 'https://kaisa-test.invalid',
          publishableKey: 'test-key',
          authOptions: const FlutterAuthClientOptions(
            autoRefreshToken: false,
            localStorage: EmptyLocalStorage(),
          ),
          httpClient: MockClient((request) async {
            requests.add({
              'function': request.url.pathSegments.last,
              ...jsonDecode(request.body) as Map<String, dynamic>,
            });
            final result = switch (request.url.pathSegments.last) {
              'kaisa_systems_account_history' => [
                {
                  'new_status': 'suspended',
                  'reason': 'Policy Violation',
                  'created_at': '2026-12-10T01:00:00Z',
                  'administrator': 'Systems Reviewer',
                },
              ],
              'kaisa_systems_account_transition' => {'status': 'enabled'},
              _ => throw StateError('Unexpected request'),
            };
            return http.Response(
              jsonEncode(result),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }),
        ),
      );
      addTearDown(() => Supabase.instance.dispose());
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () async {
                    result = await showSystemsAccountDecision(
                      context,
                      row: {
                        'id': 'resident-fixture',
                        'display_name': 'Test resident',
                        'status': 'suspended',
                      },
                      role: 'Resident',
                      action: 'reactivate',
                    );
                  },
                  child: const Text('Open reactivation form'),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open reactivation form'));
      await tester.pumpAndSettle();
      expect(find.text('Reason: Policy Violation'), findsOneWidget);
      expect(requests.single['p_id'], 'resident-fixture');
      await tester.tap(find.text('Confirm Reactivation'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('R09').last);
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      await tester.enterText(
        find.byType(TextFormField),
        'Reviewed and cleared.',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Confirm Reactivation'));
      await tester.tap(find.text('Confirm Reactivation'));
      await tester.pumpAndSettle();
      expect(result, true);
      expect(requests.last, containsPair('p_expected_status', 'suspended'));
      expect(
        requests.last,
        containsPair(
          'p_reason',
          'R09 \u2014 Corrective action completed: Reviewed and cleared.',
        ),
      );
      expect(requests.last, containsPair('p_action', 'reactivate'));
    },
  );
}
