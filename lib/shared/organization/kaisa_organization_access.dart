import 'package:supabase_flutter/supabase_flutter.dart';

class KaisaOrgPermissionKeys {
  static const eventsView = 'events.view';
  static const attendanceScan = 'attendance.scan';
  static const reportsView = 'reports.view';
  static const reportsExport = 'reports.export';
  static const organizationEditProfile = 'organization.edit_profile';

  static const all = <String>[
    eventsView,
    attendanceScan,
    reportsView,
    reportsExport,
    organizationEditProfile,
  ];
}

class KaisaManagedOrganization {
  const KaisaManagedOrganization({
    required this.id,
    required this.name,
    required this.role,
  });
  final String id;
  final String name;
  final String role;
  factory KaisaManagedOrganization.fromJson(Map<String, dynamic> v) =>
      KaisaManagedOrganization(
        id: '${v['id']}',
        name: '${v['name'] ?? ''}',
        role: '${v['role'] ?? 'Officer'}',
      );
}

class KaisaOrgStaffAccessContext {
  const KaisaOrgStaffAccessContext({
    required this.role,
    required this.isAdmin,
    required this.canAccess,
    required this.permissions,
  });

  final String role;
  final bool isAdmin;
  final bool canAccess;
  final Set<String> permissions;

  factory KaisaOrgStaffAccessContext.fromJson(Map<String, dynamic> value) {
    final rawPermissions = value['permissions'];
    final role = value['role'];
    final isAdmin = value['is_admin'];
    final canAccess = value['can_access'];
    if (role is! String ||
        !const {'Admin', 'Officer'}.contains(role) ||
        isAdmin is! bool ||
        canAccess is! bool ||
        rawPermissions is! List) {
      throw const FormatException(
        'The organization staff access response is malformed.',
      );
    }
    return KaisaOrgStaffAccessContext(
      role: role,
      isAdmin: isAdmin,
      canAccess: canAccess,
      permissions: rawPermissions
          .map((permission) => permission.toString())
          .toSet(),
    );
  }
}

class KaisaOrganizationAccess {
  KaisaOrganizationAccess._();
  static final instance = KaisaOrganizationAccess._();
  final SupabaseClient _client = Supabase.instance.client;

  Future<List<KaisaManagedOrganization>> managedOrganizations() async {
    final result = await _client.rpc('kaisa_my_managed_organizations');
    return (result as List)
        .map(
          (e) => KaisaManagedOrganization.fromJson(
            Map<String, dynamic>.from(e as Map),
          ),
        )
        .toList();
  }

  Future<List<Map<String, dynamic>>> searchResidents(
    String organizationId,
    String query,
  ) async {
    if (query.trim().length < 3) return [];
    final result = await _client.rpc(
      'kaisa_org_invite_search',
      params: {'p_organization_id': organizationId, 'p_query': query.trim()},
    );
    return (result as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<void> invite({
    required String organizationId,
    required String residentId,
    required String role,
    String note = '',
  }) async {
    await _client.rpc(
      'kaisa_org_send_staff_invite',
      params: {
        'p_organization_id': organizationId,
        'p_user_id': residentId,
        'p_role': role,
        'p_note': note,
      },
    );
  }

  Future<KaisaOrgStaffAccessContext> staffAccessContext({
    required String organizationId,
    required List<String> requiredPermissions,
  }) async {
    final result = await _client.rpc(
      'kaisa_org_staff_access_context',
      params: {
        'p_organization_id': organizationId,
        'p_required_permissions': requiredPermissions,
      },
    );
    return KaisaOrgStaffAccessContext.fromJson(
      Map<String, dynamic>.from(result as Map),
    );
  }

  Future<Map<String, dynamic>> staffWorkspace(String organizationId) async {
    final result = await _client.rpc(
      'kaisa_org_admin_staff_workspace',
      params: {'p_organization_id': organizationId},
    );
    return Map<String, dynamic>.from(result as Map);
  }

  Future<void> inviteStaff({
    required String organizationId,
    required String residentId,
    required String role,
    required String designation,
    required List<String> permissions,
    String note = '',
  }) async {
    await _client.rpc(
      'kaisa_org_admin_invite_staff',
      params: {
        'p_organization_id': organizationId,
        'p_user_id': residentId,
        'p_role': role,
        'p_designation': designation,
        'p_permissions': permissions,
        'p_note': note,
      },
    );
  }

  Future<void> updateStaffPermissions({
    required String organizationId,
    required String userId,
    required String designation,
    required List<String> permissions,
  }) async {
    await _client.rpc(
      'kaisa_org_admin_update_staff_permissions',
      params: {
        'p_organization_id': organizationId,
        'p_user_id': userId,
        'p_designation': designation,
        'p_permissions': permissions,
      },
    );
  }

  Future<void> revokeStaff({
    required String organizationId,
    required String userId,
  }) async {
    await _client.rpc(
      'kaisa_org_admin_revoke_staff',
      params: {'p_organization_id': organizationId, 'p_user_id': userId},
    );
  }

  Future<void> cancelStaffInvitation(String invitationId) async {
    await _client.rpc(
      'kaisa_org_admin_cancel_staff_invite',
      params: {'p_invitation_id': invitationId},
    );
  }

  Future<void> resendStaffInvitation(String invitationId) async {
    await _client.rpc(
      'kaisa_org_admin_resend_staff_invite',
      params: {'p_invitation_id': invitationId},
    );
  }

  Future<List<Map<String, dynamic>>> pendingInvitations() async {
    final result = await _client.rpc('kaisa_my_staff_invitations');
    return (result as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  Future<String> respond(String id, {required bool accept}) async =>
      (await _client.rpc(
        'kaisa_org_respond_staff_invite',
        params: {'p_invitation_id': id, 'p_accept': accept},
      )).toString();
}
