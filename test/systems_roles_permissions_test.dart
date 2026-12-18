import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/roles_permissions_page.dart';

void main() {
  testWidgets('shows live-shaped role data and recorded grants', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RolesPermissionsPage(
            loadOverview: () async => {
              'lgu_assigned': 3,
              'role_mismatches': 0,
              'staff_grant_total': 1,
              'lgu_roles': [
                {'role_key': 'lgu_it_admin', 'assigned': 1, 'suspended': 0},
                {
                  'role_key': 'lgu_verification_admin',
                  'assigned': 1,
                  'suspended': 0,
                },
                {
                  'role_key': 'lgu_operations_admin',
                  'assigned': 1,
                  'suspended': 0,
                },
              ],
              'membership_roles': [],
              'permission_matrix': [
                {
                  'label': 'Role assignments overview',
                  'role_key': 'lgu_it_admin',
                  'verified': true,
                  'note': 'Current session required',
                  'source': 'kaisa_systems_roles_permissions',
                },
              ],
              'inconsistencies': [
                {
                  'account': 'Fixture account',
                  'role_key': 'lgu_operations_admin',
                  'administrator_flag': false,
                  'issue': 'Administrator flag missing',
                },
              ],
              'staff_grants': [
                {
                  'permission_key': 'events.view',
                  'grants': 1,
                  'accounts': 1,
                  'organizations': 1,
                },
              ],
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Systems Superadmin'), findsOneWidget);
    expect(find.text('Role metadata mismatches'), findsOneWidget);
    expect(find.text('1 flagged account'), findsOneWidget);
    expect(find.text('✓'), findsOneWidget);
    expect(find.text('events.view'), findsOneWidget);
    expect(find.text('No approved membership records.'), findsOneWidget);
    await tester.ensureVisible(find.text('View Permissions').first);
    await tester.tap(find.text('View Permissions').first);
    await tester.pumpAndSettle();
    expect(find.text('Read-only policy'), findsOneWidget);
    expect(find.text('ROLE DESCRIPTION'), findsOneWidget);
    expect(find.text('AUTHORIZED MODULES'), findsOneWidget);
    expect(find.text('EFFECTIVE PERMISSIONS'), findsOneWidget);
    expect(find.text('ACCESS RESTRICTIONS'), findsOneWidget);
    expect(find.textContaining('Current session required'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Inspect'));
    await tester.tap(find.text('Inspect'));
    await tester.pumpAndSettle();
    expect(find.text('Access Inconsistency Details'), findsOneWidget);
    expect(
      find.text('No historical detection timestamp is recorded.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('access failure shows error without fabricated data', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RolesPermissionsPage(
            loadOverview: () async => throw StateError('Denied'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Unable to load role assignments. Check your Systems access and connection.',
      ),
      findsOneWidget,
    );
    expect(find.text('LGU role assignments'), findsNothing);
  });
}
