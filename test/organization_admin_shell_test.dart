import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/core/theme/kaisa_theme_controller.dart';
import 'package:kaisa_application/features/organization_admin/invitations/kaisa_officer_workspace_page.dart';
import 'package:kaisa_application/features/organization_admin/invitations/kaisa_org_admin_gate.dart';
import 'package:kaisa_application/features/organization_admin/widgets/kaisa_org_admin_shell.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_responsive_shell.dart';
import 'package:kaisa_application/shared/organization/kaisa_organization_access.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requestedPermissions = <List<String>>[];
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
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
        final Object response;
        if (request.url.path == '/auth/v1/token') {
          response = {
            'access_token': 'e30.$claims.test',
            'token_type': 'bearer',
            'refresh_token': 'test-refresh',
            'user': {'id': 'test-officer', 'aud': 'authenticated'},
          };
        } else if (const [
          '/rest/v1/resident_profiles',
          '/rest/v1/kaisa_notifications',
        ].contains(request.url.path)) {
          response = [];
        } else {
          expect(
            request.url.path,
            '/rest/v1/rpc/kaisa_org_staff_access_context',
          );
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          expect(params['p_organization_id'], 'org-1');
          final permissions = (params['p_required_permissions'] as List)
              .cast<String>();
          requestedPermissions.add(permissions);
          response = {
            'role': 'Officer',
            'is_admin': false,
            'can_access': permissions.contains(
              KaisaOrgPermissionKeys.eventsView,
            ),
            'permissions': [KaisaOrgPermissionKeys.eventsView],
          };
        }
        return http.Response(
          jsonEncode(response),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'officer@example.invalid',
      password: 'mock-password',
    );
  });
  tearDownAll(() async => Supabase.instance.dispose());

  testWidgets('appearance updates immediately and follows both portals', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 850);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    final controller = KaisaThemeController.instance;
    await controller.change(ThemeMode.light);
    addTearDown(() => controller.change(ThemeMode.system));
    final router = GoRouter(
      initialLocation: '/resident/home',
      routes: [
        ShellRoute(
          builder: (_, state, child) =>
              KaisaResponsiveShell(location: state.uri.path, child: child),
          routes: [
            GoRoute(
              path: '/resident/home',
              builder: (_, _) => const Text('Resident workspace'),
            ),
          ],
        ),
        ShellRoute(
          builder: (_, _, child) => KaisaOrgAdminShell(child: child),
          routes: [
            GoRoute(
              path: '/organization-admin/dashboard',
              builder: (_, _) => const Text('Organization workspace'),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder(
        valueListenable: controller.mode,
        builder: (_, mode, _) => MaterialApp.router(
          routerConfig: router,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: mode,
        ),
      ),
    );
    await tester.pumpAndSettle();

    ThemeData themeOf(String text) => Theme.of(tester.element(find.text(text)));
    expect(themeOf('Resident workspace').brightness, Brightness.light);

    final save = controller.change(ThemeMode.dark);
    expect(controller.mode.value, ThemeMode.dark);
    await save;
    await tester.pumpAndSettle();
    expect(themeOf('Resident workspace').brightness, Brightness.dark);

    router.go('/organization-admin/dashboard');
    await tester.pumpAndSettle();
    final organizationTheme = themeOf('Organization workspace');
    expect(organizationTheme.brightness, Brightness.dark);
    expect(
      organizationTheme.colorScheme.error,
      organizationTheme.colorScheme.onErrorContainer,
    );

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await controller.change(ThemeMode.system);
    await tester.pumpAndSettle();
    expect(themeOf('Organization workspace').brightness, Brightness.dark);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(themeOf('Organization workspace').brightness, Brightness.light);
    router.go('/resident/home');
    await tester.pumpAndSettle();
    expect(themeOf('Resident workspace').brightness, Brightness.light);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'admin shell adapts to screen widths and keeps navigation routes',
    (tester) async {
      var allowNavigation = true;
      final router = GoRouter(
        initialLocation: '/organization-admin/dashboard?organizationId=org-1',
        routes: [
          ShellRoute(
            builder: (context, state, child) => KaisaOrgAdminShell(
              child: child,
              onBeforeNavigate: () async => allowNavigation,
            ),
            routes: [
              GoRoute(
                path: '/organization-admin/dashboard',
                builder: (context, state) =>
                    const Center(child: Text('Dashboard content')),
              ),
              GoRoute(
                path: '/organization-admin/events',
                builder: (context, state) =>
                    Scaffold(body: Text(state.uri.toString())),
              ),
            ],
          ),
          GoRoute(
            path: '/organization-admin/ecertificate-studio',
            builder: (context, state) =>
                const Scaffold(body: Text('Certificate studio')),
          ),
        ],
      );
      addTearDown(router.dispose);

      for (final width in [390.0, 800.0, 1280.0]) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        await tester.pumpWidget(MaterialApp.router(routerConfig: router));
        await tester.pumpAndSettle();

        expect(find.text('Dashboard content'), findsOneWidget);
        expect(find.text('KAISA · Organization Administration'), findsNothing);
        expect(tester.takeException(), isNull);
      }

      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.text('Dashboard & Analytics'), findsOneWidget);
      expect(find.text('Members & Requests'), findsNothing);
      await tester.ensureVisible(find.text('PEOPLE MANAGEMENT'));
      await tester.tap(find.text('PEOPLE MANAGEMENT'));
      await tester.pumpAndSettle();
      expect(find.text('Members & Requests'), findsOneWidget);
      await tester.ensureVisible(find.text('COMMUNITY OPERATIONS'));
      await tester.tap(find.text('COMMUNITY OPERATIONS'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Events Management'));
      expect(find.text('Attendance'), findsOneWidget);
      expect(find.text('Attendance Management'), findsNothing);
      expect(find.text('Feed & Announcements'), findsNothing);
      allowNavigation = false;
      await tester.tap(find.text('Events Management'));
      await tester.pumpAndSettle();
      expect(find.text('Dashboard content'), findsOneWidget);
      allowNavigation = true;
      await tester.tap(find.text('Events Management'));
      await tester.pumpAndSettle();

      expect(
        find.text('/organization-admin/events?organizationId=org-1'),
        findsOneWidget,
      );
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.text('Dashboard & Analytics'), findsOneWidget);
      expect(find.text('Members & Requests'), findsOneWidget);
      expect(find.text('Events Management'), findsOneWidget);

      await tester.ensureVisible(find.text('E-Certificate Studio'));
      await tester.tap(find.text('E-Certificate Studio'));
      await tester.pumpAndSettle();
      expect(find.text('Certificate studio'), findsOneWidget);

      router.go('/organization-admin/dashboard?organizationId=org-1');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
      expect(find.text('Members & Requests'), findsOneWidget);
      expect(find.text('Events Management'), findsOneWidget);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
    },
  );

  testWidgets('switching to Officer opens the first granted module', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    const organization = KaisaManagedOrganization(
      id: 'org-1',
      name: 'Test organization',
      role: 'Officer',
    );
    final router = GoRouter(
      initialLocation: organization.workspaceUri.toString(),
      routes: [
        ShellRoute(
          builder: (context, state, child) => KaisaOrgAdminGate(
            reconcile: false,
            uri: state.uri,
            child: KaisaOrgAdminShell(child: child),
          ),
          routes: [
            GoRoute(
              path: KaisaOrgStaffRoutes.officer,
              builder: (_, _) => const KaisaOfficerWorkspacePage(),
            ),
            GoRoute(
              path: '/organization-admin/events',
              builder: (context, state) => Scaffold(
                body: Text(
                  'Events for ${state.uri.queryParameters['organizationId']}',
                ),
              ),
            ),
            GoRoute(
              path: '/organization-admin/dashboard',
              builder: (_, _) => const Text('Restricted dashboard'),
            ),
            GoRoute(
              path: '/organization-admin/reports',
              builder: (_, _) => const Text('Restricted reports'),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    expect(find.text('Events Management'), findsOneWidget);
    expect(find.text('Dashboard & Analytics'), findsNothing);
    expect(find.text('Members & Requests'), findsNothing);
    expect(find.text('Staff & Permissions'), findsNothing);
    expect(find.text('Attendance'), findsNothing);
    expect(find.text('E-Certificate Studio'), findsNothing);
    expect(find.text('Reports & Exports'), findsNothing);
    expect(find.text('Organization Profile'), findsNothing);
    expect(find.text('Events for org-1'), findsOneWidget);

    router.go('/organization-admin/reports?organizationId=org-1');
    await tester.pumpAndSettle();
    expect(find.text('Restricted reports'), findsNothing);
    expect(find.text('Open officer workspace'), findsOneWidget);

    router.go('/organization-admin/dashboard?organizationId=org-1');
    await tester.pumpAndSettle();
    expect(find.text('Restricted dashboard'), findsNothing);
    expect(find.text('Open officer workspace'), findsOneWidget);
    expect(requestedPermissions, [
      KaisaOrgStaffRoutes.modules.values.toList(),
      [KaisaOrgPermissionKeys.eventsView],
      [KaisaOrgPermissionKeys.reportsView],
      [],
    ]);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  });

  testWidgets(
    'officers without module grants can return to the resident portal',
    (tester) async {
      final router = GoRouter(
        initialLocation: '/organization-admin/officer?organizationId=org-1',
        routes: [
          GoRoute(
            path: KaisaOrgStaffRoutes.officer,
            builder: (_, _) => const Scaffold(
              body: KaisaOrgAdminAccessScope(
                organizationId: 'org-1',
                isAdmin: false,
                permissions: {},
                child: KaisaOfficerWorkspacePage(),
              ),
            ),
          ),
          GoRoute(
            path: '/resident/home',
            builder: (_, _) => const Scaffold(body: Text('Resident home')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      expect(find.text('No modules assigned'), findsOneWidget);
      await tester.tap(find.text('Back to Resident Portal'));
      await tester.pumpAndSettle();
      expect(find.text('Resident home'), findsOneWidget);
    },
  );
}
