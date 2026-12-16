import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Compatibility page for older references. Publishing is reserved for the LGU.
class KaisaOrgAnnouncementsPage extends StatelessWidget {
  const KaisaOrgAnnouncementsPage({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Official announcements are published by the LGU.'),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => context.go(
              GoRouterState.of(context).uri
                  .replace(path: '/organization-admin/events')
                  .toString(),
            ),
            icon: const Icon(Icons.event_outlined),
            label: const Text('Open Events Management'),
          ),
        ],
      ),
    ),
  );
}
