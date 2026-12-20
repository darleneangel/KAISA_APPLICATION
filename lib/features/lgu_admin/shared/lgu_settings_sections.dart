import 'package:flutter/material.dart';

ColorScheme lguSettingsColors(BuildContext context) {
  final colors = Theme.of(context).colorScheme;
  return colors.brightness == Brightness.dark
      ? colors
      : colors.copyWith(
          surface: const Color(0xFFF8FAF4),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: const Color(0xFFF2F4EF),
          onSurface: const Color(0xFF191C19),
          onSurfaceVariant: const Color(0xFF414941),
          outlineVariant: const Color(0xFFD5DBD4),
          primary: const Color(0xFF003418),
        );
}

ButtonStyle lguSettingsButtonStyle(BuildContext context) {
  final colors = lguSettingsColors(context);
  return OutlinedButton.styleFrom(
    backgroundColor: colors.surfaceContainerLowest,
    foregroundColor: colors.onSurface,
    side: BorderSide(color: colors.outlineVariant),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  );
}

class LguSettingsSection extends StatelessWidget {
  const LguSettingsSection({
    super.key,
    required this.title,
    required this.description,
    required this.child,
    this.action,
    this.spacing = 16,
  });

  final String title;
  final String description;
  final Widget child;
  final Widget? action;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    final colors = lguSettingsColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 10,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: 'Outfit',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            ?action,
          ],
        ),
        SizedBox(height: spacing),
        child,
      ],
    );
  }
}

class LguSettingsDivider extends StatelessWidget {
  const LguSettingsDivider({super.key});

  @override
  Widget build(BuildContext context) =>
      Divider(height: 1, color: lguSettingsColors(context).outlineVariant);
}

class LguSettingsGrid extends StatelessWidget {
  const LguSettingsGrid({
    super.key,
    required this.children,
    this.spacing = 20,
    this.runSpacing = 16,
  });

  final List<Widget> children;
  final double spacing;
  final double runSpacing;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final columns = bounds.maxWidth >= 820
          ? 3
          : bounds.maxWidth >= 480
          ? 2
          : 1;
      final width = (bounds.maxWidth - spacing * (columns - 1)) / columns;
      return Wrap(
        spacing: spacing,
        runSpacing: runSpacing,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class LguSettingsInset extends StatelessWidget {
  const LguSettingsInset({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.filled = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final colors = lguSettingsColors(context);
    return Material(
      color: filled
          ? colors.surfaceContainerLow
          : colors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(filled ? 8 : 10),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class LguSettingsField extends StatelessWidget {
  const LguSettingsField({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = lguSettingsColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 6),
        DefaultTextStyle.merge(
          style: TextStyle(fontSize: 13, color: colors.onSurface),
          child: child,
        ),
      ],
    );
  }
}

class LguSettingsLabel extends StatelessWidget {
  const LguSettingsLabel({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = lguSettingsColors(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colors.onSurface,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

class LguSettingsActionRow extends StatelessWidget {
  const LguSettingsActionRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.action,
  });

  final String title;
  final String subtitle;
  final Widget action;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 10,
    children: [
      LguSettingsLabel(title: title, subtitle: subtitle),
      action,
    ],
  );
}

class LguSettingsPreference extends StatelessWidget {
  const LguSettingsPreference({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool? value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = lguSettingsColors(context);
    final label = LguSettingsLabel(title: title, subtitle: subtitle);
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);
    if (value == null) {
      return Padding(
        padding: padding,
        child: ListTile(contentPadding: EdgeInsets.zero, title: label),
      );
    }
    return CheckboxListTile(
      value: value,
      activeColor: colors.primary,
      checkColor: colors.onPrimary,
      controlAffinity: ListTileControlAffinity.trailing,
      contentPadding: padding,
      title: label,
      onChanged: onChanged == null ? null : (value) => onChanged!(value!),
    );
  }
}

class LguSettingsResponsibility extends StatelessWidget {
  const LguSettingsResponsibility({
    super.key,
    required this.title,
    required this.description,
    required this.icon,
    this.onTap,
  });

  final String title;
  final String description;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LguSettingsInset(
    padding: EdgeInsets.zero,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 18, color: lguSettingsColors(context).primary),
            const SizedBox(width: 10),
            Expanded(
              child: LguSettingsLabel(title: title, subtitle: description),
            ),
          ],
        ),
      ),
    ),
  );
}
