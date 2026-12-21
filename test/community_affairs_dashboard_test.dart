import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_dashboard_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const base = '/lgu-admin/verification';
  var reportRequests = 0;
  var auditRequests = 0;
  var failAudit = false;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final claims = base64Url.encode(
      utf8.encode(
        jsonEncode({
          'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
        }),
      ),
    );
    await Supabase.initialize(
      url: 'https://kaisa-test.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final Object data;
        var status = 200;
        switch (request.url.pathSegments.last) {
          case 'token':
            data = {
              'access_token': 'e30.$claims.test',
              'token_type': 'bearer',
              'refresh_token': 'test-refresh',
              'user': {'id': 'test-admin', 'aud': 'authenticated'},
            };
          case 'kaisa_community_report':
            reportRequests++;
            final args = jsonDecode(request.body) as Map<String, dynamic>;
            final from = DateTime.parse(args['p_from'] as String);
            final to = DateTime.parse(args['p_to'] as String);
            expect(to.difference(from).inDays, 89);
            expect(args['p_barangay'], isNull);
            expect(args['p_category'], isNull);
            data = {
              'from': '2026-09-17',
              'to': '2026-12-15',
              'generated_at': '2026-12-14T19:04:00Z',
              'metrics': {
                'Resident profiles': 30,
                'Tier 2 residents': 12,
                'Registered organizations': 9,
                'Organizations with assigned admin': 7,
              },
              'groups': [
                {
                  'section': 'Organization categories',
                  'label': 'Civic',
                  'count': 6,
                },
                {
                  'section': 'Organization categories',
                  'label': 'Environment',
                  'count': 3,
                },
                {
                  'section': 'Publication status',
                  'label': 'published',
                  'count': 8,
                },
                {
                  'section': 'Publication status',
                  'label': 'unpublished',
                  'count': 1,
                },
                {
                  'section': 'New resident profiles by month',
                  'label': '2026-11',
                  'count': 22,
                },
                {
                  'section': 'New organizations by month',
                  'label': '2026-12',
                  'count': 3,
                },
              ],
            };
          case 'kaisa_community_audit_logs':
            auditRequests++;
            expect(jsonDecode(request.body), {
              'p_offset': 0,
              'p_module': 'All',
              'p_query': '',
              'p_days': 0,
            });
            if (failAudit) {
              status = 403;
              data = {'code': '42501', 'message': 'Fixture denial'};
            } else {
              data = {
                'rows': [
                  {
                    'action': 'Registered',
                    'subject': 'Test Community Group',
                    'created_at': '2026-12-11T07:52:00Z',
                  },
                ],
              };
            }
          default:
            throw StateError('Unexpected request ${request.url.path}');
        }
        return http.Response(
          jsonEncode(data),
          status,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'admin@example.invalid',
      password: 'mock-password',
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets(
    'dashboard reads and refreshes Supabase data and opens audit logs',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1040);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = GoRouter(
        initialLocation: '$base/dashboard',
        routes: [
          GoRoute(
            path: '$base/dashboard',
            builder: (_, _) =>
                const Scaffold(body: VerificationDashboardPage()),
          ),
          GoRoute(
            path: '$base/audit-logs',
            builder: (_, _) => const Scaffold(body: Text('Audit destination')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      );
      await tester.pumpAndSettle();

      final heading = tester.widget<Text>(
        find.text('Community Affairs Dashboard'),
      );
      expect(heading.style?.fontFamily, AppTheme.headingFont);
      expect(find.text('40.0% of profiles'), findsOneWidget);
      expect(find.text('Of 9 registered organizations'), findsOneWidget);
      expect(find.text('Organizations by category'), findsOneWidget);
      expect(find.text('Organization publication status'), findsOneWidget);
      expect(find.textContaining('66.7%'), findsOneWidget);
      expect(find.textContaining('88.9%'), findsOneWidget);
      expect(find.textContaining('3:04 AM PHT'), findsOneWidget);
      await tester.tap(find.text('Refresh data'));
      await tester.pumpAndSettle();
      expect(reportRequests, 2);
      expect(auditRequests, 2);

      final audit = find.text('View in Audit Log');
      await tester.scrollUntilVisible(
        audit.hitTestable(),
        390,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Test Community Group'), findsOneWidget);
      expect(find.text('Peak: Nov (22)'), findsOneWidget);
      await tester.tap(audit);
      await tester.pumpAndSettle();
      expect(find.text('Audit destination'), findsOneWidget);
    },
  );

  testWidgets('audit failure preserves dashboard metrics on a narrow screen', (
    tester,
  ) async {
    failAudit = true;
    addTearDown(() => failAudit = false);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const Scaffold(body: VerificationDashboardPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('40.0% of profiles'), findsOneWidget);
    final unavailable = find.text(
      'Unable to retrieve recent activity. Refresh to retry.',
    );
    await tester.scrollUntilVisible(
      unavailable.hitTestable(),
      490,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(unavailable, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
