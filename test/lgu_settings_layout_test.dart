import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kaisa_application/core/theme/kaisa_theme_controller.dart';
import 'package:kaisa_application/features/lgu_admin/shared/lgu_settings_layout.dart';

void main() {
  testWidgets('Maintenance is present only when the role supplies it', (
    tester,
  ) async {
    Future<void> pump({Widget? maintenance}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LguSettingsLayout(
            general: const Text('Profile'),
            security: const Text('Security controls'),
            notifications: const Text('Role preferences'),
            maintenance: maintenance,
          ),
        ),
      ),
    );

    await pump();
    expect(find.text('Maintenance'), findsNothing);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    await tester.tap(find.text('Notifications'));
    await tester.pumpAndSettle();
    expect(find.text('Role preferences'), findsOneWidget);

    await pump(maintenance: const Text('Maintenance preview'));
    await tester.ensureVisible(find.text('Maintenance'));
    await tester.tap(find.text('Maintenance'));
    await tester.pumpAndSettle();
    expect(find.text('Maintenance preview'), findsOneWidget);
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
