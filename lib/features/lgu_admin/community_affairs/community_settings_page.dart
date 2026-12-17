import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../shared/lgu_settings_layout.dart';

import 'community_settings_dialogs.dart';
import 'community_settings_service.dart';

const _forest = Color(0xFF00492C);
const _deepForest = Color(0xFF00301B);
const _mintAvatar = Color(0xFFB0F1C8);
const _ink = Color(0xFF151C27);
const _muted = Color(0xFF404942);
const _danger = Color(0xFFBA1A1A);
const _warnBg = Color(0xFFFFF3CD);
const _warnInk = Color(0xFF7A5300);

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
          style: TextStyle(
            fontFamily: 'Outfit',
            fontWeight: FontWeight.w700,
            color: _ink,
          ),
        ),
        content: Text(
          'Send a Supabase password recovery email to ${overview.email}?',
          style: const TextStyle(color: _muted, fontSize: 14),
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

  ColorScheme get _colors => Theme.of(context).colorScheme;

  @override
  Widget build(BuildContext context) {
    if (widget.unified) {
      final overview = _overview;
      final status = _loading ? _buildLoadingState() : _buildErrorState();
      return LguSettingsLayout(
        general: overview == null
            ? status
            : Column(
                children: [
                  _buildProfileCard(overview),
                  _buildResponsibilitiesCard(),
                ],
              ),
        security: overview == null ? status : _buildSecurityCard(overview),
        notifications: overview == null
            ? status
            : _buildNotificationsCard(overview),
      );
    }
    return ColoredBox(
      color: _colors.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 680;
          final horizontalPad = compact ? 16.0 : 32.0;

          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPad,
              vertical: compact ? 20 : 32,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildEditorialHeader(compact),
                    const SizedBox(height: 28),
                    if (_loading && _overview == null)
                      _buildLoadingState()
                    else if (_failed && _overview == null)
                      _buildErrorState()
                    else if (_overview != null) ...[
                      _buildTopGrid(_overview!, constraints.maxWidth),
                      const SizedBox(height: 24),
                      _buildBottomGrid(_overview!, constraints.maxWidth),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEditorialHeader(bool compact) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'KAISA / LGU ADMINISTRATION / SETTINGS',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
            color: _forest,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Verification Settings',
          style: TextStyle(
            fontFamily: 'Outfit',
            fontSize: compact ? 26 : 32,
            fontWeight: FontWeight.w600,
            height: 1.2,
            color: _colors.onSurface,
          ),
        ),
        const SizedBox(height: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Text(
            'Personal verification-review preferences and guidance for handling sensitive evidence.',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 15,
              height: 1.5,
              color: _colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLoadingState() {
    return _SettingsCard(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: 56),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: _forest),
              SizedBox(height: 16),
              Text(
                'Loading administrator settings...',
                style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState() {
    return _SettingsCard(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, color: _danger, size: 36),
            const SizedBox(height: 12),
            Text(
              'Unable to load verification settings',
              style: TextStyle(
                fontFamily: 'Outfit',
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: _colors.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _errorMessage ?? 'Please check your connection and try again.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: _colors.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: _forest),
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopGrid(
    CommunityAdminSettingsOverview overview,
    double availableWidth,
  ) {
    final profileCard = _buildProfileCard(overview);
    final securityCard = _buildSecurityCard(overview);
    if (availableWidth >= 960) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 7, child: profileCard),
          const SizedBox(width: 24),
          Expanded(flex: 5, child: securityCard),
        ],
      );
    }
    return Column(
      children: [profileCard, const SizedBox(height: 20), securityCard],
    );
  }

  Widget _buildBottomGrid(
    CommunityAdminSettingsOverview overview,
    double availableWidth,
  ) {
    final notificationsCard = _buildNotificationsCard(overview);
    final responsibilitiesCard = _buildResponsibilitiesCard();
    if (availableWidth >= 960) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 6, child: notificationsCard),
          const SizedBox(width: 24),
          Expanded(flex: 6, child: responsibilitiesCard),
        ],
      );
    }
    return Column(
      children: [
        notificationsCard,
        const SizedBox(height: 20),
        responsibilitiesCard,
      ],
    );
  }

  Widget _buildProfileCard(CommunityAdminSettingsOverview overview) {
    final activeStatus = overview.accountStatus == 'Active';
    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Card Header
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 12,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: const BoxDecoration(
                          color: _mintAvatar,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          overview.initials,
                          style: const TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: _deepForest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Flexible(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              overview.displayName,
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                                color: _colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              overview.email,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 14,
                                color: _colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  OutlinedButton.icon(
                    onPressed: _savingName ? null : _editProfile,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _forest,
                      side: const BorderSide(color: _forest),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: Text(
                      _savingName ? 'Saving...' : 'Edit Profile',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Divider(height: 1, color: _colors.outlineVariant),
              ),
              // 2x3 Metadata Grid
              LayoutBuilder(
                builder: (context, bounds) {
                  final cols = bounds.maxWidth >= 500 ? 2 : 1;
                  const gap = 24.0;
                  final itemWidth = (bounds.maxWidth - gap * (cols - 1)) / cols;
                  return Wrap(
                    spacing: gap,
                    runSpacing: 20,
                    children: [
                      SizedBox(
                        width: itemWidth,
                        child: _MetadataField(
                          label: 'Administrator ID',
                          child: Row(
                            children: [
                              Flexible(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _colors.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: SelectableText(
                                    overview.userId,
                                    style: TextStyle(
                                      fontFamily: 'Inter',
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: _colors.onSurface,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: 'Copy Administrator ID',
                                constraints: const BoxConstraints(
                                  minWidth: 34,
                                  minHeight: 34,
                                ),
                                padding: const EdgeInsets.all(6),
                                onPressed: () => _copyAdminId(overview.userId),
                                icon: Icon(
                                  _copiedId
                                      ? Icons.check_rounded
                                      : Icons.content_copy_outlined,
                                  size: 18,
                                  color: _copiedId
                                      ? _forest
                                      : _colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: itemWidth,
                        child: _MetadataField(
                          label: 'Assigned Role (read-only)',
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                overview.roleLabel,
                                style: TextStyle(
                                  fontFamily: 'Inter',
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: _colors.onSurface,
                                ),
                              ),
                              _StatusBadge(
                                label: overview.roleVerified
                                    ? 'Verified'
                                    : 'Unverified',
                                icon: overview.roleVerified
                                    ? Icons.verified_rounded
                                    : Icons.warning_amber_rounded,
                                background: overview.roleVerified
                                    ? _forest.withValues(alpha: 0.1)
                                    : _warnBg,
                                foreground: overview.roleVerified
                                    ? _forest
                                    : _warnInk,
                              ),
                            ],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: itemWidth,
                        child: _MetadataField(
                          label: 'Email (read-only)',
                          child: SelectableText(
                            overview.email,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: _colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: itemWidth,
                        child: _MetadataField(
                          label: 'Account Created',
                          child: Text(
                            formatPhtTimestamp(overview.createdAt),
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: _colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: itemWidth,
                        child: _MetadataField(
                          label: 'Last Successful Sign-in',
                          child: Text(
                            formatPhtTimestamp(overview.lastSignInAt),
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: _colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: itemWidth,
                        child: _MetadataField(
                          label: 'Account Status',
                          child: _StatusBadge(
                            label: activeStatus && overview.roleVerified
                                ? 'Active • Verified Session'
                                : overview.accountStatus,
                            showDot: true,
                            background: activeStatus
                                ? _forest.withValues(alpha: 0.1)
                                : _warnBg,
                            foreground: activeStatus ? _forest : _warnInk,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: 20),
              Divider(height: 1, color: _colors.outlineVariant),
              SizedBox(height: 12),
              Text(
                'Display names are self-entered. Official staff identity and role assignments are managed by the LGU Admin Directory.',
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12,
                  color: _colors.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityCard(CommunityAdminSettingsOverview overview) {
    final sessionCount = overview.activeSessionsCount;
    final sessionSubtitle = sessionCount == 1
        ? '1 active desktop session'
        : '$sessionCount active sessions';

    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _forest.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.security_outlined,
                  color: _forest,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Account Security',
                      style: TextStyle(
                        fontFamily: 'Outfit',
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: _colors.onSurface,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Authentication and session controls',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        color: _colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Divider(height: 1, color: _colors.outlineVariant),
          ),
          // Password & Recovery inner panel
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _colors.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Password & Recovery',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: _colors.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Request a password recovery email',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13,
                    color: _colors.onSurfaceVariant,
                  ),
                ),
                if (overview.passwordResetRequestedAt != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Last requested ${formatPhtTimestamp(overview.passwordResetRequestedAt)}',
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 11,
                      color: _forest,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: _sendingReset ? null : _sendResetEmail,
                    style: FilledButton.styleFrom(
                      backgroundColor: _forest,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    icon: Icon(
                      _resetSent
                          ? Icons.check_circle_outline
                          : Icons.mail_outline,
                      size: 18,
                    ),
                    label: Text(
                      _sendingReset
                          ? 'Sending...'
                          : _resetSent
                          ? 'Reset Email Sent'
                          : 'Send Reset Email',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // Two-Factor Authentication row
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _openTwoFactorDialog,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Row(
                children: [
                  const Icon(
                    Icons.phonelink_lock_outlined,
                    color: _forest,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Two-Factor Authentication',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          overview.mfaEnabled
                              ? 'Authenticator app verification (${overview.mfaFactors.length} active)'
                              : 'Authenticator app verification',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            color: _colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _StatusBadge(
                    label: overview.mfaEnabled ? 'Enabled' : 'Not Enabled',
                    background: overview.mfaEnabled
                        ? _forest.withValues(alpha: 0.1)
                        : _colors.surfaceContainerHigh,
                    foreground: overview.mfaEnabled
                        ? _forest
                        : _colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: _colors.outlineVariant),
          // Active Sessions row
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _openSessionsDialog,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.desktop_windows_outlined,
                    color: _colors.onSurfaceVariant,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Active Sessions',
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sessionSubtitle,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            color: _colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Current',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationsCard(CommunityAdminSettingsOverview overview) {
    const items = [
      (
        key: 'new_application_alerts',
        title: 'New application alerts',
        subtitle: 'Synced preference for resident and organization requests.',
        icon: Icons.notifications_active_outlined,
      ),
      (
        key: 'manual_review_referrals',
        title: 'Manual-review referrals',
        subtitle:
            'Synced preference for flagged or inconclusive AI-assisted screenings.',
        icon: Icons.event_available_outlined,
      ),
      (
        key: 'resubmission_updates',
        title: 'Resubmission updates',
        subtitle:
            'Synced preference for corrected evidence and re-review reminders.',
        icon: Icons.manage_accounts_outlined,
      ),
    ];
    final prefs = overview.preferenceMap;

    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Notification Preferences',
                      style: TextStyle(
                        fontFamily: 'Outfit',
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: _colors.onSurface,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Real-time verification alert preferences synced to your administrator account',
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        color: _colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TextButton.icon(
                onPressed: _restoringDefaults ? null : _restoreDefaults,
                style: TextButton.styleFrom(
                  foregroundColor: _forest,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                icon: const Icon(Icons.restart_alt_rounded, size: 18),
                label: Text(
                  _restoringDefaults ? 'Restoring...' : 'Restore defaults',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Divider(height: 1, color: _colors.outlineVariant),
          ),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Divider(height: 1, color: _colors.outlineVariant),
            Padding(
              padding: EdgeInsets.only(
                top: i == 0 ? 4 : 18,
                bottom: i == items.length - 1 ? 4 : 18,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(items[i].icon, color: _forest, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          items[i].title,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: _colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          items[i].subtitle,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            color: _colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  _StitchSwitch(
                    key: ValueKey('pref-switch-${items[i].key}'),
                    value: prefs[items[i].key] ?? true,
                    busy:
                        _savingKeys.contains(items[i].key) ||
                        _restoringDefaults,
                    onChanged: (value) =>
                        _togglePreference(items[i].key, value),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildResponsibilitiesCard() {
    const items = [
      (
        title: 'Resident identity review',
        description:
            'Review appropriate ID/selfie and account eligibility evidence.',
        icon: Icons.badge_outlined,
        route: '/lgu-admin/verification/applications',
      ),
      (
        title: 'Organization accreditation',
        description:
            'Validate submitted organizational documents and representatives.',
        icon: Icons.apartment_rounded,
        route: '/lgu-admin/verification/organizations',
      ),
      (
        title: 'Manual referral decisions',
        description:
            'Assess flagged or inconclusive screening cases requiring human review.',
        icon: Icons.fact_check_outlined,
        route: '/lgu-admin/verification/history',
      ),
      (
        title: 'Decision audit history',
        description: 'Maintain accurate verification records and audit trails.',
        icon: Icons.history_rounded,
        route: '/lgu-admin/verification/audit-logs',
      ),
    ];

    return _SettingsCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Administrator Responsibilities',
            style: TextStyle(
              fontFamily: 'Outfit',
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: _colors.onSurface,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'What the Verification Administrator is assigned to oversee',
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              color: _colors.onSurfaceVariant,
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Divider(height: 1, color: _colors.outlineVariant),
          ),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            Material(
              color: _colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => context.go(items[i].route),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _colors.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _forest.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(items[i].icon, color: _forest, size: 20),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              items[i].title,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: _colors.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              items[i].description,
                              style: TextStyle(
                                fontFamily: 'Inter',
                                fontSize: 13,
                                color: _colors.onSurfaceVariant,
                                height: 1.4,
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
          ],
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: child,
    );
  }
}

class _MetadataField extends StatelessWidget {
  const _MetadataField({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: _muted,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
    this.showDot = false,
  });

  final String label;
  final Color background;
  final Color foreground;
  final IconData? icon;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: foreground),
            const SizedBox(width: 4),
          ] else if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: foreground,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StitchSwitch extends StatelessWidget {
  const _StitchSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.busy = false,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: value,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: busy ? null : () => onChanged(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeInOut,
          width: 44,
          height: 24,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? _forest : const Color(0xFFC0C9C0),
            borderRadius: BorderRadius.circular(999),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeInOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 20,
              height: 20,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x22000000),
                    blurRadius: 3,
                    offset: Offset(0, 1),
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
