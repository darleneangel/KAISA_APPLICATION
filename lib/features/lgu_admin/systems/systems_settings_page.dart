import '../shared/admin_settings_references.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'systems_settings_service.dart';

const _bgSurface = Color(0xFFF8FAF4);
const _cardSurface = Color(0xFFFFFFFF);
const _surfaceLow = Color(0xFFF2F4EF);
const _primaryForest = Color(0xFF003418);
const _successContainer = Color(0xFFDCFCE7);
const _onSuccessContainer = Color(0xFF14532D);
const _warningContainer = Color(0xFFFEF3C7);
const _onWarningContainer = Color(0xFF78350F);
const _ink = Color(0xFF191C19);
const _muted = Color(0xFF414941);
const _border = Color(0xFFD5DBD4);
const _danger = Color(0xFFBA1A1A);

/// Systems Administration Settings redesigned from Stitch:
/// - `KAISA LGU — Systems Administration Settings (Desktop)`
/// - `KAISA LGU — Edit Administrator Profile Modal (Desktop)`
/// - `KAISA LGU — Restore Default Preferences Confirmation Modal (Desktop)`
class SystemSettingsPage extends StatefulWidget {
  const SystemSettingsPage({super.key, this.unified = false, this.service});

  final bool unified;
  final SystemsSettingsService? service;

  @override
  State<SystemSettingsPage> createState() => _SystemSettingsPageState();
}

class _SystemSettingsPageState extends State<SystemSettingsPage> {
  late final SystemsSettingsService _service;
  SupabaseClient get _client => Supabase.instance.client;

  SystemsAdminSettingsOverview? _overview;
  bool _loading = true;
  bool _failed = false;
  String? _errorMessage;
  bool _savingName = false;
  bool _sendingReset = false;
  bool _resetQueued = false;
  bool _restoringDefaults = false;
  bool _savedBadgeVisible = false;
  final Set<String> _savingKeys = <String>{};

  RealtimeChannel? _realtimeChannel;
  StreamSubscription<AuthState>? _authSubscription;
  Timer? _savedBadgeTimer;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? SystemsSettingsService(_client);
    unawaited(_load());
    if (widget.service == null) {
      _subscribeRealtime();
      _authSubscription = _client.auth.onAuthStateChange.listen((event) {
        if (!mounted) return;
        if (event.event == AuthChangeEvent.userUpdated ||
            event.event == AuthChangeEvent.signedIn ||
            event.event == AuthChangeEvent.tokenRefreshed) {
          unawaited(_load(background: true));
        }
      });
    }
  }

  @override
  void dispose() {
    _savedBadgeTimer?.cancel();
    _authSubscription?.cancel();
    final channel = _realtimeChannel;
    if (channel != null) unawaited(_client.removeChannel(channel));
    super.dispose();
  }

  void _subscribeRealtime() {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final channel = _client.channel('systems-settings:$userId');
    channel.onPostgresChanges(
      event: PostgresChangeEvent.all,
      schema: 'public',
      table: 'kaisa_systems_admin_settings',
      filter: PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'user_id',
        value: userId,
      ),
      callback: (_) {
        if (mounted) unawaited(_load(background: true));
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
              : 'Could not load Systems Administration settings from the database.';
        });
      }
    }
  }

  void _showSavedFeedback(String message) {
    if (!mounted) return;
    _savedBadgeTimer?.cancel();
    setState(() => _savedBadgeVisible = true);
    _savedBadgeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _savedBadgeVisible = false);
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _primaryForest,
          content: Text(message),
        ),
      );
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _danger,
          content: Text(message),
        ),
      );
  }

  Future<void> _openEditProfileModal() async {
    final overview = _overview;
    if (overview == null || _savingName) return;

    final nextName = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => _EditProfileDialog(
        initialName: overview.fullName,
        email: overview.email,
        roleLabel: overview.roleLabel,
      ),
    );
    if (!mounted || nextName == null || nextName == overview.fullName) return;

    setState(() => _savingName = true);
    try {
      final updated = await _service.updateFullName(nextName);
      if (!mounted) return;
      setState(() => _overview = updated);
      _showSavedFeedback('Administrator profile updated.');
    } on AuthException catch (e) {
      _showError(e.message);
    } on PostgrestException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Could not update administrator profile.');
    } finally {
      if (mounted) setState(() => _savingName = false);
    }
  }

  Future<void> _sendPasswordReset() async {
    final overview = _overview;
    if (overview == null || overview.email.isEmpty || _sendingReset) return;
    setState(() => _sendingReset = true);
    try {
      final updated = await _service.requestPasswordReset(overview.email);
      if (!mounted) return;
      setState(() {
        _overview = updated;
        _resetQueued = true;
      });
      _showSavedFeedback(
        'Password reset instructions queued for ${overview.email}.',
      );
    } on AuthException catch (e) {
      _showError(e.message);
    } catch (_) {
      _showError('Could not request password reset email.');
    } finally {
      if (mounted) setState(() => _sendingReset = false);
    }
  }

  Future<void> _togglePreference(String key, bool nextValue) async {
    final overview = _overview;
    if (overview == null || _savingKeys.contains(key)) return;
    final previous = overview;

    setState(() {
      _savingKeys.add(key);
      _overview = switch (key) {
        'security_incident_updates' => overview.copyWith(
          securityIncidentUpdates: nextValue,
        ),
        'account_access_changes' => overview.copyWith(
          accountAccessChanges: nextValue,
        ),
        'role_permission_changes' => overview.copyWith(
          rolePermissionChanges: nextValue,
        ),
        'system_health_alerts' => overview.copyWith(
          systemHealthAlerts: nextValue,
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
      _showSavedFeedback('Notification preferences saved.');
    } catch (_) {
      if (!mounted) return;
      setState(() => _overview = previous);
      _showError('Could not save notification preference.');
    } finally {
      if (mounted) setState(() => _savingKeys.remove(key));
    }
  }

  Future<void> _openRestoreDefaultsModal() async {
    final overview = _overview;
    if (overview == null || _restoringDefaults) return;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 448),
          child: Container(
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 32,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 18,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: _border)),
                  ),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Restore Default Preferences?',
                          style: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                      ),
                      _modalCloseButton(
                        () => Navigator.pop(dialogContext, false),
                      ),
                    ],
                  ),
                ),

                // Body
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Your saved notification preferences in Supabase will be reset to the default Systems Administrator configuration:',
                        style: TextStyle(
                          fontSize: 14,
                          color: _ink,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: _surfaceLow,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _border),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _DefaultPrefLine('Security Incident Updates'),
                            _DefaultPrefLine('Account Access Changes'),
                            _DefaultPrefLine('Role and Permission Changes'),
                            _DefaultPrefLine(
                              'System Health Alerts',
                              last: true,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                // Footer
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  decoration: const BoxDecoration(
                    color: _surfaceLow,
                    border: Border(top: BorderSide(color: _border)),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(dialogContext, false),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _cardSurface,
                          foregroundColor: _ink,
                          side: const BorderSide(color: _border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: _primaryForest,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () => Navigator.pop(dialogContext, true),
                        child: const Text('Confirm Restore Defaults'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _restoringDefaults = true);
    try {
      final updated = await _service.restoreDefaults();
      if (!mounted) return;
      setState(() => _overview = updated);
      _showSavedFeedback('Default preferences restored in Supabase.');
    } catch (_) {
      _showError('Could not restore default preferences.');
    } finally {
      if (mounted) setState(() => _restoringDefaults = false);
    }
  }

  Widget _modalCloseButton(VoidCallback onTap) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: onTap,
    child: Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
      ),
      child: const Icon(Icons.close_rounded, size: 18, color: _muted),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _bgSurface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final padding = constraints.maxWidth < 680 ? 16.0 : 24.0;
          return SingleChildScrollView(
            padding: EdgeInsets.all(padding),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Editorial Page Header
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 16,
                      runSpacing: 10,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'KAISA / GOVERNANCE / PREFERENCES',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                                color: _muted,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Systems Administration Settings',
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                color: _ink,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Manage your administrator profile, account security actions, and persistent notification preferences.',
                              style: TextStyle(fontSize: 14, color: _muted),
                            ),
                          ],
                        ),
                        if (_savedBadgeVisible)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: _successContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.check_circle_outline_rounded,
                                  size: 15,
                                  color: _onSuccessContainer,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Preferences saved',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: _onSuccessContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    if (_loading && _overview == null)
                      Container(
                        padding: const EdgeInsets.all(48),
                        decoration: BoxDecoration(
                          color: _cardSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border),
                        ),
                        child: const Center(
                          child: CircularProgressIndicator(
                            color: _primaryForest,
                          ),
                        ),
                      )
                    else if (_failed && _overview == null)
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: _cardSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _errorMessage ??
                                  'Unable to load Systems Administration settings.',
                              style: const TextStyle(color: _ink),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: _load,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else if (_overview != null)
                      _buildSettingsContainer(_overview!),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSettingsContainer(SystemsAdminSettingsOverview overview) {
    final activeStatus = overview.accountStatus == 'Active';
    final prefs = overview.preferenceMap;
    const prefItems = [
      (
        key: 'security_incident_updates',
        title: 'Security Incident Updates',
        subtitle: 'New incident logs and status transitions',
      ),
      (
        key: 'account_access_changes',
        title: 'Account Access Changes',
        subtitle: 'Account suspensions, reactivations, and archival actions',
      ),
      (
        key: 'role_permission_changes',
        title: 'Role and Permission Changes',
        subtitle: 'Flagged RBAC inconsistencies and role updates',
      ),
      (
        key: 'system_health_alerts',
        title: 'System Health Alerts',
        subtitle: 'Degraded or unavailable service connectivity probes',
      ),
    ];
    const responsibilities = [
      (
        label: 'Account Management',
        icon: Icons.manage_accounts_outlined,
        route: '/lgu-admin/it/accounts',
      ),
      (
        label: 'Roles & Permissions',
        icon: Icons.admin_panel_settings_outlined,
        route: '/lgu-admin/it/roles',
      ),
      (
        label: 'System Health',
        icon: Icons.monitor_heart_outlined,
        route: '/lgu-admin/it/system-health',
      ),
      (
        label: 'Security Management',
        icon: Icons.shield_outlined,
        route: '/lgu-admin/it/security',
      ),
      (
        label: 'Security & Audit Logs',
        icon: Icons.history_rounded,
        route: '/lgu-admin/it/security-logs',
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Section 1: Administrator Profile
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Administrator Profile',
                          style: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Account identity and read-only role assignment',
                          style: TextStyle(fontSize: 12, color: _muted),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: _savingName ? null : _openEditProfileModal,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _cardSurface,
                        foregroundColor: _ink,
                        side: const BorderSide(color: _border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: Text(_savingName ? 'Saving...' : 'Edit Profile'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _surfaceLow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _border),
                  ),
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final cols = bounds.maxWidth >= 820
                          ? 3
                          : bounds.maxWidth >= 480
                          ? 2
                          : 1;
                      const gap = 20.0;
                      final itemW = (bounds.maxWidth - gap * (cols - 1)) / cols;
                      return Wrap(
                        spacing: gap,
                        runSpacing: 16,
                        children: [
                          SizedBox(
                            width: itemW,
                            child: _profileField(
                              'Full name',
                              overview.fullName,
                              bold: true,
                            ),
                          ),
                          SizedBox(
                            width: itemW,
                            child: _profileField(
                              'Email address',
                              overview.email,
                            ),
                          ),
                          SizedBox(
                            width: itemW,
                            child: _profileField(
                              'Administrator ID',
                              overview.userId,
                              mono: true,
                            ),
                          ),
                          SizedBox(
                            width: itemW,
                            child: _profileField(
                              'Assigned role (read-only)',
                              overview.roleLabel,
                              bold: true,
                            ),
                          ),
                          SizedBox(
                            width: itemW,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Account status',
                                  style: TextStyle(fontSize: 12, color: _muted),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: activeStatus
                                        ? _successContainer
                                        : _warningContainer,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    overview.accountStatus,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: activeStatus
                                          ? _onSuccessContainer
                                          : _onWarningContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: itemW,
                            child: _profileField(
                              'Date registered',
                              formatSystemsManilaDate(
                                overview.createdAt,
                                includeTime: false,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: itemW,
                            child: _profileField(
                              'Last successful sign-in',
                              formatSystemsManilaDate(overview.lastSignInAt),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),

          const Divider(height: 1, color: _border),

          // Section 2: Account Security
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Account Security',
                  style: TextStyle(
                    fontFamily: 'Outfit',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Password recovery and personal sign-in audit history',
                  style: TextStyle(fontSize: 12, color: _muted),
                ),
                const SizedBox(height: 16),
                const AdminPasswordRow(showRecoveryNotice: false),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Password recovery',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Send a verification reset link to ${overview.email}',
                          style: const TextStyle(fontSize: 12, color: _muted),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: _sendingReset ? null : _sendPasswordReset,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _cardSurface,
                        foregroundColor: _ink,
                        side: const BorderSide(color: _border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      icon: const Icon(Icons.mail_outline_rounded, size: 16),
                      label: Text(
                        _sendingReset
                            ? 'Sending...'
                            : 'Send Password Reset Email',
                      ),
                    ),
                  ],
                ),
                if (_resetQueued) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _successContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Password reset instructions have been queued for ${overview.email}.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: _onSuccessContainer,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Divider(height: 1, color: _border),
                ),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Recorded account activity',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Inspect your recorded sign-ins and administrative actions',
                          style: TextStyle(fontSize: 12, color: _muted),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          context.go('/lgu-admin/it/security-logs'),
                      style: TextButton.styleFrom(
                        foregroundColor: _primaryForest,
                      ),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                      iconAlignment: IconAlignment.end,
                      label: const Text(
                        'View recorded account activity',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const Divider(height: 1, color: _border),

          // Section 3: Notification Preferences
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Notification Preferences',
                          style: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Persisted to your account profile in Supabase. Email or push delivery depends on active notification channels.',
                          style: TextStyle(fontSize: 12, color: _muted),
                        ),
                      ],
                    ),
                    OutlinedButton(
                      onPressed: _restoringDefaults
                          ? null
                          : _openRestoreDefaultsModal,
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _cardSurface,
                        foregroundColor: _ink,
                        side: const BorderSide(color: _border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        _restoringDefaults
                            ? 'Restoring...'
                            : 'Restore Defaults',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Material(
                    color: _cardSurface,
                    child: Column(
                      children: [
                        for (var i = 0; i < prefItems.length; i++) ...[
                          if (i > 0) const Divider(height: 1, color: _border),
                          CheckboxListTile(
                            key: ValueKey('sys-pref-${prefItems[i].key}'),
                            value: prefs[prefItems[i].key] ?? true,
                            activeColor: _primaryForest,
                            controlAffinity: ListTileControlAffinity.trailing,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            title: Text(
                              prefItems[i].title,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _ink,
                              ),
                            ),
                            subtitle: Text(
                              prefItems[i].subtitle,
                              style: const TextStyle(
                                fontSize: 12,
                                color: _muted,
                              ),
                            ),
                            onChanged:
                                (_savingKeys.contains(prefItems[i].key) ||
                                    _restoringDefaults)
                                ? null
                                : (val) {
                                    if (val != null) {
                                      unawaited(
                                        _togglePreference(
                                          prefItems[i].key,
                                          val,
                                        ),
                                      );
                                    }
                                  },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          const Divider(height: 1, color: _border),

          // Section 4: Administrator Responsibilities
          Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Administrator Responsibilities',
                  style: TextStyle(
                    fontFamily: 'Outfit',
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Authorized modules within the Systems Administration workspace',
                  style: TextStyle(fontSize: 12, color: _muted),
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, bounds) {
                    final cols = bounds.maxWidth >= 820
                        ? 3
                        : bounds.maxWidth >= 480
                        ? 2
                        : 1;
                    const gap = 10.0;
                    final itemW = (bounds.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final item in responsibilities)
                          SizedBox(
                            width: itemW,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => context.go(item.route),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: _surfaceLow,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _border),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: 18,
                                      color: _primaryForest,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        item.label,
                                        style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _ink,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: _border),
          const Padding(
            padding: EdgeInsets.all(24),
            child: AdminSettingsReferences(),
          ),
        ],
      ),
    );
  }

  Widget _profileField(
    String label,
    String value, {
    bool bold = false,
    bool mono = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: _muted)),
        const SizedBox(height: 4),
        SelectableText(
          value,
          style: TextStyle(
            fontFamily: mono ? 'monospace' : null,
            fontSize: mono ? 12 : 14,
            fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
            color: _ink,
          ),
        ),
      ],
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({
    required this.initialName,
    required this.email,
    required this.roleLabel,
  });

  final String initialName;
  final String email;
  final String roleLabel;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _controller;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _readOnlyField(String value) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: _surfaceLow,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: _border),
    ),
    child: Text(value, style: const TextStyle(fontSize: 14, color: _muted)),
  );

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 512),
        child: Container(
          decoration: BoxDecoration(
            color: _cardSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _border),
            boxShadow: const [
              BoxShadow(
                color: Color(0x26000000),
                blurRadius: 32,
                offset: Offset(0, 12),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 18,
                ),
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: _border)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Edit Administrator Profile',
                            style: TextStyle(
                              fontFamily: 'Outfit',
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: _ink,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Update your display name. Role and authentication email remain read-only.',
                            style: TextStyle(fontSize: 12, color: _muted),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: _cardSurface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: _border),
                        ),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: _muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text.rich(
                      TextSpan(
                        text: 'Full name ',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                        ),
                        children: [
                          TextSpan(
                            text: '*',
                            style: TextStyle(color: _danger),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _controller,
                      autofocus: true,
                      maxLength: 80,
                      textCapitalization: TextCapitalization.words,
                      onChanged: (_) {
                        if (_validationError != null) {
                          setState(() => _validationError = null);
                        }
                      },
                      decoration: InputDecoration(
                        counterText: '',
                        errorText: _validationError,
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: _border),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text.rich(
                      TextSpan(
                        text: 'Email address ',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                        ),
                        children: [
                          TextSpan(
                            text: '(Managed by Authentication)',
                            style: TextStyle(
                              fontWeight: FontWeight.w400,
                              fontSize: 12,
                              color: _muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    _readOnlyField(widget.email),
                    const SizedBox(height: 16),
                    const Text.rich(
                      TextSpan(
                        text: 'Assigned role ',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                        ),
                        children: [
                          TextSpan(
                            text: '(Read-only)',
                            style: TextStyle(
                              fontWeight: FontWeight.w400,
                              fontSize: 12,
                              color: _muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    _readOnlyField(widget.roleLabel),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                decoration: const BoxDecoration(
                  color: _surfaceLow,
                  border: Border(top: BorderSide(color: _border)),
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: _cardSurface,
                        foregroundColor: _ink,
                        side: const BorderSide(color: _border),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _primaryForest,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () {
                        final trimmed = _controller.text.trim();
                        if (trimmed.length < 2 || trimmed.length > 80) {
                          setState(() {
                            _validationError =
                                'Enter a full name between 2 and 80 characters.';
                          });
                          return;
                        }
                        Navigator.pop(context, trimmed);
                      },
                      child: const Text('Save Changes'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DefaultPrefLine extends StatelessWidget {
  const _DefaultPrefLine(this.label, {this.last = false});

  final String label;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 6),
      child: Text.rich(
        TextSpan(
          text: '$label: ',
          style: const TextStyle(fontSize: 12, color: _ink),
          children: const [
            TextSpan(
              text: 'Enabled',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ],
        ),
      ),
    );
  }
}
