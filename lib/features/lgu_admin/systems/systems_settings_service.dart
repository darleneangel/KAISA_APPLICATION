import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> requestSystemsRecovery(SupabaseClient client, String email) async {
  final response = await client.functions
      .invoke('kaisa-systems-recovery', body: {'email': email})
      .timeout(const Duration(seconds: 20));
  if (response.data is! Map || response.data['sent'] != true) {
    throw StateError('Recovery request failed.');
  }
}

String formatSystemsManilaDate(DateTime? dt, {bool includeTime = true}) {
  if (dt == null) return 'Not available';
  final pht = dt.toUtc().add(const Duration(hours: 8));
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  final month = months[pht.month - 1];
  if (!includeTime) return '$month ${pht.day}, ${pht.year}';
  final hour12 = pht.hour % 12 == 0 ? 12 : pht.hour % 12;
  final minute = pht.minute.toString().padLeft(2, '0');
  final period = pht.hour >= 12 ? 'PM' : 'AM';
  return '$month ${pht.day}, ${pht.year} $hour12:$minute $period';
}

class SystemsAdminSettingsOverview {
  const SystemsAdminSettingsOverview({
    required this.userId,
    required this.email,
    required this.fullName,
    required this.roleCode,
    required this.roleLabel,
    required this.roleVerified,
    required this.accountStatus,
    required this.createdAt,
    required this.lastSignInAt,
    required this.securityIncidentUpdates,
    required this.accountAccessChanges,
    required this.rolePermissionChanges,
    required this.systemHealthAlerts,
    this.passwordResetRequestedAt,
    this.updatedAt,
  });

  final String userId;
  final String email;
  final String fullName;
  final String roleCode;
  final String roleLabel;
  final bool roleVerified;
  final String accountStatus;
  final DateTime? createdAt;
  final DateTime? lastSignInAt;
  final bool securityIncidentUpdates;
  final bool accountAccessChanges;
  final bool rolePermissionChanges;
  final bool systemHealthAlerts;
  final DateTime? passwordResetRequestedAt;
  final DateTime? updatedAt;

  Map<String, bool> get preferenceMap => {
    'security_incident_updates': securityIncidentUpdates,
    'account_access_changes': accountAccessChanges,
    'role_permission_changes': rolePermissionChanges,
    'system_health_alerts': systemHealthAlerts,
  };

  SystemsAdminSettingsOverview copyWith({
    String? fullName,
    bool? securityIncidentUpdates,
    bool? accountAccessChanges,
    bool? rolePermissionChanges,
    bool? systemHealthAlerts,
    DateTime? passwordResetRequestedAt,
    DateTime? updatedAt,
  }) {
    return SystemsAdminSettingsOverview(
      userId: userId,
      email: email,
      fullName: fullName ?? this.fullName,
      roleCode: roleCode,
      roleLabel: roleLabel,
      roleVerified: roleVerified,
      accountStatus: accountStatus,
      createdAt: createdAt,
      lastSignInAt: lastSignInAt,
      securityIncidentUpdates:
          securityIncidentUpdates ?? this.securityIncidentUpdates,
      accountAccessChanges: accountAccessChanges ?? this.accountAccessChanges,
      rolePermissionChanges:
          rolePermissionChanges ?? this.rolePermissionChanges,
      systemHealthAlerts: systemHealthAlerts ?? this.systemHealthAlerts,
      passwordResetRequestedAt:
          passwordResetRequestedAt ?? this.passwordResetRequestedAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory SystemsAdminSettingsOverview.fromRpc(Map<String, dynamic> map) {
    final prefs = Map<String, dynamic>.from(
      (map['preferences'] as Map?) ?? const {},
    );
    return SystemsAdminSettingsOverview(
      userId: map['user_id']?.toString() ?? '',
      email: map['email']?.toString() ?? '',
      fullName: (map['full_name']?.toString().trim().isNotEmpty ?? false)
          ? map['full_name'].toString().trim()
          : 'Systems Administrator',
      roleCode: map['role_code']?.toString() ?? '',
      roleLabel: map['role_label']?.toString() ?? 'Systems Administrator',
      roleVerified: map['role_verified'] == true,
      accountStatus: map['account_status']?.toString() ?? 'Active',
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
      lastSignInAt: DateTime.tryParse(map['last_sign_in_at']?.toString() ?? ''),
      securityIncidentUpdates: prefs['security_incident_updates'] != false,
      accountAccessChanges: prefs['account_access_changes'] != false,
      rolePermissionChanges: prefs['role_permission_changes'] != false,
      systemHealthAlerts: prefs['system_health_alerts'] != false,
      passwordResetRequestedAt: DateTime.tryParse(
        map['password_reset_requested_at']?.toString() ?? '',
      ),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? ''),
    );
  }
}

class SystemsSettingsService {
  SystemsSettingsService([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<SystemsAdminSettingsOverview> loadOverview() async {
    final raw = await _client
        .rpc('kaisa_systems_settings_overview')
        .timeout(const Duration(seconds: 15));
    return SystemsAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<SystemsAdminSettingsOverview> updateFullName(String name) async {
    final trimmed = name.trim();
    if (trimmed.length < 2 || trimmed.length > 80) {
      throw const FormatException(
        'Full name must be between 2 and 80 characters.',
      );
    }
    final authResult = await _client.auth
        .updateUser(UserAttributes(data: {'full_name': trimmed}))
        .timeout(const Duration(seconds: 15));
    if (authResult.user == null) {
      throw StateError('Profile update could not be confirmed.');
    }
    final raw = await _client
        .rpc('kaisa_systems_update_settings', params: {'p_full_name': trimmed})
        .timeout(const Duration(seconds: 15));
    return SystemsAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<SystemsAdminSettingsOverview> updatePreference({
    required String key,
    required bool value,
  }) async {
    final param = switch (key) {
      'security_incident_updates' => 'p_security_incident_updates',
      'account_access_changes' => 'p_account_access_changes',
      'role_permission_changes' => 'p_role_permission_changes',
      'system_health_alerts' => 'p_system_health_alerts',
      _ => throw ArgumentError.value(key, 'key', 'Unknown preference key'),
    };
    final raw = await _client
        .rpc('kaisa_systems_update_settings', params: {param: value})
        .timeout(const Duration(seconds: 15));
    return SystemsAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<SystemsAdminSettingsOverview> restoreDefaults() async {
    final raw = await _client
        .rpc(
          'kaisa_systems_update_settings',
          params: {'p_restore_defaults': true},
        )
        .timeout(const Duration(seconds: 15));
    return SystemsAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<SystemsAdminSettingsOverview> requestPasswordReset(
    String email,
  ) async {
    await requestSystemsRecovery(_client, email);
    final raw = await _client
        .rpc(
          'kaisa_systems_update_settings',
          params: {'p_mark_password_reset': true},
        )
        .timeout(const Duration(seconds: 15));
    return SystemsAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }
}
