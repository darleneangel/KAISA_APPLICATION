import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/organization/kaisa_organization_access.dart';
import 'kaisa_org_admin_gate.dart';

class KaisaOfficerWorkspacePage extends StatelessWidget {
  const KaisaOfficerWorkspacePage({super.key});

  @override
  Widget build(BuildContext context) {
    final access = KaisaOrgAdminAccessScope.maybeOf(context)!;
    final entry = GoRouterState.of(context).uri;
    final destination = access.isAdmin
        ? KaisaOrgStaffRoutes.dashboard
        : KaisaOrgStaffRoutes.modules.entries
              .where((module) => access.permissions.contains(module.value))
              .map((module) => '/organization-admin/${module.key}')
              .firstOrNull;
    if (destination != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted || GoRouterState.of(context).uri != entry) return;
        context.go(
          KaisaOrgStaffRoutes.forOrganization(
            destination,
            access.organizationId,
          ).toString(),
        );
      });
      return const Center(child: CircularProgressIndicator());
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'No modules assigned',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Ask your organization administrator to grant workspace permissions.',
              textAlign: TextAlign.center,
            ),
            TextButton(
              onPressed: () => context.go('/resident/home'),
              child: const Text('Back to Resident Portal'),
            ),
          ],
        ),
      ),
    );
  }
}
