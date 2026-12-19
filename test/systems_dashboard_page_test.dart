import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kaisa_application/features/lgu_admin/systems/account_management_page.dart';
import 'package:kaisa_application/features/lgu_admin/systems/systems_dashboard_page.dart';

void main() {
  testWidgets(
    'dashboard uses management counts, shows audit details, and links to suspended accounts',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final requests = <(String, Map<String, dynamic>)>[];
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: LguItDashboardPage(
                callRpc: (name, params) async {
                  requests.add((name, params));
                  return switch (name) {
                    'kaisa_systems_account_directory' =>
                      params['p_role'] == null
                          ? {
                              'summary': {
                                'total': 9,
                                'enabled': 8,
                                'suspended': 1,
                              },
                            }
                          : {
                              'total': params['p_role'] == 'resident'
                                  ? 7
                                  : params['p_role'] == 'systems'
                                  ? 2
                                  : 0,
                            },
                    'kaisa_systems_roles_permissions' => {'role_mismatches': 2},
                    'kaisa_systems_incident_list' => {
                      'summary': {
                        'open': 1,
                        'investigating': 0,
                        'resolved': 1,
                        'dismissed': 0,
                      },
                    },
                    'kaisa_systems_security_logs' => {
                      'rows': [
                        {
                          'event_id': 'fixture-reference',
                          'actor_name': 'Fixture Admin',
                          'action': 'incident_created',
                          'subject': 'Fixture incident',
                          'created_at': '2026-12-17T16:20:00Z',
                          'reason': 'Fixture remarks',
                        },
                      ],
                    },
                    _ => throw StateError('Unexpected RPC'),
                  };
                },
              ),
            ),
          ),
          GoRoute(
            path: '/lgu-admin/it/accounts',
            builder: (_, state) => Scaffold(
              body: Text(
                'Account filter: ${state.uri.queryParameters['status']}',
              ),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.text('8 active accounts'), findsOneWidget);
      expect(find.text('7 (77.8%)'), findsOneWidget);
      expect(find.text('Total primary accounts: 9'), findsOneWidget);
      expect(find.text('Total recorded incidents: 2'), findsOneWidget);
      expect(
        requests.where((call) => call.$2.containsKey('p_role')).length,
        systemsAccountRoles.length,
      );
      await tester.tap(find.text('Refresh'));
      await tester.pumpAndSettle();
      expect(
        requests.where((call) => call.$1 == 'kaisa_systems_roles_permissions'),
        hasLength(2),
      );

      final details = find.text('View Record');
      final scroll = tester.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      await tester.ensureVisible(details);
      expect(find.text('Dec 18, 2026 \u00b7 12:20 AM PHT'), findsOneWidget);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(find.text('Remarks: Fixture remarks'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      final suspended = find.text('Suspended Accounts');
      scroll.position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(suspended);
      await tester.pumpAndSettle();
      expect(find.text('Account filter: suspended'), findsOneWidget);
    },
  );

  testWidgets('failed reads show unavailable states without invented totals', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(365, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LguItDashboardPage(
            callRpc: (_, _) async => throw StateError('Fixture denial'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Some dashboard data could not be verified. Refresh to retry.'),
      findsOneWidget,
    );
    expect(find.text('0'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
