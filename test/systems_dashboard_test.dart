import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/systems_dashboard_page.dart';
import 'package:kaisa_application/features/lgu_admin/systems/systems_dashboard_source.dart';

void main() {
  testWidgets('filters cached telemetry and hides account identifiers', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final calls = <String>[];
    final now = DateTime.now().toUtc();
    final source = SystemsDashboardSource(
      rpc: (name, params) async {
        calls.add(name);
        switch (name) {
          case 'kaisa_systems_account_directory':
            return {
              'total': 1,
              'summary': {
                'total': 1,
                'enabled': 1,
                'suspended': 0,
                'unconfirmed': 0,
                'archived': 0,
              },
              'rows': [
                {
                  'created_at': now.toIso8601String(),
                  'id': 'account-1',
                  'role': 'systems',
                  'status': 'enabled',
                  'masked_email': 'private@example.test',
                },
              ],
            };
          case 'kaisa_systems_roles_permissions':
            return {'role_mismatches': 0, 'lgu_assigned': 1};
          case 'kaisa_systems_incident_list':
            return {
              'total': 0,
              'summary': {
                'open': 0,
                'investigating': 0,
                'resolved': 0,
                'dismissed': 0,
                'critical_active': 0,
              },
              'rows': [],
            };
          case 'kaisa_systems_security_logs':
            final authOnly = params['p_source'] == 'auth';
            return {
              'total': authOnly ? 1 : 2,
              'as_of': now.toIso8601String(),
              'rows': [
                {
                  'source': 'auth',
                  'action': 'login',
                  'event_id': 'login-1',
                  'created_at': now.toIso8601String(),
                  'actor_id': 'private-actor',
                },
                if (!authOnly)
                  {
                    'source': 'staff',
                    'action': 'staff_permissions_updated',
                    'event_id': 'staff-1',
                    'created_at': now.toIso8601String(),
                    'actor_id': 'private-actor',
                  },
              ],
            };
        }
        throw StateError('Unexpected RPC $name');
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LguItDashboardPage(source: source)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Systems Dashboard'), findsOneWidget);
    expect(find.text('No recorded issues'), findsOneWidget);
    expect(find.text('private@example.test'), findsNothing);
    expect(tester.takeException(), isNull);
    final initialCalls = calls.length;

    await tester.tap(find.text('Today'));
    await tester.pumpAndSettle();
    expect(calls.length, initialCalls);
    await tester.scrollUntilVisible(
      find.text('Recent Administrative Activity'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Staff Permissions Updated'), findsOneWidget);
    expect(find.text('Login'), findsNothing);
    expect(find.text('private-actor'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.binding.setSurfaceSize(const Size(1360, 920));
    await tester.pumpAndSettle();
    final details = find.text('View Details');
    await tester.ensureVisible(details);
    await tester.pumpAndSettle();
    expect(find.text('PERFORMED BY'), findsOneWidget);
    expect(find.text('AFFECTED MODULE'), findsOneWidget);
    expect(find.text('STATUS'), findsOneWidget);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Open Source Module'), findsOneWidget);
    expect(find.text('private-actor'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reports partial errors and supports retry', (tester) async {
    var calls = 0;
    final source = SystemsDashboardSource(
      rpc: (_, _) async {
        calls++;
        throw StateError('Unavailable');
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LguItDashboardPage(source: source)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Refresh to retry'), findsOneWidget);
    expect(find.text('Data unavailable'), findsWidgets);
    final initialCalls = calls;
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(calls, initialCalls * 2);
  });

  Map<String, dynamic> directory(List<Map<String, dynamic>> rows, int total) =>
      {
        'total': total,
        'summary': {
          'total': total,
          'enabled': total,
          'suspended': 0,
          'unconfirmed': 0,
          'archived': 0,
        },
        'rows': [
          for (final row in rows) {'status': 'enabled', ...row},
        ],
      };

  test(
    'distribution uses mutually exclusive directory roles, including unclassified',
    () async {
      final date = DateTime.utc(2026, 12, 16);
      final source = SystemsDashboardSource(
        rpc: (_, params) async => directory([
          {
            'id': 'a',
            'role': 'organization_officer',
            'created_at': date.toIso8601String(),
          },
          {'id': 'b', 'role': 'other', 'created_at': date.toIso8601String()},
          {'id': 'c', 'role': 'unknown', 'created_at': date.toIso8601String()},
          {'id': 'd', 'created_at': date.toIso8601String()},
        ], 4),
      );
      final accounts = await source.accounts(date);
      expect(accounts.roles['organization_officer'], 1);
      expect(accounts.roles['other'], 2);
      expect(accounts.roles['unrecognized'], 1);
      expect(accounts.roles['resident'], 0);
      expect(
        accounts.roles.values.reduce((a, b) => a + b),
        accounts.counts['total'],
      );
    },
  );

  test(
    'directory ID overlaps count once and inconsistent summaries fail',
    () async {
      final date = DateTime.utc(2026, 12, 16);
      final row = {
        'id': 'duplicate',
        'role': 'resident',
        'created_at': date.toIso8601String(),
      };
      final source = SystemsDashboardSource(
        rpc: (_, _) async => directory([row, row], 1),
      );
      final accounts = await source.accounts(date);
      expect(accounts.created, [date]);
      expect(accounts.counts['total'], 1);
      expect(accounts.counts['enabled'], 1);
      expect(accounts.roles['resident'], 1);
      final inconsistent = SystemsDashboardSource(
        rpc: (_, _) async => directory([row, row], 2),
      );
      await expectLater(inconsistent.accounts(date), throwsFormatException);
    },
  );

  test(
    'successful empty incident data verifies zero; failed read throws',
    () async {
      final empty = SystemsDashboardSource(
        rpc: (_, _) async => {
          'total': 0,
          'rows': [],
          'summary': {
            'open': 0,
            'investigating': 0,
            'resolved': 0,
            'dismissed': 0,
            'critical_active': 0,
          },
        },
      );
      final snapshot = await empty.incidents();
      expect(snapshot.severities.values, everyElement(0));
      expect(snapshot.attention, isEmpty);
      expect(snapshot.updates, isEmpty);
      expect(snapshot.updatesComplete, isTrue);
      final denied = SystemsDashboardSource(
        rpc: (_, _) async => throw StateError('Permission denied'),
      );
      await expectLater(denied.incidents(), throwsStateError);
    },
  );

  test(
    'empty audit and account reads remain distinct from request failures',
    () async {
      final date = DateTime.utc(2026, 12, 16);
      final empty = SystemsDashboardSource(
        rpc: (name, _) async => name == 'kaisa_systems_account_directory'
            ? directory([], 0)
            : {'total': 0, 'as_of': date.toIso8601String(), 'rows': []},
      );
      final accounts = await empty.accounts(date);
      expect(accounts.counts['total'], 0);
      expect(accounts.roles.values, everyElement(0));
      final audit = await empty.audit(source: 'auth');
      expect(audit.complete, isTrue);
      expect(audit.events, isEmpty);
      final denied = SystemsDashboardSource(
        rpc: (_, _) async => throw StateError('Permission denied'),
      );
      await expectLater(denied.audit(source: 'auth'), throwsStateError);
      await expectLater(denied.accounts(date), throwsStateError);
    },
  );

  test(
    'incident aggregation deduplicates IDs and excludes resolved incidents from severity',
    () async {
      Map<String, dynamic> incident(
        String id,
        String status,
        String severity,
        int day,
      ) => {
        'id': id,
        'status': status,
        'severity': severity,
        'version': 2,
        'updated_at': DateTime.utc(2026, 12, day).toIso8601String(),
      };
      final open = incident('a', 'open', 'critical', 15);
      final investigating = incident('b', 'investigating', 'high', 14);
      final resolved = incident('c', 'resolved', 'critical', 16);
      final source = SystemsDashboardSource(
        rpc: (name, params) async {
          if (name == 'kaisa_systems_incident_history') {
            final row = [
              open,
              investigating,
              resolved,
            ].firstWhere((row) => row['id'] == params['p_id']);
            return [
              {
                'previous_status': 'open',
                'new_status': row['status'],
                'created_at': row['updated_at'],
              },
              {
                'previous_status': null,
                'new_status': 'open',
                'created_at': DateTime.utc(2026, 12, 10).toIso8601String(),
              },
            ];
          }
          return {
            'summary': {
              'open': 1,
              'investigating': 1,
              'resolved': 1,
              'dismissed': 0,
              'critical_active': 1,
            },
            'total': 3,
            'rows': [open, investigating, resolved, open],
          };
        },
      );
      final snapshot = await source.incidents();
      expect(snapshot.counts['resolved'], 1);
      expect(snapshot.severities, {
        'critical': 1,
        'high': 1,
        'medium': 0,
        'low': 0,
      });
      expect(snapshot.attention, hasLength(2));
      expect(snapshot.updates, hasLength(6));
      expect(snapshot.updates.first.action, 'security_incident_resolved');
    },
  );
}
