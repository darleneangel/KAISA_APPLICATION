import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/organization_admin/dashboard/organization_admin_dashboard_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const eventId = 'event-1';
  const organizationId = 'org-1';
  final requestedFunctions = <String>[];

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    final now = DateTime.now();
    final start = DateTime(now.year, now.month - 1, 10);
    final end = start.add(const Duration(hours: 2));
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      anonKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final function = request.url.pathSegments.last;
        final params = jsonDecode(request.body) as Map<String, dynamic>?;
        requestedFunctions.add(function);
        if (function == 'kaisa_admin_overview' ||
            function == 'kaisa_admin_event_schedule') {
          expect(params?['p_organization_id'], organizationId);
        }
        if (function == 'kaisa_event_modal_feedback') {
          expect(params?['p_event_id'], eventId);
        }
        final Object response = switch (function) {
          'kaisa_admin_my_organizations' => [
            {'id': organizationId, 'name': 'KAISA Test Organization'},
          ],
          'kaisa_admin_overview' => {
            'approved_members': 10,
            'pending_members': 2,
            'events': 1,
            'checked_in': 8,
            'event_summary': [
              {'event_id': eventId, 'registered': 10, 'present': 8},
            ],
          },
          'kaisa_admin_event_schedule' => [
            {
              'event_id': eventId,
              'title': 'Coastal Cleanup',
              'category': 'Environment',
              'location': 'Cavite City Shoreline',
              'starts_at': start.toIso8601String(),
              'ends_at': end.toIso8601String(),
              'status': 'published',
              'capacity': 12,
              'registered': 10,
              'present': 8,
              'completed': 7,
            },
          ],
          'kaisa_event_modal_feedback' => [
            {
              'rating': 5,
              'feedback': 'Well organized and easy to join.',
              'created_at': end.toIso8601String(),
            },
          ],
          _ => throw StateError('Unexpected request for $function'),
        };
        return http.Response(
          jsonEncode(response),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets('uses scoped event data for period totals, reviews and links', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = GoRouter(
      initialLocation:
          '/organization-admin/dashboard?organizationId=$organizationId',
      routes: [
        GoRoute(
          path: '/organization-admin/dashboard',
          builder: (_, _) => const Scaffold(body: KaisaOrgAdminDashboardPage()),
        ),
        GoRoute(
          path: '/organization-admin/events',
          builder: (_, state) => Scaffold(body: Text(state.uri.toString())),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    expect(requestedFunctions, contains('kaisa_event_modal_feedback'));
    expect(find.text('80.0%'), findsNothing);
    await tester.tap(find.text('Last 6 Months'));
    await tester.pumpAndSettle();
    expect(find.text('8 of 10 registered attended'), findsOneWidget);
    expect(find.text('Events with Attendance'), findsOneWidget);
    expect(find.text('Completed Check-outs'), findsNothing);
    expect(find.text('5.0 / 5'), findsOneWidget);
    final table = find.byKey(const ValueKey('tracker-table'));
    final scroll = find.byKey(const ValueKey('tracker-scroll'));
    expect(tester.getSize(table).width, tester.getSize(scroll).width);
    expect(find.widgetWithText(DataTable, 'Quick Action'), findsOneWidget);
    expect(find.text('View PDF'), findsWidgets);

    tester.view.physicalSize = const Size(360, 720);
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: router, theme: ThemeData.dark()),
    );
    await tester.pumpAndSettle();
    expect(table, findsNothing);
    expect(find.text('Upcoming & Ongoing Events Tracker'), findsOneWidget);
    final review = find.text('Well organized and easy to join.');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final manageEvents = find.text('Manage Events');
    await tester.ensureVisible(manageEvents);
    await tester.pumpAndSettle();
    await tester.tap(manageEvents);
    await tester.pumpAndSettle();
    expect(
      find.text('/organization-admin/events?organizationId=$organizationId'),
      findsOneWidget,
    );
  });
}
