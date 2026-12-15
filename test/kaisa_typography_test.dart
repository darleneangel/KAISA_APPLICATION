import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kaisa_application/core/theme/app_theme.dart';
import 'package:kaisa_application/features/resident/widgets/kaisa_resident_design.dart';

void expectFontRoles(TextTheme theme) {
  expect(theme.displayLarge?.fontFamily, 'Outfit');
  expect(theme.headlineMedium?.fontFamily, 'Outfit');
  expect(theme.titleLarge?.fontFamily, 'Outfit');
  expect(theme.labelMedium?.fontFamily, 'Plus Jakarta Sans');
  expect(theme.bodyMedium?.fontFamily, 'Inter');
  expect(theme.titleSmall?.fontFamily, 'Inter');
  expect(theme.titleSmall?.fontWeight, FontWeight.w600);
}

void main() {
  test('light and dark themes use the same font roles', () {
    for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
      expectFontRoles(theme.textTheme);
      expectFontRoles(theme.primaryTextTheme);
      expect(theme.appBarTheme.titleTextStyle?.fontFamily, 'Outfit');
      expect(
        theme.inputDecorationTheme.labelStyle?.fontFamily,
        'Plus Jakarta Sans',
      );
      expect(theme.inputDecorationTheme.hintStyle?.fontFamily, 'Inter');
      expect(
        theme.filledButtonTheme.style?.textStyle?.resolve({})?.fontFamily,
        'Plus Jakarta Sans',
      );
      expect(
        theme.navigationBarTheme.labelTextStyle?.resolve({
          WidgetState.selected,
        })?.fontFamily,
        'Plus Jakarta Sans',
      );
      expect(theme.tabBarTheme.labelStyle?.fontFamily, 'Plus Jakarta Sans');
    }
  });

  testWidgets(
    'portal overrides preserve the font roles and local typography dimensions',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) {
              final text = KaisaTypography.homeTheme(context).textTheme;
              expectFontRoles(text);
              expect(text.headlineMedium?.fontSize, 24);
              expect(text.bodyMedium?.height, 1.5);
              expectFontRoles(KaisaTypography.theme(context).textTheme);
              return const SizedBox();
            },
          ),
        ),
      );
      const original = TextStyle(
        fontSize: 28,
        height: 1.1,
        color: Colors.green,
        fontWeight: FontWeight.w800,
      );
      final metric = KaisaTypography.metric(original);
      expect(metric.fontFamily, 'Outfit');
      expect(metric.fontWeight, FontWeight.w700);
      expect(metric.fontSize, original.fontSize);
      expect(metric.height, original.height);
      expect(metric.color, original.color);
      expect(KaisaTypography.data(original).fontFamily, 'Inter');
    },
  );
}
