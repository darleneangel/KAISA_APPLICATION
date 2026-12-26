import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/lgu_admin_assignments_page.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('assigns an eligible account and revokes it from details', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1250, 950));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const role = 'lgu_verification_admin';
    final row = <String, dynamic>{
      'id': 'fixture-id',
      'email': 'resident@example.test',
      'name': 'Resident Fixture',
      'account_status': 'active',
    };
    var status = 'eligible';
    Future<dynamic> rpc(String name, Map<String, dynamic> params) async {
      switch (name) {
        case 'kaisa_systems_lgu_assignments':
          if (params['p_eligible'] == true) {
            expect(params['p_search'], 'Resident');
            return {
              'rows': [row],
            };
          }
          return {
            'rows': status == 'eligible'
                ? []
                : [
                    {...row, 'status': status, 'display_role': role},
                  ],
            'total': status == 'eligible' ? 0 : 1,
            'summary': {
              'community': status == 'active' ? 1 : 0,
              'operations': 0,
              'revoked': status == 'revoked' ? 1 : 0,
            },
            'activity': [],
          };
        case 'kaisa_systems_lgu_assignment_details':
          expect(params['p_id'], row['id']);
          return {
            ...row,
            'history': [
              {'new_role': role, 'reason': 'Assignment fixture'},
            ],
          };
        case 'kaisa_systems_lgu_assignment_change':
          expect(params['p_id'], row['id']);
          expect(params['p_expected_role'], row['role']);
          expect(params['p_version'], row['version']);
          if (status == 'eligible') {
            expect(params['p_role'], role);
            expect(params['p_reason'], endsWith('Assignment fixture'));
            row['role'] = role;
            row['version'] = 'assignment-version';
            status = 'active';
          } else {
            expect(params['p_role'], isNull);
            expect(params['p_reason'], endsWith('Revocation fixture'));
            row['role'] = null;
            status = 'revoked';
          }
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: LguAdminAssignmentsPage(rpc: rpc)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assign Administrator'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search by name, email, or account ID'),
      'Resident',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resident Fixture'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Community Affairs Administrator'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byType(DropdownButtonFormField<String>).last,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('R01').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextFormField));
    await tester.enterText(find.byType(TextFormField), 'Assignment fixture');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Assignment'));
    await tester.pumpAndSettle();
    expect(find.text('Active'), findsOneWidget);

    await tester.tap(find.text('View Details'));
    await tester.pumpAndSettle();
    expect(find.text('Assignment History'), findsOneWidget);
    await tester.tap(find.text('Revoke Assignment').last);
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Revocation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('R08').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Revocation fixture');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm Revocation'));
    await tester.pumpAndSettle();
    expect(find.text('Revoked'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unauthorized directory cannot expose assignment actions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LguAdminAssignmentsPage(
            rpc: (_, _) async => throw const PostgrestException(
              message: 'Forbidden',
              code: '42501',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('This action is not authorized.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Assign Administrator'),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}
