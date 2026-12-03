import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/features/organization_admin/widgets/kaisa_org_admin_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets(
    'admin shell adapts to screen widths and keeps navigation routes',
    (tester) async {
      final router = GoRouter(
        initialLocation: '/organization-admin/dashboard?organizationId=org-1',
        routes: [
          GoRoute(
            path: '/organization-admin/:page',
            builder: (context, state) {
              if (state.pathParameters['page'] == 'dashboard') {
                return const KaisaOrgAdminShell(
                  child: Center(child: Text('Dashboard content')),
                );
              }
              return Scaffold(body: Text(state.uri.toString()));
            },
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
      await tester.ensureVisible(find.text('Events Management'));
      await tester.tap(find.text('Events Management'));
      await tester.pumpAndSettle();

      expect(
        find.text('/organization-admin/events?organizationId=org-1'),
        findsOneWidget,
      );
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
    },
  );
}
