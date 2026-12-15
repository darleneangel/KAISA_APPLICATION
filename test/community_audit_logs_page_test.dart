import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_audit_logs_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var auditRequests = 0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://kaisa-audit-test.invalid',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        expect(request.url.path, endsWith('/rpc/kaisa_community_audit_logs'));
        auditRequests++;
        expect(jsonDecode(request.body), {
          'p_offset': 0,
          'p_module': 'All',
          'p_query': '',
          'p_days': 0,
        });
        return http.Response(
          jsonEncode({
            'rows': [
              {
                'id': 'audit-1',
                'created_at': '2026-12-16T01:00:00Z',
                'category': 'Authentication',
                'action': 'Login',
                'subject': 'verification.admin@kaisa.example.com',
                'actor': 'Verification Admin',
                'actor_role': 'Community Affairs Administrator',
                'details': 'Administrator authenticated into workspace',
              },
              {
                'id': 'audit-2',
                'created_at': '2026-12-15T10:00:00Z',
                'category': 'Organization Registry',
                'action': 'Registered',
                'subject': 'Test Organization',
                'actor': 'Maria Santos',
                'details': 'Organization record created',
                'previous_value': null,
                'new_value': 'unpublished',
              },
            ],
            'total': 2,
            'registry': 1,
            'assignments': 0,
            'authentication': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets(
    'renders full-width table with exact columns, Manila date format, and details modal',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: VerificationAuditLogsPage())),
      );
      await tester.pumpAndSettle();

      expect(auditRequests, 1);
      expect(find.text('ADMINISTRATOR'), findsOneWidget);
      expect(find.text('ACTION'), findsOneWidget);
      expect(find.text('SUBJECT'), findsOneWidget);
      expect(find.text('DATE & TIME'), findsOneWidget);
      expect(find.text('DETAILS'), findsOneWidget);
      expect(find.text('ORGANIZATION'), findsNothing);
      expect(find.text('MODULE'), findsNothing);

      // Exact column order check
      final adminX = tester.getTopLeft(find.text('ADMINISTRATOR')).dx;
      final actionX = tester.getTopLeft(find.text('ACTION')).dx;
      final subjectX = tester.getTopLeft(find.text('SUBJECT')).dx;
      final dateX = tester.getTopLeft(find.text('DATE & TIME')).dx;
      final detailsX = tester.getTopLeft(find.text('DETAILS')).dx;
      expect(adminX < actionX, isTrue);
      expect(actionX < subjectX, isTrue);
      expect(subjectX < dateX, isTrue);
      expect(dateX < detailsX, isTrue);

      // Full-width table extends toward right edge of card
      final tableRect = tester.getRect(find.byType(DataTable));
      expect(tableRect.width, greaterThanOrEqualTo(1180));

      // Asia/Manila exact formatting: 2026-12-16T01:00:00Z -> December 16, 2026 9:00 AM
      expect(find.text('December 16, 2026 9:00 AM'), findsOneWidget);
      expect(find.text('December 15, 2026 6:00 PM'), findsOneWidget);
      expect(find.text('Verification Admin'), findsOneWidget);
      expect(find.text('Login'), findsOneWidget);
      expect(find.text('Test Organization'), findsOneWidget);

      // Open View Details modal on the first row
      await tester.tap(find.text('View Details').first);
      await tester.pumpAndSettle();
      expect(find.text('Administrator role'), findsOneWidget);
      expect(find.text('Community Affairs Administrator'), findsOneWidget);
      expect(
        find.text('Administrator authenticated into workspace'),
        findsOneWidget,
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    },
  );
}
