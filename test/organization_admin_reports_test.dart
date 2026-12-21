import 'dart:convert';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/organization_admin/reports/kaisa_org_reports_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const organizationId = 'org-1';
  const eventId = 'event-1';
  final calledRpcs = <String>[];
  final requestedEventIds = <Object?>[];

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final function = request.url.pathSegments.last;
        calledRpcs.add(function);
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        if (function == 'kaisa_admin_reports_v4') {
          requestedEventIds.add(params['p_event_id']);
        }
        final Object response = switch (function) {
          'kaisa_admin_reports_v4' => {
            'event_summary': [
              {
                'event_id': eventId,
                'event': 'Coastal cleanup',
                'category': 'Environment',
                'status': 'published',
                'starts_at': '2026-06-10T09:00:00.000Z',
                'ends_at': '2026-06-10T11:00:00.000Z',
                'location': 'Cavite City',
                'registered': 12,
                'attended': 9,
                'turnout_rate': 75,
                'feedback_count': 1,
                'hours_credited': 16,
              },
            ],
            'metrics': {
              'events': 1,
              'registered': 12,
              'attended': 9,
              'turnout_rate': 75,
              'average_rating': 4.5,
              'feedback_count': 1,
              'hours_credited': 16,
              'organization_average_rating': 4.0,
              'organization_feedback_count': 1,
            },
            'attendance_trend': [
              {'date': '2026-06-10', 'attendance': 9, 'cumulative': 9},
            ],
            'category_summary': [
              {
                'category': 'Environment',
                'events': 1,
                'registered': 12,
                'attended': 9,
              },
            ],
            'rating_distribution': [
              {'rating': 1, 'count': 0},
              {'rating': 2, 'count': 0},
              {'rating': 3, 'count': 0},
              {'rating': 4, 'count': 0},
              {'rating': 5, 'count': 1},
            ],
            'recent_feedback': [
              {
                'event_id': eventId,
                'event': 'Coastal cleanup',
                'rating': 5,
                'comment': 'A meaningful and well-run event.',
                'created_at': '2026-06-10T12:00:00.000Z',
              },
            ],
            'recent_organization_feedback': [
              {
                'rating': 4,
                'comment': 'The organization responds quickly.',
                'created_at': '2026-06-10T13:00:00.000Z',
              },
            ],
          },
          'kaisa_admin_report_attendance_v4' => {
            'total': 1,
            'rows': [
              {
                'resident_id': 'resident-1',
                'name': 'Alex Resident',
                'event_id': eventId,
                'event': 'Coastal cleanup',
                'registration_status': 'attended',
                'registered_at': '2026-06-01T10:00:00.000Z',
                'attendance_at': '2026-06-10T09:00:00.000Z',
                'verification': 'Attendance verified',
                'status': 'Attended',
                'hours_credited': 2,
              },
            ],
          },
          _ => throw StateError('Unexpected RPC: $function'),
        };
        if (function == 'kaisa_admin_reports_v4') {
          expect(params['p_organization_id'], organizationId);
          expect(params['p_from'], isA<String>());
          expect(params['p_to'], isA<String>());
          expect(params['p_event_status'], 'all');
        }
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

  testWidgets('shows scoped report metrics, resident feedback, and attendance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final router = GoRouter(
      initialLocation:
          '/organization-admin/reports?organizationId=$organizationId&eventId=$eventId',
      routes: [
        GoRoute(
          path: '/organization-admin/reports',
          builder: (_, _) => const Scaffold(body: KaisaOrgReportsPage()),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(routerConfig: router, theme: AppTheme.lightTheme),
    );
    await tester.pumpAndSettle();

    expect(find.text('Reports & Exports'), findsOneWidget);
    expect(find.text('Attendance by Event & Category'), findsOneWidget);
    expect(find.text('Coastal cleanup'), findsWidgets);
    expect(find.text('A meaningful and well-run event.'), findsOneWidget);
    expect(find.text('The organization responds quickly.'), findsOneWidget);
    expect(find.text('Organization: 4.0 Avg · 1 rating'), findsOneWidget);
    expect(find.text('Alex Resident'), findsOneWidget);
    expect(find.text('Attendance verified'), findsOneWidget);
    final table = find.byKey(const ValueKey('attendance-table'));
    final viewport = find.byKey(const ValueKey('attendance-table-scroll'));
    final viewPdf = find.ancestor(
      of: find.text('View PDF'),
      matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
    );
    expect(tester.getSize(table).width, tester.getSize(viewport).width);
    expect(tester.getTopLeft(table).dx, tester.getTopLeft(viewport).dx);
    expect(tester.getSize(viewPdf).height, greaterThanOrEqualTo(40));
    expect(
      find.descendant(
        of: viewPdf,
        matching: find.byIcon(Icons.picture_as_pdf_outlined),
      ),
      findsOneWidget,
    );
    expect(
      calledRpcs,
      containsAll([
        'kaisa_admin_reports_v4',
        'kaisa_admin_report_attendance_v4',
      ]),
    );
    expect(requestedEventIds, containsAll([null, eventId]));

    await tester.tap(find.byTooltip('Filter by event'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('All Events'));
    await tester.pumpAndSettle();
    expect(requestedEventIds.last, isNull);
    expect(tester.takeException(), isNull);

    final dark = AppTheme.darkTheme;
    await tester.pumpWidget(
      MaterialApp.router(routerConfig: router, theme: dark),
    );
    await tester.pumpAndSettle();

    final chart = tester.widget<BarChart>(find.byType(BarChart).first);
    final rods = chart.data.barGroups.first.barRods;
    expect(rods.first.color, dark.colorScheme.outlineVariant);
    expect(rods.last.color, dark.colorScheme.primary);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(390, 850);
    await tester.pumpAndSettle();
    await tester.ensureVisible(viewport);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(table).width,
      greaterThan(tester.getSize(viewport).width),
    );
    final horizontalScroll = tester.widget<SingleChildScrollView>(viewport);
    final position = horizontalScroll.controller!.position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(viewPdf.hitTestable(), findsOneWidget);
    expect(tester.widget<OutlinedButton>(viewPdf).onPressed, isNotNull);
  });
}
