import 'package:flutter/material.dart';

const profileGreen = Color(0xFF00492C);
const profileGold = Color(0xFFFDBC19);
const profileBackdrop = Color(0xFFF9F9FF);

Color profileLow(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Theme.of(context).colorScheme.surfaceContainerHigh
    : const Color(0xFFF0F3FF);

Color profileBorder(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Theme.of(context).colorScheme.outlineVariant
    : const Color(0xFFD3DAEA);

Color profileMuted(BuildContext context) =>
    Theme.of(context).colorScheme.onSurfaceVariant;

Color profileAccent(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Theme.of(context).colorScheme.primary
    : profileGreen;

class ResidentProfilePanel extends StatelessWidget {
  const ResidentProfilePanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.accent,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? accent;

  @override
  Widget build(BuildContext context) => Container(
    padding: padding,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Theme.of(context).brightness == Brightness.dark
          ? Theme.of(context).colorScheme.surfaceContainerLow
          : Colors.white,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: profileBorder(context)),
    ),
    foregroundDecoration: accent == null
        ? null
        : BoxDecoration(
            border: Border(left: BorderSide(width: 3, color: accent!)),
            borderRadius: BorderRadius.circular(10),
          ),
    child: child,
  );
}

class ResidentProfileColumns extends StatelessWidget {
  const ResidentProfileColumns({
    super.key,
    required this.primary,
    required this.secondary,
    this.breakpoint = 680,
  });

  final Widget primary;
  final Widget secondary;
  final double breakpoint;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < breakpoint
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 18,
            children: [primary, secondary],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 18,
            children: [
              Expanded(flex: 7, child: primary),
              Expanded(flex: 5, child: secondary),
            ],
          ),
  );
}

class ResidentProfileGrid extends StatelessWidget {
  const ResidentProfileGrid({
    super.key,
    required this.children,
    required this.maxColumns,
    required this.minimumWidth,
  });

  final List<Widget> children;
  final int maxColumns;
  final double minimumWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 16.0;
      final columns = ((constraints.maxWidth + gap) / (minimumWidth + gap))
          .floor()
          .clamp(1, maxColumns);
      final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class ResidentProfileIntro extends StatelessWidget {
  const ResidentProfileIntro({
    super.key,
    required this.title,
    required this.description,
    this.action,
  });

  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final copy = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 7,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontFamily: 'Plus Jakarta Sans',
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(description, style: TextStyle(color: profileMuted(context))),
        ],
      );
      final button = action;
      if (button == null) return copy;
      if (constraints.maxWidth < 690) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [copy, button],
        );
      }
      return Row(
        spacing: 20,
        children: [
          Expanded(child: copy),
          button,
        ],
      );
    },
  );
}

class ResidentProfileBadge extends StatelessWidget {
  const ResidentProfileBadge(this.label, {super.key, this.gold = false});

  final String label;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (background, foreground) = gold
        ? dark
              ? (const Color(0xFF5E430A), const Color(0xFFFFDF90))
              : (const Color(0xFFFFEBC1), const Color(0xFF654800))
        : dark
        ? (const Color(0xFF164B37), const Color(0xFFB5F3D3))
        : (const Color(0xFFDCFCE7), profileGreen);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class ResidentProfileMetric extends StatelessWidget {
  const ResidentProfileMetric(
    this.label,
    this.value,
    this.icon, {
    super.key,
    this.gold = false,
  });

  final String label;
  final String value;
  final IconData icon;
  final bool gold;

  @override
  Widget build(BuildContext context) => ResidentProfilePanel(
    accent: gold ? profileGold : profileAccent(context),
    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 16),
    child: Row(
      spacing: 8,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(
                label.toUpperCase(),
                style: TextStyle(
                  color: profileMuted(context),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                value,
                style: TextStyle(
                  color: profileAccent(context),
                  fontFamily: 'Outfit',
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: gold ? profileGold : profileLow(context),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(
              icon,
              size: 20,
              color: gold ? const Color(0xFF352700) : profileAccent(context),
            ),
          ),
        ),
      ],
    ),
  );
}
