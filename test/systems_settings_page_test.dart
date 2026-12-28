import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/features/lgu_admin/systems/systems_settings_page.dart';
import 'package:kaisa_application/features/lgu_admin/systems/systems_settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var fullName = 'R. Mendoza';
  var secIncidents = true;
  var accountAccess = true;
  var rolePerm = true;
  var sysHealth = true;
  var recoverCalls = 0;

  Map<String, dynamic> overviewPayload() => {
    'user_id': 'usr-1001a9c0-4f82-4e11',
    'email': 'r.mendoza@kaisa.gov.ph',
    'full_name': fullName,
    'role_code': 'lgu_it_admin',
    'role_label': 'Systems Administrator',
    'role_verified': true,
    'account_status': 'Active',
    'created_at': '2026-01-05T02:00:00Z',
    'last_sign_in_at': '2026-12-18T11:30:00Z',
    'preferences': {
      'security_incident_updates': secIncidents,
      'account_access_changes': accountAccess,
      'role_permission_changes': rolePerm,
      'system_health_alerts': sysHealth,
    },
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
      url: 'https://kaisa-sys-settings.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        autoRefreshToken: false,
        localStorage: const EmptyLocalStorage(),
        pkceAsyncStorage: _TestPkceStorage(),
      ),
      httpClient: MockClient((request) async {
        final seg = request.url.pathSegments.isEmpty
            ? ''
            : request.url.pathSegments.last;
        Object data = {};
        switch (seg) {
          case 'token':
            data = {
              'access_token': 'e30.$claims.test',
              'token_type': 'bearer',
              'refresh_token': 'test-refresh',
              'user': {
                'id': 'usr-1001a9c0-4f82-4e11',
                'aud': 'authenticated',
                'email': 'r.mendoza@kaisa.gov.ph',
                'app_metadata': {
                  'is_super_admin': true,
                  'kaisa_lgu_role': 'lgu_it_admin',
                },
                'user_metadata': {'full_name': fullName},
              },
            };
          case 'user':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final meta = Map<String, dynamic>.from(
              (body['data'] as Map?) ?? const {},
            );
            if (meta['full_name'] is String) {
              fullName = meta['full_name'] as String;
            }
            data = {
              'id': 'usr-1001a9c0-4f82-4e11',
              'aud': 'authenticated',
              'email': 'r.mendoza@kaisa.gov.ph',
              'created_at': '2026-01-05T02:00:00Z',
              'app_metadata': {
                'is_super_admin': true,
                'kaisa_lgu_role': 'lgu_it_admin',
              },
              'user_metadata': {'full_name': fullName},
            };
          case 'kaisa-systems-recovery':
            recoverCalls++;
            data = {'sent': true};
          case 'kaisa_systems_settings_overview':
            data = overviewPayload();
          case 'kaisa_systems_update_settings':
            final args = jsonDecode(request.body) as Map<String, dynamic>;
            if (args['p_full_name'] is String) {
              fullName = (args['p_full_name'] as String).trim();
            }
            if (args['p_restore_defaults'] == true) {
              secIncidents = true;
              accountAccess = true;
              rolePerm = true;
              sysHealth = true;
            } else {
              if (args['p_security_incident_updates'] is bool) {
                secIncidents = args['p_security_incident_updates'] as bool;
              }
              if (args['p_account_access_changes'] is bool) {
                accountAccess = args['p_account_access_changes'] as bool;
              }
              if (args['p_role_permission_changes'] is bool) {
                rolePerm = args['p_role_permission_changes'] as bool;
              }
              if (args['p_system_health_alerts'] is bool) {
                sysHealth = args['p_system_health_alerts'] as bool;
              }
            }
            data = overviewPayload();
          default:
            throw StateError('Unexpected request ${request.url.path}');
        }
        return http.Response(
          jsonEncode(data),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );

    await Supabase.instance.client.auth.signInWithPassword(
      email: 'r.mendoza@kaisa.gov.ph',
      password: 'mock-password',
    );
  });

  tearDownAll(() async => Supabase.instance.dispose());

  setUp(() {
    fullName = 'R. Mendoza';
    secIncidents = true;
    accountAccess = true;
    rolePerm = true;
    sysHealth = true;
    recoverCalls = 0;
  });

  test('recovery uses the Systems endpoint', () async {
    await requestSystemsRecovery(Supabase.instance.client, 'r.mendoza@kaisa.gov.ph');
    expect(recoverCalls, 1);
  });

  testWidgets(
    'renders Systems Settings Stitch layout, Edit Profile modal, password recovery, preference persistence, and Restore Defaults modal',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final router = GoRouter(
        initialLocation: '/lgu-admin/it/system-settings',
        routes: [
          GoRoute(
            path: '/lgu-admin/it/system-settings',
            builder: (_, _) => Scaffold(body: SystemSettingsPage(service: _TestSettingsService())),
          ),
          GoRoute(
            path: '/lgu-admin/it/security-logs',
            builder: (_, _) =>
                const Scaffold(body: Text('Security Logs Destination')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.text('Systems Administration Settings'), findsOneWidget);
      expect(find.text('R. Mendoza'), findsOneWidget);
      expect(find.text('r.mendoza@kaisa.gov.ph'), findsOneWidget);
      expect(find.text('usr-1001a9c0-4f82-4e11'), findsOneWidget);
      expect(find.text('Systems Administrator'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('January 5, 2026'), findsOneWidget);
      expect(find.text('December 18, 2026 7:30 PM'), findsOneWidget);

      // Edit Administrator Profile Modal
      await tester.tap(find.text('Edit Profile'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Administrator Profile'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Ramon Mendoza');
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(find.text('Ramon Mendoza'), findsOneWidget);

      // Password recovery
      await tester.ensureVisible(find.text('Send Password Reset Email'));
      await tester.tap(find.text('Send Password Reset Email'));
      await tester.pumpAndSettle();
      expect(recoverCalls, 0);

      expect(
        find.text(
          'Password reset instructions have been queued for r.mendoza@kaisa.gov.ph.',
        ),
        findsOneWidget,
      );

      // Toggle preference -> saved to DB
      await tester.tap(
        find.byKey(const ValueKey('sys-pref-security_incident_updates')),
      );
      await tester.pumpAndSettle();
      expect(secIncidents, isFalse);

      // Restore Default Preferences Confirmation Modal
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore Defaults'));
      await tester.pumpAndSettle();
      expect(find.text('Restore Default Preferences?'), findsOneWidget);
      await tester.tap(find.text('Confirm Restore Defaults'));
      await tester.pumpAndSettle();
      expect(secIncidents, isTrue);

      // Navigation link to security logs
      await tester.ensureVisible(find.text('View recorded account activity'));
      await tester.tap(find.text('View recorded account activity'));
      await tester.pumpAndSettle();
      expect(find.text('Security Logs Destination'), findsOneWidget);
      // The SDK keeps an idle socket briefly after the route unsubscribes.
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

class _TestSettingsService extends SystemsSettingsService {
  @override
  Future<SystemsAdminSettingsOverview> requestPasswordReset(String email) async {
    expect(email, 'r.mendoza@kaisa.gov.ph');
    return loadOverview();
  }
}

class _TestPkceStorage extends GotrueAsyncStorage {
  final _values = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _values[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _values[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _values.remove(key);
  }
}
