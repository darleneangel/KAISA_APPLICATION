import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:kaisa_application/core/theme/kaisa_theme_controller.dart';
import 'package:kaisa_application/features/account/appearance_mode_picker.dart';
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

  for (final size in [const Size(320, 600), const Size(850, 650)]) {
    testWidgets('Appearance previews fit and select an option at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final picked = <ThemeMode>[];
      var selected = ThemeMode.light;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(1.4),
              ),
              child: StatefulBuilder(
                builder: (context, setState) => SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: AppearanceModePicker(
                    selected: selected,
                    onSelected: (mode) {
                      picked.add(mode);
                      setState(() => selected = mode);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Light'), findsOneWidget);
      expect(find.text('Dark'), findsOneWidget);
      expect(find.text('System Default'), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
      for (final (label, mode) in [
        ('Dark', ThemeMode.dark),
        ('System Default', ThemeMode.system),
        ('Light', ThemeMode.light),
      ]) {
        final option = find.text(label);
        await tester.ensureVisible(option);
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(picked.last, mode);
        expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
