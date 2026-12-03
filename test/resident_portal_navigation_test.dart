import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/core/theme/kaisa_theme_controller.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_resident_navbar.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('Appearance restores Light, Dark and System selections', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final theme = KaisaThemeController.instance;
    for (final mode in ThemeMode.values) {
      await theme.change(mode);
      expect(theme.mode.value, mode);
      theme.mode.value = mode == ThemeMode.light
          ? ThemeMode.dark
          : ThemeMode.light;
      await theme.restore();
      expect(theme.mode.value, mode);
    }
  });

  for (final size in [const Size(320, 600), const Size(1280, 800)]) {
    testWidgets('Resident navigation and account settings at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final mobile = size.width < 768;
      final router = GoRouter(
        initialLocation: '/resident/events',
        routes: [
          ShellRoute(
            builder: (context, state, page) => Scaffold(
              bottomNavigationBar: mobile
                  ? KaisaMobileNavbar(currentPath: state.uri.path)
                  : null,
              body: Row(
                children: [
                  if (!mobile)
                    KaisaResidentNavbar(
                      currentPath: state.uri.path,
                      compact: false,
                      onToggle: () {},
                    ),
                  Expanded(child: page),
                ],
              ),
            ),
            routes: [
              GoRoute(
                path: '/resident/events',
                builder: (_, _) => const Text('Events route'),
              ),
              GoRoute(
                path: '/resident/settings',
                builder: (_, _) => const Text('Settings route'),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('Events route'), findsOneWidget);
      expect(find.text('Events'), findsNothing);
      expect(find.text('Feed'), findsOneWidget);
      if (mobile) {
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        expect(find.text('My Events'), findsOneWidget);
        expect(find.text('My Organizations'), findsOneWidget);
        expect(find.text('Notifications'), findsOneWidget);
      }
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Settings route'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
