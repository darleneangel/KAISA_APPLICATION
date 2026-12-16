import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/features/lgu_admin/systems/security_logs_page.dart';

void main() {
  testWidgets('shows existing log, source coverage warning, and filters', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1250, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final requests = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SecurityLogsPage(
      loadLogs: (params) async {
        requests.add(params);
        final found = params['p_search'] == null;
        return {
          'summary': {'total': 1, 'auth': 0, 'staff': 1},
          'total': found ? 1 : 0,
          'rows': found ? [
            {'source': 'staff', 'event_id': 'fixture-1', 'action': 'invitation_created',
              'created_at': '2026-12-10T08:00:00Z', 'actor_id': 'fixture-account'},
          ] : [],
        };
      },
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Invitation Created'), findsOneWidget);
    expect(find.textContaining('No authentication rows'), findsOneWidget);
    await tester.tap(find.text('Invitation Created'));
    await tester.pumpAndSettle();
    expect(find.text('Actor account ID: fixture-account'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'not found');
    await tester.tap(find.byTooltip('Search logs'));
    await tester.pumpAndSettle();
    expect(requests.last['p_search'], 'not found');
    expect(find.text('No recorded events match these filters.'), findsOneWidget);
  });

  testWidgets('does not display fabricated counts on failure', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SecurityLogsPage(
      loadLogs: (_) async => throw StateError('Denied'),
    ))));
    await tester.pumpAndSettle();
    expect(find.text('Unable to load security logs. Check your Systems access and connection.'), findsOneWidget);
    expect(find.text('Recorded events'), findsNothing);
  });
}
