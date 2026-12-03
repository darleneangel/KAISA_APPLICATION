import 'package:flutter/material.dart';

import 'kaisa_resident_design.dart';

class ResidentCollectionPage extends StatelessWidget {
  const ResidentCollectionPage({
    super.key,
    required this.title,
    required this.description,
    required this.onRefresh,
    required this.children,
    this.actions = const [],
    this.maxWidth = KaisaResidentDesign.desktopWidth,
  });

  final String title, description;
  final Future<void> Function() onRefresh;
  final List<Widget> children, actions;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = KaisaTypography.homeTheme(context);
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: LayoutBuilder(
              builder: (context, bounds) {
                final theme = Theme.of(context);
                final padding = KaisaResidentDesign.pagePadding(
                  bounds.maxWidth,
                );
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(padding, 22, padding, 36),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(title, style: theme.textTheme.headlineLarge),
                            const SizedBox(height: 6),
                            Text(
                              description,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (actions.isNotEmpty) ...[
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: actions,
                              ),
                            ],
                            const SizedBox(height: 20),
                            ...children,
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class ResidentCollectionNotice extends StatelessWidget {
  const ResidentCollectionNotice({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return KaisaResidentCard(
      child: Column(
        spacing: 8,
        children: [
          Icon(icon, color: theme.colorScheme.primary, size: 28),
          Text(
            title,
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          if (message != null)
            Text(
              message!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (action != null) action!,
        ],
      ),
    );
  }
}
