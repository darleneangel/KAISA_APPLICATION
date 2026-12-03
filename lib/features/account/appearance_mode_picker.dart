import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

class AppearanceModePicker extends StatelessWidget {
  const AppearanceModePicker({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  final ThemeMode selected;
  final ValueChanged<ThemeMode>? onSelected;

  @override
  Widget build(BuildContext context) {
    final light = AppTheme.lightTheme;
    final dark = AppTheme.darkTheme;
    final systemBrightness = MediaQuery.platformBrightnessOf(context);
    const gap = 12.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 630 ? 3 : 1;
        final width = (constraints.maxWidth - (columns - 1) * gap) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (mode, label, previewTheme) in [
              (ThemeMode.light, 'Light', light),
              (ThemeMode.dark, 'Dark', dark),
              (
                ThemeMode.system,
                'System Default',
                systemBrightness == Brightness.dark ? dark : light,
              ),
            ])
              SizedBox(
                width: width,
                child: _AppearanceOption(
                  label: label,
                  theme: previewTheme,
                  secondaryTheme: mode == ThemeMode.system
                      ? (systemBrightness == Brightness.dark ? light : dark)
                      : null,
                  selected: selected == mode,
                  onTap: onSelected == null
                      ? null
                      : () {
                          if (selected != mode) onSelected!(mode);
                        },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AppearanceOption extends StatelessWidget {
  const _AppearanceOption({
    required this.label,
    required this.theme,
    required this.secondaryTheme,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final ThemeData theme;
  final ThemeData? secondaryTheme;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final surroundingTheme = Theme.of(context);
    final colors = surroundingTheme.colorScheme;

    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      height: 88,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _PortalPreview(theme: theme)),
                          if (secondaryTheme case final otherTheme?) ...[
                            VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: colors.outlineVariant,
                            ),
                            Expanded(child: _PortalPreview(theme: otherTheme)),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                Row(
                  spacing: 8,
                  children: [
                    ExcludeSemantics(
                      child: Icon(
                        selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        color: selected
                            ? colors.primary
                            : colors.onSurfaceVariant,
                        size: 20,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        label,
                        style: surroundingTheme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PortalPreview extends StatelessWidget {
  const _PortalPreview({required this.theme});

  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final colors = theme.colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: colors.surface,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(5, 8, 5, 0),
                  child: Column(
                    spacing: 7,
                    children: [
                      Icon(
                        Icons.account_balance_outlined,
                        size: 12,
                        color: colors.primary,
                      ),
                      _PreviewBlock(
                        width: 12,
                        height: 4,
                        color: colors.primary,
                      ),
                      _PreviewBlock(
                        width: 12,
                        height: 4,
                        color: colors.outlineVariant,
                      ),
                      _PreviewBlock(
                        width: 12,
                        height: 4,
                        color: colors.outlineVariant,
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      _PreviewBlock(
                        width: 35,
                        height: 5,
                        color: colors.onSurface,
                      ),
                      const SizedBox(height: 1),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: colors.outlineVariant),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              _PreviewBlock(
                                width: 27,
                                height: 3,
                                color: colors.onSurfaceVariant,
                              ),
                              _PreviewBlock(
                                width: 40,
                                height: 3,
                                color: colors.outlineVariant,
                              ),
                              const Spacer(),
                              _PreviewBlock(
                                width: 19,
                                height: 7,
                                color: colors.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewBlock extends StatelessWidget {
  const _PreviewBlock({
    required this.width,
    required this.height,
    required this.color,
  });

  final double width;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(3),
    ),
  );
}
