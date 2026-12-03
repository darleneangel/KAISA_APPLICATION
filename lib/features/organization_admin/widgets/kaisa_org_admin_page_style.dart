import 'package:flutter/material.dart';

import '../../resident/widgets/kaisa_resident_design.dart';

class KaisaOrgAdminPageHeader extends StatelessWidget {
  const KaisaOrgAdminPageHeader({
    super.key,
    required this.section,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String section;
  final String title;
  final String subtitle;
  final Widget? trailing;

  Widget _title(BuildContext context, double width) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          section.toUpperCase(),
          style: KaisaTypography.body(
            TextStyle(
              color: colors.primary,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.1,
            ),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          title,
          style: KaisaTypography.heading(
            TextStyle(
              color: colors.onSurface,
              fontSize: width < 600 ? 27 : 32,
              fontWeight: FontWeight.w600,
              letterSpacing: -.5,
              height: 1.15,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          style: KaisaTypography.body(
            TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 14,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 22),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final content = _title(context, constraints.maxWidth);
        if (trailing == null) return content;
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [content, const SizedBox(height: 12), trailing!],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: content),
            const SizedBox(width: 16),
            trailing!,
          ],
        );
      },
    ),
  );
}

class KaisaOrgAdminPageSurface extends StatelessWidget {
  const KaisaOrgAdminPageSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(KaisaResidentDesign.cardPadding),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: KaisaResidentDesign.cardDecoration(context),
    child: child,
  );
}
