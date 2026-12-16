import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/account_management_page.dart';

void main() {
  Map<String, dynamic> response({List<Map<String, dynamic>> rows = const []}) => {
    'summary': {'total': rows.length, 'enabled': rows.length, 'suspended': 0, 'unconfirmed': 0, 'archived': 0},
    'total': rows.length,
    'rows': rows,
  };

  testWidgets('renders account data and sends search to the authorized loader', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AccountManagementPage(
      loadDirectory: (params) async {
        requests.add(params);
        if (params['p_search'] != null) return response();
        return response(rows: [
          {'id': 'test-uuid', 'display_name': 'Test account', 'masked_email': 't***@example.test',
           'role': 'resident', 'status': 'enabled', 'created_at': '2026-01-01T00:00:00Z'},
        ]);
      },
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Test account'), findsOneWidget);
    expect(find.text('t***@example.test'), findsOneWidget);
    expect(requests.first['p_offset'], 0);
    await tester.enterText(find.byType(TextField), 'not found');
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    expect(requests.last['p_search'], 'not found');
    expect(find.text('No accounts match the selected filters.'), findsOneWidget);
    expect(find.text('Test account'), findsNothing);
  });

  testWidgets('access failure never renders fake accounts', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AccountManagementPage(
      loadDirectory: (_) async => throw StateError('Denied'),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load accounts. Check your Systems access and connection.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Total accounts'), findsNothing);
  });
}
