import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_settings_page.dart';
import 'package:kaisa_application/features/lgu_admin/community_affairs/community_settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var displayName = 'Verification Admin';
  var newAppAlerts = true;
  var manualReferrals = true;
  var resubmissionUpdates = true;
  var activeSessionsCount = 2;
  String? passwordResetAt;
  var passwordChanged = false;
  var failNextPreferenceUpdate = false;
  var recoverCalls = 0;
  var logoutOtherCalls = 0;

  Map<String, dynamic> overviewPayload() => {
    'user_id': 'b2212275-e468-4006-8426-e0da14b64e35',
    'email': 'verification.admin@kaisa.example.com',
    'display_name': displayName,
    'role_code': 'lgu_verification_admin',
    'role_label': 'Verification Administrator',
    'role_verified': true,
    'created_at': '2026-11-17T10:10:07Z',
    'last_sign_in_at': '2026-12-15T14:51:03Z',
    'email_confirmed': true,
    'account_status': 'Active',
    'mfa_enabled': false,
    'mfa_factors': const [],
    'active_sessions_count': activeSessionsCount,
    'sessions': [
      {
        'id': 'sess-1',
        'created_at': '2026-12-15T14:00:00Z',
        'updated_at': '2026-12-15T14:51:03Z',
        'aal': 'aal1',
        'user_agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/158.0.0.0',
        'ip': '180.195.75.121',
      },
      if (activeSessionsCount > 1)
        {
          'id': 'sess-2',
          'created_at': '2026-12-14T19:54:33Z',
          'updated_at': '2026-12-14T19:54:33Z',
          'aal': 'aal1',
          'user_agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/158.0.0.0',
          'ip': '110.54.167.191',
        },
    ],
    'preferences': {
      'new_application_alerts': newAppAlerts,
      'manual_review_referrals': manualReferrals,
      'resubmission_updates': resubmissionUpdates,
    },
    'password_reset_requested_at': passwordResetAt,
    'updated_at': '2026-12-15T14:55:00Z',
  };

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
        authFlowType: AuthFlowType.implicit,
        localStorage: EmptyLocalStorage(),
      ),
      httpClient: MockClient((request) async {
        final segment = request.url.pathSegments.isEmpty
            ? ''
            : request.url.pathSegments.last;
        Object data = {};
        var status = 200;

        switch (segment) {
          case 'token':
            data = {
              'access_token': 'e30.$claims.test',
              'token_type': 'bearer',
              'refresh_token': 'test-refresh',
              'user': {
                'id': 'b2212275-e468-4006-8426-e0da14b64e35',
                'aud': 'authenticated',
                'email': 'verification.admin@kaisa.example.com',
                'app_metadata': {
                  'is_super_admin': true,
                  'kaisa_lgu_role': 'lgu_verification_admin',
                },
                'user_metadata': {'full_name': displayName},
              },
            };
          case 'user':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            if (body.containsKey('password')) {
              expect(body['current_password'], 'mock-password');
              expect(body['password'], 'MockReplacement123!');
              passwordChanged = true;
            }
            final meta = Map<String, dynamic>.from(
              (body['data'] as Map?) ?? const {},
            );
            if (meta['full_name'] is String) {
              displayName = meta['full_name'] as String;
            }
            data = {
              'id': 'b2212275-e468-4006-8426-e0da14b64e35',
              'aud': 'authenticated',
              'email': 'verification.admin@kaisa.example.com',
              'app_metadata': {
                'is_super_admin': true,
                'kaisa_lgu_role': 'lgu_verification_admin',
              },
              'user_metadata': {'full_name': displayName},
            };
          case 'recover':
            recoverCalls++;
            data = {};
          case 'logout':
            logoutOtherCalls++;
            activeSessionsCount = 1;
            data = {};
          case 'kaisa_community_settings_overview':
            data = overviewPayload();
          case 'kaisa_community_update_settings':
            if (failNextPreferenceUpdate) {
              failNextPreferenceUpdate = false;
              status = 500;
              data = {'message': 'Simulated database write error'};
              break;
            }
            final args = jsonDecode(request.body) as Map<String, dynamic>;
            if (args['p_display_name'] is String) {
              displayName = (args['p_display_name'] as String).trim();
            }
            if (args['p_restore_defaults'] == true) {
              newAppAlerts = true;
              manualReferrals = true;
              resubmissionUpdates = true;
            } else {
              if (args['p_new_application_alerts'] is bool) {
                newAppAlerts = args['p_new_application_alerts'] as bool;
              }
              if (args['p_manual_review_referrals'] is bool) {
                manualReferrals = args['p_manual_review_referrals'] as bool;
              }
              if (args['p_resubmission_updates'] is bool) {
                resubmissionUpdates = args['p_resubmission_updates'] as bool;
              }
            }
            if (args['p_mark_password_reset'] == true) {
              passwordResetAt = '2026-12-15T15:00:00Z';
            }
            data = overviewPayload();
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
      email: 'verification.admin@kaisa.example.com',
      password: 'mock-password',
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  setUp(() {
    displayName = 'Verification Admin';
    newAppAlerts = true;
    manualReferrals = true;
    resubmissionUpdates = true;
    activeSessionsCount = 2;
    passwordResetAt = null;
    failNextPreferenceUpdate = false;
    recoverCalls = 0;
    logoutOtherCalls = 0;
  });

  test('formatPhtTimestamp formats UTC into PHT accurately', () {
    final dt = DateTime.parse('2026-11-17T10:10:07Z');
    expect(formatPhtTimestamp(dt), 'Nov 17, 2026 • 6:10 PM');
  });

  testWidgets(
    'renders one settings page, persists account changes, and navigates',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final router = GoRouter(
        initialLocation: '/lgu-admin/verification/settings',
        routes: [
          GoRoute(
            path: '/lgu-admin/verification/settings',
            builder: (_, _) =>
                const Scaffold(body: VerificationSettingsPage(unified: true)),
          ),
          GoRoute(
            path: '/lgu-admin/verification/applications',
            builder: (_, _) =>
                const Scaffold(body: Text('Applications Destination')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MaterialApp.router(theme: AppTheme.lightTheme, routerConfig: router),
      );
      await tester.pumpAndSettle();

      for (final size in [
        const Size(360, 800),
        const Size(720, 900),
        const Size(1440, 1200),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('Verification Settings'), findsOneWidget);
        expect(find.text('Account Security'), findsOneWidget);
        expect(find.text('Notification Preferences'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      var previousSectionTop = 0.0;
      for (final title in [
        'Administrator Profile',
        'Account Security',
        'Notification Preferences',
        'Administrator Responsibilities',
      ]) {
        final top = tester.getTopLeft(find.text(title)).dy;
        expect(top, greaterThan(previousSectionTop));
        previousSectionTop = top;
      }

      expect(find.text('Verification Settings'), findsOneWidget);
      expect(find.text('VA'), findsOneWidget);
      expect(find.text('Verification Admin'), findsOneWidget);
      expect(find.text('b2212275-e468-4006-8426-e0da14b64e35'), findsOneWidget);
      expect(find.text('Nov 17, 2026 • 6:10 PM'), findsOneWidget);
      expect(find.text('Dec 15, 2026 • 10:51 PM'), findsOneWidget);
      expect(find.text('Active • Verified Session'), findsOneWidget);
      expect(find.text('Account Security'), findsOneWidget);
      expect(find.text('Not Enabled'), findsOneWidget);
      expect(find.text('2 active sessions'), findsOneWidget);
      expect(find.text('Notification Preferences'), findsOneWidget);
      expect(find.text('Administrator Responsibilities'), findsOneWidget);

      // Edit Profile -> updates Supabase Auth + DB RPC
      await tester.tap(find.text('Edit Profile'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Maria Santos');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Maria Santos'), findsOneWidget);
      expect(find.text('MS'), findsOneWidget);

      // Toggle Notification Preference -> persists & restores defaults
      final newAppSwitch = find.byKey(
        const ValueKey('pref-switch-new_application_alerts'),
      );
      await tester.ensureVisible(newAppSwitch);
      await tester.tap(newAppSwitch);
      await tester.pumpAndSettle();
      expect(newAppAlerts, isFalse);

      // Simulate DB failure on next toggle -> reverts cleanly
      failNextPreferenceUpdate = true;
      await tester.tap(
        find.byKey(const ValueKey('pref-switch-manual_review_referrals')),
      );
      await tester.pumpAndSettle();
      expect(manualReferrals, isTrue);

      // Restore defaults
      await tester.ensureVisible(find.text('Restore Defaults'));
      await tester.tap(find.text('Restore Defaults'));
      await tester.pumpAndSettle();
      expect(newAppAlerts, isTrue);

      expect(find.text('Send Reset Email'), findsNothing);
      final references = find.text('View Administrative Reason Codes');
      await tester.ensureVisible(references);
      await tester.tap(references);
      await tester.pumpAndSettle();
      expect(find.textContaining('Audit reference: R01'), findsOneWidget);
      expect(find.textContaining('Audit reference: R10'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(
        find.text('Contact IT for account recovery assistance.'),
        findsOneWidget,
      );
      expect(recoverCalls, 0);
      await tester.ensureVisible(find.text('Change Password'));
      await tester.tap(find.text('Change Password'));
      await tester.pumpAndSettle();
      expect(find.text('Current password'), findsOneWidget);
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextFormField),
      );
      await tester.enterText(fields.at(0), 'mock-password');
      await tester.enterText(fields.at(1), 'MockReplacement123!');
      await tester.enterText(fields.at(2), 'MockReplacement123!');
      await tester.tap(find.text('Save password'));
      await tester.pumpAndSettle();
      expect(passwordChanged, isTrue);
      expect(recoverCalls, 0);
      await tester.pumpAndSettle();

      final mfa = find.text('Two-Factor Authentication');
      await tester.ensureVisible(mfa);
      await tester.tap(mfa);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Active Sessions dialog -> Sign out other sessions
      await tester.ensureVisible(find.text('Active Sessions'));
      await tester.tap(find.text('Active Sessions'));
      await tester.pumpAndSettle();
      expect(find.text('Sign out other sessions'), findsOneWidget);
      await tester.tap(find.text('Sign out other sessions'));
      await tester.pumpAndSettle();
      expect(logoutOtherCalls, 1);
      expect(find.text('1 active desktop session'), findsOneWidget);

      // Responsibility card navigation
      await tester.ensureVisible(find.text('Resident identity review'));
      await tester.tap(find.text('Resident identity review'));
      await tester.pumpAndSettle();
      expect(find.text('Applications Destination'), findsOneWidget);
      final disconnect = Supabase.instance.client.realtime.disconnect();
      await tester.pump(const Duration(seconds: 7));
      await disconnect;
      expect(tester.takeException(), isNull);
    },
  );
}
