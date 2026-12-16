import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/roles_permissions_page.dart';

void main() {
  testWidgets('shows live-shaped role data and recorded grants', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RolesPermissionsPage(
      loadOverview: () async => {
        'lgu_assigned': 3, 'role_mismatches': 0, 'staff_grant_total': 1,
        'lgu_roles': [
          {'role_key': 'lgu_it_admin', 'assigned': 1, 'suspended': 0},
          {'role_key': 'lgu_verification_admin', 'assigned': 1, 'suspended': 0},
          {'role_key': 'lgu_operations_admin', 'assigned': 1, 'suspended': 0},
        ],
        'membership_roles': [],
        'staff_grants': [
          {'permission_key': 'events.view', 'grants': 1, 'accounts': 1, 'organizations': 1},
        ],
      },
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Systems Superadmin'), findsOneWidget);
    expect(find.text('Role metadata mismatches'), findsOneWidget);
    expect(find.text('events.view'), findsOneWidget);
    expect(find.text('No approved membership records.'), findsOneWidget);
  });

  testWidgets('access failure shows error without fabricated data', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RolesPermissionsPage(
      loadOverview: () async => throw StateError('Denied'),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load role assignments. Check your Systems access and connection.'), findsOneWidget);
    expect(find.text('LGU role assignments'), findsNothing);
  });
}
