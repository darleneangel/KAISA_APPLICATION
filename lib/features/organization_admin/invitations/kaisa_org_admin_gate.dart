import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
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
  const KaisaOrgAdminGate({
    super.key,
    required this.uri,
    required this.child,
    this.reconcile = true,
  });
  final bool reconcile;
  final Uri uri;
  final Widget child;

  @override
  State<KaisaOrgAdminGate> createState() => _KaisaOrgAdminGateState();
}

class _KaisaOrgAdminGateState extends State<KaisaOrgAdminGate> {
  late Future<KaisaOrgStaffAccessContext?> _access;
  DatabaseReconciler? _reconciler;
  String? get _organizationId => widget.uri.queryParameters['organizationId'];
  String get _path => widget.uri.path;

  @override
  void initState() {
    super.initState();
    _access = _check();
    _subscribe();
  }

  void _subscribe() {
    _reconciler?.dispose();
    final client = Supabase.instance.client;
    final user = client.auth.currentUser?.id;
    if (!widget.reconcile || user == null || _organizationId == null) return;
    _reconciler = DatabaseReconciler(
      client: client,
      tables: {
        'kaisa_organization_memberships': PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'user_id',
          value: user,
        ),
      },
      refresh: _revalidate,
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  Future<void> _revalidate() async {
    final previous = _access;
    final next = _check();
    try {
      final fresh = await next;
      KaisaOrgStaffAccessContext? old;
      try {
        old = await previous;
      } catch (_) {
        if (mounted && identical(previous, _access))
          setState(() => _access = next);
        return;
      }
      if (old?.role == fresh?.role &&
          old?.isAdmin == fresh?.isAdmin &&
          old?.canAccess == fresh?.canAccess &&
          old?.permissions.length == fresh?.permissions.length &&
          (old == null ||
              (fresh != null &&
                  old.permissions.containsAll(fresh.permissions))))
        return;
    } catch (_) {
      // FutureBuilder exposes unavailable access and retry.
    }
    if (mounted && identical(previous, _access)) setState(() => _access = next);
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(KaisaOrgAdminGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri.path != _path ||
        oldWidget.uri.queryParameters['organizationId'] != _organizationId) {
      _access = _check();
      if (oldWidget.uri.queryParameters['organizationId'] != _organizationId)
        _subscribe();
    }
  }

  List<String> _requiredPermissions(String path) {
    if (path == KaisaOrgStaffRoutes.officer) {
      return KaisaOrgStaffRoutes.modules.values.toList();
    }
    const prefix = '/organization-admin/';
    if (!path.startsWith(prefix)) return const [];
    final module = path.substring(prefix.length);
    final permission = KaisaOrgStaffRoutes.modules[module];
    return permission == null ? const [] : [permission];
  }

  Future<KaisaOrgStaffAccessContext?> _check() async {
    final organizationId = _organizationId;
    if (Supabase.instance.client.auth.currentUser == null ||
        organizationId == null ||
        organizationId.isEmpty) {
      return null;
    }
    try {
      return await KaisaOrganizationAccess.instance.staffAccessContext(
        organizationId: organizationId,
        requiredPermissions: _requiredPermissions(_path),
      );
    } on PostgrestException catch (error) {
      if (error.message == 'KAISA_ORG_ADMIN_NOT_AUTHORIZED' ||
          error.message == 'KAISA_LOGIN_REQUIRED') {
        return null;
      }
      rethrow;
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<KaisaOrgStaffAccessContext?>(
    future: _access,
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
                  const Text(
                    'Unable to validate organization access.',
                    textAlign: TextAlign.center,
                  ),
                  TextButton(
                    onPressed: () => setState(() => _access = _check()),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      final current = snapshot.data;
      // The entry page can explain that no modules have been assigned.
      final isOfficerEntry =
          _path == KaisaOrgStaffRoutes.officer && current?.role == 'Officer';
      if (current == null || (!current.canAccess && !isOfficerEntry)) {
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'You do not have access to this organization module.',
                ),
                if (current?.role == 'Officer' && _organizationId != null)
                  TextButton(
                    onPressed: () => context.go(
                      KaisaOrgStaffRoutes.forOrganization(
                        KaisaOrgStaffRoutes.officer,
                        _organizationId!,
                      ).toString(),
                    ),
                    child: const Text('Open officer workspace'),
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

      return KaisaOrgAdminAccessScope(
        organizationId: _organizationId!,
        isAdmin: current.isAdmin,
        permissions: current.permissions,
        child: widget.child,
      );
    },
  );
}
