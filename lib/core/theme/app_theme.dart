import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_colors.dart';

/// Shared theme tuned to Google Stitch's Civic Dignity system.
class AppTheme {
  AppTheme._();

  static const headingFont = 'Outfit';
  static const controlFont = 'Plus Jakarta Sans';
  static const bodyFont = 'Inter';

  static TextTheme applyTypography(TextTheme source) {
    // Keep the civic type hierarchy while using a denser reading scale across
    // desktop and mobile. TextTheme.apply cannot scale styles whose font size
    // is null, so scale only styles with an explicit size.
    final base = source.apply(fontFamily: bodyFont);
    TextStyle? compact(TextStyle? style) => style?.fontSize == null
        ? style
        : style!.copyWith(fontSize: style.fontSize! * .9);
    final body = base.copyWith(
      displayLarge: compact(base.displayLarge),
      displayMedium: compact(base.displayMedium),
      displaySmall: compact(base.displaySmall),
      headlineLarge: compact(base.headlineLarge),
      headlineMedium: compact(base.headlineMedium),
      headlineSmall: compact(base.headlineSmall),
      titleLarge: compact(base.titleLarge),
      titleMedium: compact(base.titleMedium),
      titleSmall: compact(base.titleSmall),
      bodyLarge: compact(base.bodyLarge),
      bodyMedium: compact(base.bodyMedium),
      bodySmall: compact(base.bodySmall),
      labelLarge: compact(base.labelLarge),
      labelMedium: compact(base.labelMedium),
      labelSmall: compact(base.labelSmall),
    );
    TextStyle? heading(TextStyle? style, FontWeight weight) =>
        style?.copyWith(fontFamily: headingFont, fontWeight: weight);
    TextStyle? label(TextStyle? style, FontWeight weight) =>
        style?.copyWith(fontFamily: controlFont, fontWeight: weight);
    return body.copyWith(
      displayLarge: heading(body.displayLarge, FontWeight.w700),
      displayMedium: heading(body.displayMedium, FontWeight.w700),
      displaySmall: heading(body.displaySmall, FontWeight.w700),
      headlineLarge: heading(body.headlineLarge, FontWeight.w700),
      headlineMedium: heading(body.headlineMedium, FontWeight.w700),
      headlineSmall: heading(body.headlineSmall, FontWeight.w600),
      titleLarge: heading(body.titleLarge, FontWeight.w700),
      titleMedium: body.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      titleSmall: body.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      labelLarge: label(body.labelLarge, FontWeight.w600),
      labelMedium: label(body.labelMedium, FontWeight.w500),
      labelSmall: label(body.labelSmall, FontWeight.w500),
    );
  }

  static ThemeData get lightTheme => _build(Brightness.light);
  static ThemeData get darkTheme => _build(Brightness.dark);

  static ThemeData forResidentAndOrganization(ThemeData theme) {
    if (theme.brightness == Brightness.light) return theme;

    final colors = theme.colorScheme;
    return theme.copyWith(
      colorScheme: colors.copyWith(
        error: colors.onErrorContainer,
        onError: colors.errorContainer,
      ),
      inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        errorBorder: theme.inputDecorationTheme.errorBorder?.copyWith(
          borderSide: BorderSide(color: colors.onErrorContainer),
        ),
      ),
      navigationBarTheme: theme.navigationBarTheme.copyWith(
        indicatorColor: colors.primaryContainer,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? colors.onPrimaryContainer
                : colors.onSurfaceVariant,
          ),
        ),
      ),
      chipTheme: theme.chipTheme.copyWith(
        selectedColor: colors.primaryContainer,
        secondaryLabelStyle: theme.chipTheme.secondaryLabelStyle?.copyWith(
          color: colors.onPrimaryContainer,
        ),
      ),
    );
  }

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final surface = isDark ? const Color(0xFF16241C) : AppColors.surface;
    final background = isDark ? const Color(0xFF101C15) : AppColors.background;
    final ink = isDark ? const Color(0xFFF1F5F2) : AppColors.textPrimary;
    final sub = isDark ? const Color(0xFFB1C5B9) : AppColors.textSecondary;
    final outline = isDark ? const Color(0xFF385444) : AppColors.border;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.forest,
          brightness: brightness,
        ).copyWith(
          primary: isDark ? const Color(0xFF95D4AD) : AppColors.forest,
          onPrimary: isDark ? AppColors.deepForest : Colors.white,
          secondary: AppColors.yellow,
          onSecondary: AppColors.deepForest,
          surface: surface,
          onSurface: ink,
          outline: outline,
          outlineVariant: outline,
          error: AppColors.error,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      visualDensity: VisualDensity.compact,
    );
    final typography = applyTypography(base.textTheme);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      textTheme: typography,
      primaryTextTheme: applyTypography(base.primaryTextTheme),
      iconTheme: IconThemeData(color: scheme.onSurface),
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        foregroundColor: ink,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        titleTextStyle: TextStyle(
          fontFamily: headingFont,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: ink,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: surface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: outline),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          textStyle: const TextStyle(
            fontFamily: controlFont,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          elevation: 0,
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
          side: BorderSide(color: scheme.primary, width: 1.2),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          textStyle: const TextStyle(
            fontFamily: controlFont,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 13,
          vertical: 10,
        ),
        hintStyle: TextStyle(fontFamily: bodyFont, color: sub, fontSize: 12),
        labelStyle: TextStyle(
          fontFamily: controlFont,
          color: sub,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
        floatingLabelStyle: const TextStyle(
          fontFamily: controlFont,
          fontWeight: FontWeight.w500,
        ),
        prefixIconColor: sub,
        suffixIconColor: sub,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide(color: outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide(color: outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide(color: scheme.primary, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: const BorderSide(color: AppColors.error),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        height: 58,
        elevation: 0,
        indicatorColor: AppColors.mint,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: controlFont,
            fontSize: 10,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected) ? scheme.primary : sub,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surface,
        selectedColor: AppColors.mint,
        labelStyle: TextStyle(
          fontFamily: controlFont,
          color: ink,
          fontWeight: FontWeight.w500,
          fontSize: 11,
        ),
        secondaryLabelStyle: const TextStyle(
          fontFamily: controlFont,
          color: AppColors.forest,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: BorderSide(color: outline),
        ),
      ),
      dataTableTheme: DataTableThemeData(
        headingTextStyle: TextStyle(
          fontFamily: controlFont,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
        dataTextStyle: TextStyle(
          fontFamily: bodyFont,
          fontSize: 11,
          color: ink,
        ),
        headingRowHeight: 36,
        dataRowMinHeight: 34,
        dataRowMaxHeight: 42,
        horizontalMargin: 12,
        columnSpacing: 18,
      ),
      navigationRailTheme: NavigationRailThemeData(
        selectedLabelTextStyle: typography.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        unselectedLabelTextStyle: typography.labelMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelStyle: typography.titleSmall?.copyWith(
          fontFamily: controlFont,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: typography.titleSmall?.copyWith(
          fontFamily: controlFont,
          fontWeight: FontWeight.w500,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        ),
      ),
      dividerTheme: DividerThemeData(color: outline, thickness: 1),
    );
  }
}
