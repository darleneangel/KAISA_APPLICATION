import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../resident/widgets/kaisa_resident_design.dart';
import '../widgets/kaisa_org_admin_page_style.dart';

class OrganizationAdminShell extends StatelessWidget {
  final Widget child;
  const OrganizationAdminShell({super.key, required this.child});

  static const destinations = [
    ('Dashboard', Icons.dashboard_rounded, '/organization-admin/dashboard'),
    ('Members', Icons.groups_rounded, '/organization-admin/members'),
    ('Events', Icons.event_rounded, '/organization-admin/events'),
    ('Attendance', Icons.fact_check_rounded, '/organization-admin/attendance'),
    (
      'Certificate Studio',
      Icons.workspace_premium_rounded,
      '/organization-admin/certificates',
    ),
    ('Reports', Icons.bar_chart_rounded, '/organization-admin/reports'),
    ('Settings', Icons.settings_rounded, '/organization-admin/settings'),
  ];

  Widget _navigation(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    final location = uri.path;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Padding(
          padding: EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'KAISA',
                style: TextStyle(
                  fontFamily: 'Outfit',
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 25,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'ORGANIZATION ADMIN',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const Divider(),
        const SizedBox(height: 8),
        for (final destination in destinations)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: ListTile(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              selected: location == destination.$3,
              selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
              leading: Icon(
                destination.$2,
                color: location == destination.$3
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              title: Text(
                destination.$1,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontWeight: location == destination.$3
                      ? FontWeight.w600
                      : FontWeight.w500,
                ),
              ),
              onTap: () => context.go(
                Uri(
                  path: destination.$3,
                  queryParameters: uri.queryParameters.isEmpty
                      ? null
                      : uri.queryParameters,
                ).toString(),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 900;
        return Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          appBar: AppBar(
            backgroundColor: Theme.of(context).colorScheme.surface,
            title: const Text('KAISA Organization Workspace'),
          ),
          drawer: desktop ? null : Drawer(child: _navigation(context)),
          body: Row(
            children: [
              if (desktop)
                SizedBox(
                  width: 260,
                  child: Material(
                    color: Theme.of(context).colorScheme.surface,
                    child: _navigation(context),
                  ),
                ),
              Expanded(child: child),
            ],
          ),
        );
      },
    );
  }
}

/// Explicit placeholder until the organization-scoped backend is available.
class OrganizationModulePlaceholder extends StatelessWidget {
  const OrganizationModulePlaceholder({
    super.key,
    required this.title,
    this.description = 'This module will be implemented next.',
    this.section = 'Organization',
  });
  final String title;
  final String description;
  final String section;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Theme(
      data: KaisaTypography.homeTheme(context),
      child: Material(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SingleChildScrollView(
          padding: EdgeInsets.all(
            KaisaResidentDesign.pagePadding(MediaQuery.sizeOf(context).width),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KaisaOrgAdminPageHeader(
                    section: section,
                    title: title,
                    subtitle: 'Organization-scoped workspace.',
                  ),
                  KaisaOrgAdminPageSurface(
                    padding: const EdgeInsets.all(24),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.construction_outlined,
                          size: 26,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Not connected yet',
                                style: KaisaTypography.heading(
                                  TextStyle(
                                    color: colors.onSurface,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                description,
                                style: KaisaTypography.body(
                                  TextStyle(
                                    color: colors.onSurfaceVariant,
                                    height: 1.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
