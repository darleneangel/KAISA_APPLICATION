import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/organization/kaisa_organization_access.dart';

class KaisaOrgAdminAccessScope extends InheritedWidget {
  const KaisaOrgAdminAccessScope({
    super.key,
    required this.organizationId,
    required this.isAdmin,
    required this.permissions,
    required super.child,
  });

  final String organizationId;
  final bool isAdmin;
  final Set<String> permissions;

  static KaisaOrgAdminAccessScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KaisaOrgAdminAccessScope>();

  @override
  bool updateShouldNotify(KaisaOrgAdminAccessScope oldWidget) =>
      organizationId != oldWidget.organizationId ||
      isAdmin != oldWidget.isAdmin ||
      permissions.length != oldWidget.permissions.length ||
      !permissions.containsAll(oldWidget.permissions);
}

class KaisaOrgAdminGate extends StatefulWidget {
  const KaisaOrgAdminGate({super.key, required this.child});
  final Widget child;

  @override
  State<KaisaOrgAdminGate> createState() => _KaisaOrgAdminGateState();
}

class _KaisaOrgAdminGateState extends State<KaisaOrgAdminGate> {
  late Future<KaisaOrgStaffAccessContext?> access;
  String? _organizationId;
  String? _path;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uri = GoRouterState.of(context).uri;
    final organizationId = uri.queryParameters['organizationId'];
    if (_started && organizationId == _organizationId && uri.path == _path) {
      return;
    }
    _started = true;
    _organizationId = organizationId;
    _path = uri.path;
    access = _check(organizationId, uri.path);
  }

  List<String> _requiredPermissions(String path) => switch (path) {
    '/organization-admin/events' => [KaisaOrgPermissionKeys.eventsView],
    '/organization-admin/attendance' => [KaisaOrgPermissionKeys.attendanceScan],
    '/organization-admin/reports' => [KaisaOrgPermissionKeys.reportsView],
    '/organization-admin/profile' || '/organization-admin/settings' => [
      KaisaOrgPermissionKeys.organizationEditProfile,
    ],
    _ => const [],
  };

  Future<KaisaOrgStaffAccessContext?> _check(
    String? organizationId,
    String path,
  ) async {
    if (Supabase.instance.client.auth.currentUser == null ||
        organizationId == null ||
        organizationId.isEmpty) {
      return null;
    }
    return KaisaOrganizationAccess.instance.staffAccessContext(
      organizationId: organizationId,
      requiredPermissions: _requiredPermissions(path),
    );
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<KaisaOrgStaffAccessContext?>(
    future: access,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      if (snapshot.hasError) {
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Unable to validate organization access: ${snapshot.error}',
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: () => setState(
                      () => access = _check(_organizationId, _path ?? ''),
                    ),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      final current = snapshot.data;
      if (current == null || !current.canAccess) {
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Organization Admin access required.'),
                TextButton(
                  onPressed: () => context.go('/resident/home'),
                  child: const Text('Back to Resident Portal'),
                ),
              ],
            ),
          ),
        );
      }

      return KaisaOrgAdminAccessScope(
        organizationId: _organizationId!,
        isAdmin: current.isAdmin,
        permissions: current.permissions,
        child: widget.child,
      );
    },
  );
}
