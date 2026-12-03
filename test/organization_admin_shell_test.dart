import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/features/organization_admin/invitations/kaisa_org_admin_gate.dart';
import 'package:kaisa_application/features/organization_admin/widgets/kaisa_org_admin_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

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

  testWidgets('staff navigation only shows granted modules', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    final router = GoRouter(
      initialLocation: '/organization-admin/events?organizationId=org-1',
      routes: [
        ShellRoute(
          builder: (context, state, child) => KaisaOrgAdminAccessScope(
            organizationId: 'org-1',
            isAdmin: false,
            permissions: const {'events.view'},
            child: KaisaOrgAdminShell(child: child),
          ),
          routes: [
            GoRoute(
              path: '/organization-admin/events',
              builder: (context, state) =>
                  const Scaffold(body: Text('Events content')),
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
    expect(find.text('Attendance Management'), findsNothing);
    expect(find.text('Reports & Exports'), findsNothing);
    expect(find.text('Organization Profile'), findsNothing);
    expect(find.text('Events content'), findsOneWidget);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  });
}
