import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kaisa_application/core/theme/kaisa_theme_controller.dart';
import 'package:kaisa_application/features/lgu_admin/shared/lgu_settings_layout.dart';

void main() {
  testWidgets('settings share one scroll view at desktop and compact widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    Future<void> pump(ThemeData theme) => tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: const LguSettingsLayout(
            eyebrow: 'KAISA / SETTINGS',
            title: 'Settings',
            description: 'Manage your administrator account.',
            sections: [
              SizedBox(height: 200, child: Text('Profile')),
              SizedBox(height: 200, child: Text('Security controls')),
              SizedBox(height: 200, child: Text('Role preferences')),
              Align(
                alignment: Alignment.topLeft,
                child: Text('Responsibilities'),
              ),
            ],
          ),
        ),
      ),
    );

    final layout = find.byType(LguSettingsLayout);
    final background = find
        .descendant(of: layout, matching: find.byType(ColoredBox))
        .first;
    final card = find.descendant(of: layout, matching: find.byType(Material));
    final scrollView = find.byType(SingleChildScrollView);
    await pump(ThemeData.light());
    expect(
      tester.widget<ColoredBox>(background).color,
      const Color(0xFFF8FAF4),
    );
    expect(tester.getSize(card).width, 1280);
    expect(
      tester.widget<SingleChildScrollView>(scrollView).padding,
      const EdgeInsets.all(24),
    );
    expect(find.byType(Divider), findsNWidgets(3));
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Profile'), findsOneWidget);

    tester.view.physicalSize = const Size(360, 480);
    final dark = ThemeData.dark();
    await pump(dark);
    await tester.pumpAndSettle();
    expect(
      tester.widget<ColoredBox>(background).color,
      dark.colorScheme.surface,
    );
    expect(tester.getSize(card).width, 328);
    expect(
      tester.widget<SingleChildScrollView>(scrollView).padding,
      const EdgeInsets.all(16),
    );
    expect(find.text('Responsibilities').hitTestable(), findsNothing);
    await tester.drag(scrollView, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Responsibilities').hitTestable(), findsOneWidget);
  });

  test('Theme controller restores each supported appearance choice', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = KaisaThemeController.instance;
    await controller.restore();
    for (final mode in ThemeMode.values) {
      await controller.change(mode);
      controller.mode.value = mode == ThemeMode.light
          ? ThemeMode.dark
          : ThemeMode.light;
      await controller.restore();
      expect(controller.mode.value, mode);
    }
    await controller.change(ThemeMode.system);
  });
}
