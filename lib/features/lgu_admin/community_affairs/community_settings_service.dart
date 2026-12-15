import 'package:supabase_flutter/supabase_flutter.dart';

/// Formats a timestamp in Philippine Time (UTC+8) matching Stitch (`Nov 17, 2026 • 6:10 PM`).
String formatPhtTimestamp(DateTime? raw, {String fallback = 'Not available'}) {
  if (raw == null) return fallback;
  final pht = raw.toUtc().add(const Duration(hours: 8));
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final month = months[pht.month - 1];
  final hour12 = pht.hour % 12 == 0 ? 12 : pht.hour % 12;
  final minute = pht.minute.toString().padLeft(2, '0');
  final period = pht.hour >= 12 ? 'PM' : 'AM';
  return '$month ${pht.day}, ${pht.year} • $hour12:$minute $period';
}

/// Verified MFA factor summary for the Community Affairs administrator.
class CommunityMfaFactor {
  const CommunityMfaFactor({
    required this.id,
    required this.friendlyName,
    required this.factorType,
    required this.status,
    this.createdAt,
  });

  final String id;
  final String friendlyName;
  final String factorType;
  final String status;
  final DateTime? createdAt;

  factory CommunityMfaFactor.fromMap(Map<String, dynamic> map) {
    return CommunityMfaFactor(
      id: map['id']?.toString() ?? '',
      friendlyName:
          (map['friendly_name']?.toString().trim().isNotEmpty ?? false)
          ? map['friendly_name'].toString().trim()
          : 'Authenticator App',
      factorType: map['factor_type']?.toString() ?? 'totp',
      status: map['status']?.toString() ?? 'verified',
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
    );
  }
}

/// Active Supabase Auth session metadata returned by the settings overview RPC.
class CommunityAdminSession {
  const CommunityAdminSession({
    required this.id,
    this.createdAt,
    this.updatedAt,
    this.aal,
    this.userAgent,
    this.ip,
  });

  final String id;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String? aal;
  final String? userAgent;
  final String? ip;

  String get deviceLabel {
    final ua = (userAgent ?? '').toLowerCase();
    final browser = ua.contains('edg')
        ? 'Edge'
        : ua.contains('chrome')
        ? 'Chrome'
        : ua.contains('firefox')
        ? 'Firefox'
        : ua.contains('safari')
        ? 'Safari'
        : 'Desktop client';
    final os = ua.contains('windows')
        ? 'Windows'
        : ua.contains('mac os') || ua.contains('macintosh')
        ? 'macOS'
        : ua.contains('linux')
        ? 'Linux'
        : ua.contains('android')
        ? 'Android'
        : ua.contains('iphone') || ua.contains('ipad')
        ? 'iOS'
        : 'Web';
    return '$browser on $os';
  }

  factory CommunityAdminSession.fromMap(Map<String, dynamic> map) {
    return CommunityAdminSession(
      id: map['id']?.toString() ?? '',
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? ''),
      aal: map['aal']?.toString(),
      userAgent: map['user_agent']?.toString(),
      ip: map['ip']?.toString(),
    );
  }
}

/// Live database-backed snapshot of Community Affairs administrator settings.
class CommunityAdminSettingsOverview {
  const CommunityAdminSettingsOverview({
    required this.userId,
    required this.email,
    required this.displayName,
    required this.roleCode,
    required this.roleLabel,
    required this.roleVerified,
    required this.createdAt,
    required this.lastSignInAt,
    required this.emailConfirmed,
    required this.accountStatus,
    required this.mfaEnabled,
    required this.mfaFactors,
    required this.activeSessionsCount,
    required this.sessions,
    required this.newApplicationAlerts,
    required this.manualReviewReferrals,
    required this.resubmissionUpdates,
    this.passwordResetRequestedAt,
    this.updatedAt,
  });

  final String userId;
  final String email;
  final String displayName;
  final String roleCode;
  final String roleLabel;
  final bool roleVerified;
  final DateTime? createdAt;
  final DateTime? lastSignInAt;
  final bool emailConfirmed;
  final String accountStatus;
  final bool mfaEnabled;
  final List<CommunityMfaFactor> mfaFactors;
  final int activeSessionsCount;
  final List<CommunityAdminSession> sessions;
  final bool newApplicationAlerts;
  final bool manualReviewReferrals;
  final bool resubmissionUpdates;
  final DateTime? passwordResetRequestedAt;
  final DateTime? updatedAt;

  String get initials {
    final parts = displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'VA';
    if (parts.length == 1) {
      return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  Map<String, bool> get preferenceMap => {
    'new_application_alerts': newApplicationAlerts,
    'manual_review_referrals': manualReviewReferrals,
    'resubmission_updates': resubmissionUpdates,
  };

  CommunityAdminSettingsOverview copyWith({
    String? displayName,
    bool? newApplicationAlerts,
    bool? manualReviewReferrals,
    bool? resubmissionUpdates,
    DateTime? passwordResetRequestedAt,
    DateTime? updatedAt,
  }) {
    return CommunityAdminSettingsOverview(
      userId: userId,
      email: email,
      displayName: displayName ?? this.displayName,
      roleCode: roleCode,
      roleLabel: roleLabel,
      roleVerified: roleVerified,
      createdAt: createdAt,
      lastSignInAt: lastSignInAt,
      emailConfirmed: emailConfirmed,
      accountStatus: accountStatus,
      mfaEnabled: mfaEnabled,
      mfaFactors: mfaFactors,
      activeSessionsCount: activeSessionsCount,
      sessions: sessions,
      newApplicationAlerts: newApplicationAlerts ?? this.newApplicationAlerts,
      manualReviewReferrals:
          manualReviewReferrals ?? this.manualReviewReferrals,
      resubmissionUpdates: resubmissionUpdates ?? this.resubmissionUpdates,
      passwordResetRequestedAt:
          passwordResetRequestedAt ?? this.passwordResetRequestedAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  factory CommunityAdminSettingsOverview.fromRpc(Map<String, dynamic> map) {
    final prefs = Map<String, dynamic>.from(
      (map['preferences'] as Map?) ?? const {},
    );
    final rawFactors = (map['mfa_factors'] as List?) ?? const [];
    final rawSessions = (map['sessions'] as List?) ?? const [];

    return CommunityAdminSettingsOverview(
      userId: map['user_id']?.toString() ?? '',
      email: map['email']?.toString() ?? '',
      displayName:
          (map['display_name']?.toString().trim().isNotEmpty ?? false)
          ? map['display_name'].toString().trim()
          : 'Verification Admin',
      roleCode: map['role_code']?.toString() ?? '',
      roleLabel: map['role_label']?.toString() ?? 'Verification Administrator',
      roleVerified: map['role_verified'] == true,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? ''),
      lastSignInAt: DateTime.tryParse(map['last_sign_in_at']?.toString() ?? ''),
      emailConfirmed: map['email_confirmed'] == true,
      accountStatus: map['account_status']?.toString() ?? 'Active',
      mfaEnabled: map['mfa_enabled'] == true,
      mfaFactors: rawFactors
          .whereType<Map>()
          .map((e) => CommunityMfaFactor.fromMap(Map<String, dynamic>.from(e)))
          .toList(),
      activeSessionsCount: (map['active_sessions_count'] as num?)?.toInt() ?? 0,
      sessions: rawSessions
          .whereType<Map>()
          .map(
            (e) => CommunityAdminSession.fromMap(Map<String, dynamic>.from(e)),
          )
          .toList(),
      newApplicationAlerts: prefs['new_application_alerts'] != false,
      manualReviewReferrals: prefs['manual_review_referrals'] != false,
      resubmissionUpdates: prefs['resubmission_updates'] != false,
      passwordResetRequestedAt: DateTime.tryParse(
        map['password_reset_requested_at']?.toString() ?? '',
      ),
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? ''),
    );
  }
}

/// Service connecting the Community Affairs settings UI to Supabase RPCs,
/// Supabase Auth, MFA, and Realtime.
class CommunitySettingsService {
  CommunitySettingsService([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<CommunityAdminSettingsOverview> loadOverview() async {
    final raw = await _client
        .rpc('kaisa_community_settings_overview')
        .timeout(const Duration(seconds: 12));
    return CommunityAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<CommunityAdminSettingsOverview> updateDisplayName(String name) async {
    final trimmed = name.trim();
    if (trimmed.length < 2 || trimmed.length > 80) {
      throw const FormatException(
        'Display name must be between 2 and 80 characters.',
      );
    }

    final authResult = await _client.auth
        .updateUser(UserAttributes(data: {'full_name': trimmed}))
        .timeout(const Duration(seconds: 12));
    if (authResult.user == null) {
      throw StateError('Profile update could not be confirmed.');
    }

    final raw = await _client
        .rpc(
          'kaisa_community_update_settings',
          params: {'p_display_name': trimmed},
        )
        .timeout(const Duration(seconds: 12));
    return CommunityAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<CommunityAdminSettingsOverview> updatePreference({
    required String key,
    required bool value,
  }) async {
    final paramName = switch (key) {
      'new_application_alerts' => 'p_new_application_alerts',
      'manual_review_referrals' => 'p_manual_review_referrals',
      'resubmission_updates' => 'p_resubmission_updates',
      _ => throw ArgumentError.value(key, 'key', 'Unknown preference key'),
    };
    final raw = await _client
        .rpc('kaisa_community_update_settings', params: {paramName: value})
        .timeout(const Duration(seconds: 12));
    return CommunityAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<CommunityAdminSettingsOverview> restoreDefaultPreferences() async {
    final raw = await _client
        .rpc(
          'kaisa_community_update_settings',
          params: {'p_restore_defaults': true},
        )
        .timeout(const Duration(seconds: 12));
    return CommunityAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<CommunityAdminSettingsOverview> requestPasswordReset(
    String email,
  ) async {
    await _client.auth
        .resetPasswordForEmail(email)
        .timeout(const Duration(seconds: 12));
    final raw = await _client
        .rpc(
          'kaisa_community_update_settings',
          params: {'p_mark_password_reset': true},
        )
        .timeout(const Duration(seconds: 12));
    return CommunityAdminSettingsOverview.fromRpc(
      Map<String, dynamic>.from(raw as Map),
    );
  }

  Future<void> signOutOtherSessions() async {
    await _client.auth
        .signOut(scope: SignOutScope.others)
        .timeout(const Duration(seconds: 12));
  }

  Future<AuthMFAEnrollResponse> enrollTotp() async {
    return _client.auth.mfa
        .enroll(
          factorType: FactorType.totp,
          issuer: 'KAISA LGU',
          friendlyName: 'Community Affairs Authenticator',
        )
        .timeout(const Duration(seconds: 12));
  }

  Future<void> verifyTotp({
    required String factorId,
    required String code,
  }) async {
    await _client.auth.mfa
        .challengeAndVerify(factorId: factorId, code: code)
        .timeout(const Duration(seconds: 12));
  }

  Future<void> unenrollFactor({
    required String factorId,
    String? verificationCode,
  }) async {
    final aal = _client.auth.mfa.getAuthenticatorAssuranceLevel();
    if (aal.currentLevel != AuthenticatorAssuranceLevels.aal2) {
      if (verificationCode == null || verificationCode.trim().length != 6) {
        throw const AuthException(
          'Enter the 6-digit code from your authenticator app to confirm removal.',
        );
      }
      await _client.auth.mfa
          .challengeAndVerify(
            factorId: factorId,
            code: verificationCode.trim(),
          )
          .timeout(const Duration(seconds: 12));
    }
    await _client.auth.mfa
        .unenroll(factorId)
        .timeout(const Duration(seconds: 12));
  }
}
