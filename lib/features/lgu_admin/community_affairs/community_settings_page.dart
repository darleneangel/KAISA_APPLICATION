import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../shared/lgu_settings_layout.dart';
import '../shared/lgu_settings_sections.dart';
import 'community_settings_dialogs.dart';
import 'community_settings_service.dart';

const _forest = Color(0xFF00492C);
const _danger = Color(0xFFBA1A1A);

/// Community Affairs Settings redesigned from Stitch (`KAISA LGU — Community Affairs Settings`)
/// with live Supabase persistence, MFA & session controls, and Realtime sync.
class VerificationSettingsPage extends StatefulWidget {
  const VerificationSettingsPage({
    super.key,
    this.service,
    this.unified = false,
  });
  final bool unified;

  final CommunitySettingsService? service;

  @override
  State<VerificationSettingsPage> createState() =>
      _VerificationSettingsPageState();
}

class _VerificationSettingsPageState extends State<VerificationSettingsPage> {
  late final CommunitySettingsService _service;
  SupabaseClient get _client => Supabase.instance.client;

  CommunityAdminSettingsOverview? _overview;
  bool _loading = true;
  bool _failed = false;
  String? _errorMessage;
  bool _savingName = false;
  bool _sendingReset = false;
  bool _resetSent = false;
  bool _copiedId = false;
  bool _restoringDefaults = false;
  final Set<String> _savingKeys = <String>{};

  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AuthState>? _authSubscription;
  Timer? _reconcileTimer;
  Timer? _copyResetTimer;
  Timer? _emailSentTimer;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? CommunitySettingsService(_client);
    _load();
    _subscribeRealtime();
    _authSubscription = _client.auth.onAuthStateChange.listen((event) {
      if (!mounted) return;
      if (event.event == AuthChangeEvent.userUpdated ||
          event.event == AuthChangeEvent.mfaChallengeVerified ||
          event.event == AuthChangeEvent.signedIn ||
          event.event == AuthChangeEvent.tokenRefreshed) {
        _load(background: true);
      }
    });
    _reconcileTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && ModalRoute.isCurrentOf(context) != false && !_loading) {
        _load(background: true);
      }
    });
  }

  @override
  void dispose() {
    _reconcileTimer?.cancel();
    _copyResetTimer?.cancel();
    _emailSentTimer?.cancel();
    _authSubscription?.cancel();
    final channel = _realtimeChannel;
    if (channel != null) {
      unawaited(_client.removeChannel(channel));
    }
    super.dispose();
  }

  void _subscribeRealtime() {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final channel = _client.channel('community-settings:$userId');
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'kaisa_community_admin_settings',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'user_id',
        value: userId,
      ),
      callback: (payload) {
        if (!mounted) return;
        final row = payload.newRecord;
        final current = _overview;
        if (current != null && row.isNotEmpty) {
          final updatedName = row['display_name']?.toString().trim();
          setState(() {
            _overview = current.copyWith(
              displayName: (updatedName != null && updatedName.isNotEmpty)
                  ? updatedName
                  : current.displayName,
              newApplicationAlerts:
                  row['new_application_alerts'] as bool? ??
                  current.newApplicationAlerts,
              manualReviewReferrals:
                  row['manual_review_referrals'] as bool? ??
                  current.manualReviewReferrals,
              resubmissionUpdates:
                  row['resubmission_updates'] as bool? ??
                  current.resubmissionUpdates,
              passwordResetRequestedAt: DateTime.tryParse(
                row['password_reset_requested_at']?.toString() ?? '',
              ),
              updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? ''),
            );
          });
        } else {
          _load(background: true);
        }
      },
    );
    _realtimeChannel = channel.subscribe();
  }

  Future<void> _load({bool background = false}) async {
    final token = ++_loadToken;
    if (!background) {
      setState(() {
        _loading = true;
        _failed = false;
        _errorMessage = null;
      });
    }
    try {
      final overview = await _service.loadOverview();
      if (!mounted || token != _loadToken) return;
      setState(() {
        _overview = overview;
        _loading = false;
        _failed = false;
        _errorMessage = null;
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      if (!background || _overview == null) {
        setState(() {
          _loading = false;
          _failed = true;
          _errorMessage = error is PostgrestException
              ? error.message
              : 'Could not load Community Affairs settings from the database.';
        });
      }
    }
  }

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: error ? _danger : _forest,
          content: Text(message),
        ),
      );
  }

  Future<void> _copyAdminId(String id) async {
    await Clipboard.setData(ClipboardData(text: id));
    if (!mounted) return;
    _copyResetTimer?.cancel();
    setState(() => _copiedId = true);
    _copyResetTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _copiedId = false);
    });
    _snack('Administrator ID copied to clipboard.');
  }

  Future<void> _editProfile() async {
    final overview = _overview;
    if (overview == null || _savingName) return;
    final nextName = await showEditCommunityProfileDialog(
      context,
      currentName: overview.displayName,
    );
    if (!mounted || nextName == null || nextName == overview.displayName) {
      return;
    }

    setState(() => _savingName = true);
    try {
      final updated = await _service.updateDisplayName(nextName);
      if (!mounted) return;
      setState(() => _overview = updated);
      _snack('Profile display name updated.');
    } on AuthException catch (e) {
      _snack(e.message, error: true);
    } on PostgrestException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Could not update profile display name.', error: true);
    } finally {
      if (mounted) setState(() => _savingName = false);
    }
  }

  Future<void> _sendResetEmail() async {
    final overview = _overview;
    if (overview == null || overview.email.isEmpty || _sendingReset) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text(
          'Send password reset email?',
          style: TextStyle(fontFamily: 'Outfit', fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Send a Supabase password recovery email to ${overview.email}?',
          style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _forest),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Send Reset Email'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _sendingReset = true);
    try {
      final updated = await _service.requestPasswordReset(overview.email);
      if (!mounted) return;
      _emailSentTimer?.cancel();
      setState(() {
        _overview = updated;
        _resetSent = true;
      });
      _emailSentTimer = Timer(const Duration(milliseconds: 2800), () {
        if (mounted) setState(() => _resetSent = false);
      });
      _snack('Password recovery email requested for ${overview.email}.');
    } on AuthException catch (e) {
      _snack(e.message, error: true);
    } catch (_) {
      _snack('Could not request password recovery email.', error: true);
    } finally {
      if (mounted) setState(() => _sendingReset = false);
    }
  }

  Future<void> _openTwoFactorDialog() async {
    final overview = _overview;
    if (overview == null) return;
    final changed = await showTwoFactorAuthDialog(
      context,
      service: _service,
      overview: overview,
    );
    if (changed && mounted) {
      await _load(background: true);
      _snack('Two-factor authentication settings updated.');
    }
  }

  Future<void> _openSessionsDialog() async {
    final overview = _overview;
    if (overview == null) return;
    final changed = await showActiveSessionsDialog(
      context,
      service: _service,
      overview: overview,
    );
    if (changed && mounted) {
      await _load(background: true);
      _snack('Other administrator sessions have been signed out.');
    }
  }

  Future<void> _togglePreference(String key, bool nextValue) async {
    final overview = _overview;
    if (overview == null || _savingKeys.contains(key)) return;
    final previous = overview;

    setState(() {
      _savingKeys.add(key);
      _overview = switch (key) {
        'new_application_alerts' => overview.copyWith(
          newApplicationAlerts: nextValue,
        ),
        'manual_review_referrals' => overview.copyWith(
          manualReviewReferrals: nextValue,
        ),
        'resubmission_updates' => overview.copyWith(
          resubmissionUpdates: nextValue,
        ),
        _ => overview,
      };
    });

    try {
      final updated = await _service.updatePreference(
        key: key,
        value: nextValue,
      );
      if (!mounted) return;
      setState(() => _overview = updated);
    } catch (_) {
      if (!mounted) return;
      setState(() => _overview = previous);
      _snack('Could not save preference to the database.', error: true);
    } finally {
      if (mounted) setState(() => _savingKeys.remove(key));
    }
  }

  Future<void> _restoreDefaults() async {
    final overview = _overview;
    if (overview == null || _restoringDefaults) return;
    setState(() => _restoringDefaults = true);
    try {
      final updated = await _service.restoreDefaultPreferences();
      if (!mounted) return;
      setState(() => _overview = updated);
      _snack('Notification preferences restored to defaults.');
    } catch (_) {
      _snack('Could not restore default preferences.', error: true);
    } finally {
      if (mounted) setState(() => _restoringDefaults = false);
    }
  }

  ColorScheme get _colors => lguSettingsColors(context);

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    return LguSettingsLayout(
      eyebrow: 'KAISA / LGU ADMINISTRATION / SETTINGS',
      title: 'Verification Settings',
      description:
          'Personal verification-review preferences and guidance for handling sensitive evidence.',
      sections: [
        if (overview != null) ...[
          _profileSection(overview),
          _securitySection(overview),
          _notificationSection(overview),
          _responsibilitiesSection(),
        ] else if (_loading)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: CircularProgressIndicator(color: _colors.primary),
            ),
          )
        else if (_failed)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _errorMessage ?? 'Unable to load verification settings.',
                style: TextStyle(color: _colors.onSurface),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _load,
                style: lguSettingsButtonStyle(context),
                child: const Text('Retry'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _profileSection(CommunityAdminSettingsOverview overview) {
    final active = overview.accountStatus == 'Active';
    return LguSettingsSection(
      title: 'Administrator Profile',
      description: 'Account identity and read-only role assignment',
      action: OutlinedButton.icon(
        onPressed: _savingName ? null : _editProfile,
        style: lguSettingsButtonStyle(context),
        icon: const Icon(Icons.edit_outlined, size: 16),
        label: Text(_savingName ? 'Saving...' : 'Edit Profile'),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LguSettingsInset(
            child: LguSettingsGrid(
              children: [
                LguSettingsField(
                  label: 'Display name',
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: _colors.primaryContainer,
                        foregroundColor: _colors.onPrimaryContainer,
                        child: Text(overview.initials),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          overview.displayName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
                LguSettingsField(
                  label: 'Email (read-only)',
                  child: SelectableText(overview.email),
                ),
                LguSettingsField(
                  label: 'Administrator ID',
                  child: Row(
                    children: [
                      Expanded(
                        child: SelectableText(
                          overview.userId,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy Administrator ID',
                        onPressed: () => _copyAdminId(overview.userId),
                        color: _colors.onSurfaceVariant,
                        icon: Icon(
                          _copiedId
                              ? Icons.check_rounded
                              : Icons.content_copy_outlined,
                          size: 16,
                        ),
                      ),
                    ],
                  ),
                ),
                LguSettingsField(
                  label: 'Assigned role (read-only)',
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        overview.roleLabel,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      _statusBadge(
                        overview.roleVerified ? 'Verified' : 'Unverified',
                        highlighted: overview.roleVerified,
                      ),
                    ],
                  ),
                ),
                LguSettingsField(
                  label: 'Account status',
                  child: _statusBadge(
                    active && overview.roleVerified
                        ? 'Active • Verified Session'
                        : overview.accountStatus,
                    highlighted: active,
                  ),
                ),
                LguSettingsField(
                  label: 'Account created',
                  child: Text(formatPhtTimestamp(overview.createdAt)),
                ),
                LguSettingsField(
                  label: 'Last successful sign-in',
                  child: Text(formatPhtTimestamp(overview.lastSignInAt)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Display names are self-entered. Official staff identity and role assignments are managed by the LGU Admin Directory.',
            style: TextStyle(fontSize: 12, color: _colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(String label, {required bool highlighted}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: highlighted
          ? _colors.primaryContainer
          : _colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: highlighted
            ? _colors.onPrimaryContainer
            : _colors.onSurfaceVariant,
      ),
    ),
  );

  Widget _securitySection(CommunityAdminSettingsOverview overview) {
    final sessionCount = overview.activeSessionsCount;
    return LguSettingsSection(
      title: 'Account Security',
      description: 'Password recovery, two-factor authentication, and sessions',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LguSettingsActionRow(
            title: 'Password & Recovery',
            subtitle: 'Request a password recovery email',
            action: OutlinedButton.icon(
              onPressed: _sendingReset || overview.email.isEmpty
                  ? null
                  : _sendResetEmail,
              style: lguSettingsButtonStyle(context),
              icon: Icon(
                _resetSent ? Icons.check_circle_outline : Icons.mail_outline,
                size: 16,
              ),
              label: Text(
                _sendingReset
                    ? 'Sending...'
                    : _resetSent
                    ? 'Reset Email Sent'
                    : 'Send Reset Email',
              ),
            ),
          ),
          if (overview.passwordResetRequestedAt case final requestedAt?) ...[
            const SizedBox(height: 8),
            Text(
              'Last requested ${formatPhtTimestamp(requestedAt)}',
              style: TextStyle(fontSize: 12, color: _colors.onSurfaceVariant),
            ),
          ],
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: LguSettingsDivider(),
          ),
          InkWell(
            onTap: _openTwoFactorDialog,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: LguSettingsActionRow(
                title: 'Two-Factor Authentication',
                subtitle: overview.mfaEnabled
                    ? 'Authenticator app verification (${overview.mfaFactors.length} active)'
                    : 'Authenticator app verification',
                action: _statusBadge(
                  overview.mfaEnabled ? 'Enabled' : 'Not Enabled',
                  highlighted: overview.mfaEnabled,
                ),
              ),
            ),
          ),
          const LguSettingsDivider(),
          InkWell(
            onTap: _openSessionsDialog,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: LguSettingsActionRow(
                title: 'Active Sessions',
                subtitle: sessionCount == 1
                    ? '1 active desktop session'
                    : '$sessionCount active sessions',
                action: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: _colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _notificationSection(CommunityAdminSettingsOverview overview) {
    const items = [
      (
        'new_application_alerts',
        'New application alerts',
        'Synced preference for resident and organization requests.',
      ),
      (
        'manual_review_referrals',
        'Manual-review referrals',
        'Synced preference for flagged or inconclusive AI-assisted screenings.',
      ),
      (
        'resubmission_updates',
        'Resubmission updates',
        'Synced preference for corrected evidence and re-review reminders.',
      ),
    ];
    final prefs = overview.preferenceMap;

    return LguSettingsSection(
      title: 'Notification Preferences',
      description:
          'Verification alert preferences synced to your administrator account',
      action: OutlinedButton(
        onPressed: _restoringDefaults ? null : _restoreDefaults,
        style: lguSettingsButtonStyle(context),
        child: Text(_restoringDefaults ? 'Restoring...' : 'Restore Defaults'),
      ),
      child: LguSettingsInset(
        filled: false,
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            for (final (index, (key, title, subtitle)) in items.indexed) ...[
              if (index > 0) const LguSettingsDivider(),
              LguSettingsPreference(
                key: ValueKey('pref-switch-$key'),
                title: title,
                subtitle: subtitle,
                value: prefs[key],
                onChanged: _savingKeys.contains(key) || _restoringDefaults
                    ? null
                    : (value) => _togglePreference(key, value),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _responsibilitiesSection() {
    const items = [
      (
        'Resident identity review',
        'Review appropriate ID/selfie and account eligibility evidence.',
        Icons.badge_outlined,
        '/lgu-admin/verification/applications',
      ),
      (
        'Organization accreditation',
        'Validate submitted organizational documents and representatives.',
        Icons.apartment_rounded,
        '/lgu-admin/verification/organizations',
      ),
      (
        'Manual referral decisions',
        'Assess flagged or inconclusive screening cases requiring human review.',
        Icons.fact_check_outlined,
        '/lgu-admin/verification/history',
      ),
      (
        'Decision audit history',
        'Maintain accurate verification records and audit trails.',
        Icons.history_rounded,
        '/lgu-admin/verification/audit-logs',
      ),
    ];

    return LguSettingsSection(
      title: 'Administrator Responsibilities',
      description: 'What the Verification Administrator is assigned to oversee',
      spacing: 14,
      child: LguSettingsGrid(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (title, description, icon, route) in items)
            LguSettingsResponsibility(
              title: title,
              description: description,
              icon: icon,
              onTap: () => context.go(route),
            ),
        ],
      ),
    );
  }
}
