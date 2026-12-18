import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';

const _bgSurface = Color(0xFFF8FAF4);
const _cardSurface = Color(0xFFFFFFFF);
const _surfaceLow = Color(0xFFF2F4EF);
const _surfaceContainer = Color(0xFFECEFE9);
const _primaryForest = Color(0xFF003418);
const _secondaryContainer = Color(0xFFCDE6CF);
const _onSecondaryContainer = Color(0xFF16512D);
const _success = Color(0xFF15803D);
const _successContainer = Color(0xFFDCFCE7);
const _onSuccessContainer = Color(0xFF14532D);
const _accentContainer = Color(0xFFFEF3C7);
const _onAccentContainer = Color(0xFF78350F);
const _ink = Color(0xFF191C19);
const _muted = Color(0xFF414941);
const _border = Color(0xFFD5DBD4);
const _danger = Color(0xFFBA1A1A);

class _RoleMeta {
  const _RoleMeta({
    required this.key,
    required this.title,
    required this.description,
    required this.scope,
    required this.restrictions,
  });

  final String key;
  final String title;
  final String description;
  final String scope;
  final List<String> restrictions;
}

/// Systems Administrator — Roles & Permissions, redesigned to match the Stitch
/// `KAISA LGU — Roles & Permissions` and `Role Permission Details Modal` specs
/// while preserving live `kaisa_systems_roles_permissions` RPC data and RBAC checks.
class RolesPermissionsPage extends StatefulWidget {
  const RolesPermissionsPage({super.key, this.loadOverview});

  final Future<Map<String, dynamic>> Function()? loadOverview;

  @override
  State<RolesPermissionsPage> createState() => _RolesPermissionsPageState();
}

class _RolesPermissionsPageState extends State<RolesPermissionsPage> {
  static const _roles = <_RoleMeta>[
    _RoleMeta(
      key: 'lgu_verification_admin',
      title: 'Community Affairs Superadmin',
      description:
          'Manages resident identity verification, resident directory oversight, and organization accreditation.',
      scope: 'Community Affairs Workspace',
      restrictions: [
        'Cannot modify system RBAC policies or LGU role assignments',
        'Cannot access Systems health or security incident logs',
        'Cannot publish Operations-only event announcements',
      ],
    ),
    _RoleMeta(
      key: 'lgu_operations_admin',
      title: 'Operations Superadmin',
      description:
          'Oversees community organizations, event execution, resident attendance check-ins, and official LGU announcements.',
      scope: 'Operations Workspace',
      restrictions: [
        'Cannot verify residents or accredit organizations',
        'Cannot suspend or archive administrator accounts',
        'Cannot modify RBAC policies or roles',
        'Cannot access Systems or Security logs',
      ],
    ),
    _RoleMeta(
      key: 'lgu_it_admin',
      title: 'Systems Superadmin',
      description:
          'Administers account access, RBAC validation, system health, and security governance.',
      scope: 'Systems & Governance',
      restrictions: [
        'Cannot review resident identity documents or selfie evidence',
        'Cannot approve or reject organization accreditations',
        'Read-only RBAC matrix; backend claims govern access',
      ],
    ),
  ];

  static const _matrixRoles = [
    'lgu_verification_admin',
    'lgu_operations_admin',
    'lgu_it_admin',
  ];

  StreamSubscription<AuthState>? _subscription;
  DatabaseReconciler? _sync;
  String? _roleFilter;
  Map<String, dynamic>? _data;
  bool _loading = true;
  String? _error;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    if (widget.loadOverview == null) {
      final client = Supabase.instance.client;
      _sync = DatabaseReconciler(
        client: client,
        tables: const {
          'kaisa_entitlements': null,
          'kaisa_organization_memberships': null,
        },
        visible: () => mounted && (ModalRoute.isCurrentOf(context) ?? false),
        refresh: () async {
          if (!_loading) await _load();
        },
      );
      _subscription = client.auth.onAuthStateChange.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _request++;
    _subscription?.cancel();
    _sync?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request = ++_request;
    setState(() {
      _data = null;
      _loading = true;
      _error = null;
    });
    try {
      final loader = widget.loadOverview;
      final client = loader == null ? Supabase.instance.client : null;
      final uid = client?.auth.currentUser?.id;
      final data =
          await (loader != null
                  ? loader()
                  : client!.rpc<Map<String, dynamic>>(
                      'kaisa_systems_roles_permissions',
                    ))
              .timeout(const Duration(seconds: 30));
      if (!mounted || request != _request) return;
      if (client != null &&
          (uid == null || client.auth.currentUser?.id != uid)) {
        throw StateError('Account changed');
      }
      if (data['lgu_roles'] is! List ||
          data['membership_roles'] is! List ||
          data['staff_grants'] is! List ||
          data['lgu_assigned'] is! num ||
          data['role_mismatches'] is! num ||
          data['staff_grant_total'] is! num) {
        throw const FormatException('Invalid role overview');
      }
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _data = null;
        _loading = false;
        _error =
            'Unable to load role assignments. Check your Systems access and connection.';
      });
    }
  }

  List<Map<String, dynamic>> _rows(String key) => (_data?[key] as List? ?? [])
      .map((r) => Map<String, dynamic>.from(r as Map))
      .toList();

  String _count(Object? value) => value is num ? value.toString() : '—';

  _RoleMeta? _metaFor(Object? key) =>
      _roles.where((role) => role.key == key).firstOrNull;

  String _roleName(Object? key) =>
      _metaFor(key)?.title ??
      (key?.toString().isNotEmpty == true ? '$key' : 'No LGU role');

  void _openRoleDetails(Map<String, dynamic> role) {
    final key = role['role_key']?.toString() ?? '';
    final meta = _metaFor(key);
    final evidence = _rows('permission_matrix')
        .where((entry) => entry['role_key'] == key && entry['verified'] == true)
        .toList();
    final assigned = _count(role['assigned']);
    final suspended = _count(role['suspended']);
    final scope = meta?.scope ?? 'LGU Workspace';
    final description =
        meta?.description ??
        'LGU administrative role governed by backend authorization policies.';
    final restrictions =
        meta?.restrictions ??
        const [
          'Account restrictions and endpoint-specific checks still apply.',
          'Organization permissions are evaluated separately.',
        ];

    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 672),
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
                // Modal Header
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
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: _secondaryContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.admin_panel_settings_outlined,
                          color: _onSecondaryContainer,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  _roleName(key),
                                  style: const TextStyle(
                                    fontFamily: 'Outfit',
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                    color: _ink,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _surfaceContainer,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'Read-only policy',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: _muted,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$assigned assigned accounts · $suspended suspended · $scope',
                              style: const TextStyle(
                                fontSize: 12,
                                color: _muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => Navigator.pop(dialogContext),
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

                // Modal Body
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Role Description Box
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: _surfaceLow,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: _border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ROLE DESCRIPTION',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.4,
                                  color: _muted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                description,
                                style: const TextStyle(
                                  fontSize: 14,
                                  height: 1.45,
                                  color: _ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        // Authorized Modules
                        const Text(
                          'AUTHORIZED MODULES',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                            color: _muted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (evidence.isEmpty)
                          const Text(
                            'Reviewed permission evidence is unavailable for this role.',
                            style: TextStyle(fontSize: 13, color: _muted),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final entry in evidence)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _successContainer,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${entry['label']}',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: _onSuccessContainer,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        const SizedBox(height: 20),

                        // Effective Permissions & Access Restrictions 2-Col Grid
                        LayoutBuilder(
                          builder: (context, bounds) {
                            final twoCols = bounds.maxWidth >= 520;
                            final effectiveBox = _modalInfoCard(
                              title: 'Effective Permissions',
                              children: [
                                if (evidence.isEmpty)
                                  _checkLine(
                                    '$assigned assigned accounts · $suspended suspended',
                                  )
                                else
                                  for (final entry in evidence)
                                    _checkLine(
                                      '${entry['label']}: ${entry['note']} (${entry['source']})',
                                    ),
                              ],
                            );
                            final restrictionsBox = _modalInfoCard(
                              title: 'Access Restrictions',
                              children: [
                                for (final item in restrictions)
                                  _dashLine(item),
                              ],
                            );
                            if (twoCols) {
                              return IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: effectiveBox),
                                    const SizedBox(width: 16),
                                    Expanded(child: restrictionsBox),
                                  ],
                                ),
                              );
                            }
                            return Column(
                              children: [
                                effectiveBox,
                                const SizedBox(height: 12),
                                restrictionsBox,
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),

                // Modal Footer
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  decoration: const BoxDecoration(
                    color: _surfaceLow,
                    border: Border(top: BorderSide(color: _border)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _cardSurface,
                          foregroundColor: _ink,
                          side: const BorderSide(color: _border),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 11,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text(
                          'Close',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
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
    );
  }

  void _inspectInconsistency(Map<String, dynamic> row) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Container(
            decoration: BoxDecoration(
              color: _cardSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _border),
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
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: _accentContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.warning_amber_rounded,
                          color: _onAccentContainer,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Text(
                          'Access Inconsistency Details',
                          style: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => Navigator.pop(dialogContext),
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
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _modalInfoCard(
                          title: 'Account Information',
                          children: [
                            Text(
                              '${row['account'] ?? 'Name unavailable'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: _ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${row['email'] ?? 'Email unavailable'}',
                              style: const TextStyle(
                                fontSize: 13,
                                color: _muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _modalInfoCard(
                          title: 'Conflicting Role Assignments',
                          children: [
                            Text(
                              _roleName(row['role_key']),
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: _ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Administrator flag: ${row['administrator_flag'] == true ? 'Enabled' : 'Absent or disabled'}',
                              style: const TextStyle(
                                fontSize: 13,
                                color: _muted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        _modalInfoCard(
                          title: 'Detected Issue',
                          children: [
                            Text(
                              '${row['issue']}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: _ink,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'No historical detection timestamp is recorded.',
                              style: TextStyle(fontSize: 12, color: _muted),
                            ),
                          ],
                        ),
                      ],
                    ),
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
                        onPressed: () => Navigator.pop(dialogContext),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _cardSurface,
                          foregroundColor: _ink,
                          side: const BorderSide(color: _border),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text('Close'),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: _primaryForest,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        onPressed: () {
                          Navigator.pop(dialogContext);
                          context.push('/lgu-admin/it/accounts');
                        },
                        child: const Text('Open in Account Management'),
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
  }

  Widget _modalInfoCard({
    required String title,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title.toUpperCase(),
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: _muted,
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _checkLine(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '✓',
          style: TextStyle(
            color: _success,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13, color: _ink, height: 1.4),
          ),
        ),
      ],
    ),
  );

  Widget _dashLine(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '—',
          style: TextStyle(
            color: _muted,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13, color: _muted, height: 1.4),
          ),
        ),
      ],
    ),
  );

  Widget _stitchSection({
    required String title,
    required String subtitle,
    Widget? trailing,
    required Widget child,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, bounds) => SizedBox(
              width: bounds.maxWidth,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 10,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontFamily: 'Outfit',
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(fontSize: 12, color: _muted),
                      ),
                    ],
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }

  Widget _stitchTable({
    required List<({String label, TextAlign align})> columns,
    required List<List<Widget>> rows,
    double minWidth = 680,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, bounds) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: bounds.maxWidth < minWidth ? minWidth : bounds.maxWidth,
            child: Table(
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              border: const TableBorder(
                horizontalInside: BorderSide(color: _border),
              ),
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: _surfaceLow),
                  children: [
                    for (final col in columns)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Text(
                          col.label,
                          textAlign: col.align,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                            color: _muted,
                          ),
                        ),
                      ),
                  ],
                ),
                for (final row in rows)
                  TableRow(
                    children: [
                      for (final cell in row)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: cell,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _summaryMetrics(double width) {
    final cards = [
      _metricCard(
        'LGU role assignments',
        _data?['lgu_assigned'],
        Icons.groups_outlined,
        _primaryForest,
      ),
      _metricCard(
        'Role metadata mismatches',
        _data?['role_mismatches'],
        Icons.warning_amber_outlined,
        _onAccentContainer,
      ),
      _metricCard(
        'Recorded staff grants',
        _data?['staff_grant_total'],
        Icons.key_outlined,
        _success,
      ),
    ];
    final cols = width >= 920
        ? 3
        : width >= 600
        ? 2
        : 1;
    final cardWidth = (width - (cols - 1) * 16) / cols;
    return Wrap(
      spacing: 16,
      runSpacing: 16,
      children: [
        for (final card in cards) SizedBox(width: cardWidth, child: card),
      ],
    );
  }

  Widget _metricCard(
    String label,
    Object? value,
    IconData icon,
    Color iconColor,
  ) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: _surfaceLow,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _count(value),
                  style: const TextStyle(
                    fontFamily: 'Outfit',
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _roleSections() {
    final roles = _rows('lgu_roles');
    final displayed = roles
        .where((r) => _roleFilter == null || r['role_key'] == _roleFilter)
        .toList();
    final evidence = _rows('permission_matrix');
    final findings = _rows('inconsistencies')
        .where((r) => _roleFilter == null || r['role_key'] == _roleFilter)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Roles overview
        _stitchSection(
          title: 'Roles overview',
          subtitle:
              'System-defined primary roles and current account assignments',
          trailing: SizedBox(
            width: 240,
            child: DropdownButtonFormField<String>(
              key: ValueKey(_roleFilter),
              initialValue: _roleFilter ?? '',
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'LGU role',
                isDense: true,
                filled: true,
                fillColor: _surfaceLow,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: _border),
                ),
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('All LGU roles')),
                for (final r in roles)
                  DropdownMenuItem(
                    value: r['role_key'] as String,
                    child: Text(
                      _roleName(r['role_key']),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) =>
                  setState(() => _roleFilter = value == '' ? null : value),
            ),
          ),
          child: _stitchTable(
            columns: const [
              (label: 'Role Name', align: TextAlign.left),
              (label: 'Description', align: TextAlign.left),
              (label: 'Assigned Accounts', align: TextAlign.right),
              (label: 'Access Scope', align: TextAlign.left),
              (label: 'Actions', align: TextAlign.right),
            ],
            rows: [
              for (final row in displayed)
                [
                  Text(
                    _roleName(row['role_key']),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _ink,
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _metaFor(row['role_key'])?.description ??
                            'Department administrator role',
                        style: const TextStyle(fontSize: 12, color: _muted),
                      ),
                      if ((row['suspended'] as num? ?? 0) > 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          '${_count(row['suspended'])} suspended',
                          style: const TextStyle(
                            fontSize: 11,
                            color: _onAccentContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    _count(row['assigned']),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: _ink,
                    ),
                  ),
                  Text(
                    _metaFor(row['role_key'])?.scope ??
                        'LGU · Department assignment',
                    style: const TextStyle(fontSize: 12, color: _ink),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => _openRoleDetails(row),
                      style: TextButton.styleFrom(
                        foregroundColor: _primaryForest,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      child: const Text(
                        'View Permissions',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
            ],
          ),
        ),
        const SizedBox(height: 24),

        // 2. Role permission matrix
        _stitchSection(
          title: 'Role permission matrix',
          subtitle:
              'Server-side RLS and RBAC authorization across administrative departments',
          trailing: const Text(
            '✓ Granted · — Unavailable',
            style: TextStyle(fontSize: 12, color: _muted),
          ),
          child: evidence.isEmpty
              ? const Text(
                  'Reviewed backend permission evidence requires the database update.',
                  style: TextStyle(fontSize: 13, color: _muted),
                )
              : _stitchTable(
                  columns: const [
                    (label: 'Module / Capability', align: TextAlign.left),
                    (label: 'Community Affairs', align: TextAlign.center),
                    (label: 'Operations', align: TextAlign.center),
                    (label: 'Systems Administration', align: TextAlign.center),
                  ],
                  rows: [
                    for (final item in evidence)
                      [
                        Text(
                          '${item['label']}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _ink,
                          ),
                        ),
                        for (final key in _matrixRoles)
                          Center(
                            child: item['verified'] != true
                                ? const Text(
                                    'Unverified',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: _muted,
                                    ),
                                  )
                                : item['role_key'] == key
                                ? const Text(
                                    '✓',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: _success,
                                    ),
                                  )
                                : const Text(
                                    '—',
                                    style: TextStyle(
                                      fontSize: 14,
                                      color: _muted,
                                    ),
                                  ),
                          ),
                      ],
                  ],
                ),
        ),
        const SizedBox(height: 24),

        // 3. Access inconsistencies
        _stitchSection(
          title: 'Access inconsistencies',
          subtitle:
              'Accounts with conflicting role claims or orphaned departmental assignments',
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: _accentContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '${findings.length} flagged account${findings.length == 1 ? '' : 's'}',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: _onAccentContainer,
              ),
            ),
          ),
          child: findings.isEmpty
              ? Text(
                  _data?['role_mismatches'] == 0
                      ? 'No LGU role metadata inconsistencies detected.'
                      : _data?['inconsistencies'] is List
                      ? 'No inconsistencies match this filter.'
                      : 'Detailed findings require the database update.',
                  style: const TextStyle(fontSize: 13, color: _muted),
                )
              : _stitchTable(
                  columns: const [
                    (label: 'Account', align: TextAlign.left),
                    (label: 'Current Role', align: TextAlign.left),
                    (label: 'Detected Inconsistency', align: TextAlign.left),
                    (label: 'Date Detected', align: TextAlign.left),
                    (label: 'Details', align: TextAlign.right),
                  ],
                  rows: [
                    for (final row in findings)
                      [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${row['account'] ?? 'Unavailable'}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _ink,
                              ),
                            ),
                            if ((row['email']?.toString() ?? '').isNotEmpty)
                              Text(
                                '${row['email']}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: _muted,
                                ),
                              ),
                          ],
                        ),
                        Text(
                          _roleName(row['role_key']),
                          style: const TextStyle(fontSize: 12, color: _ink),
                        ),
                        Text(
                          '${row['issue']}',
                          style: const TextStyle(fontSize: 12, color: _muted),
                        ),
                        const Text(
                          'Not recorded',
                          style: TextStyle(fontSize: 12, color: _muted),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => _inspectInconsistency(row),
                            style: TextButton.styleFrom(
                              foregroundColor: _primaryForest,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                            ),
                            child: const Text(
                              'Inspect',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                  ],
                ),
        ),

        if (_rows('scoped_evidence').isNotEmpty) ...[
          const SizedBox(height: 24),
          _stitchSection(
            title: 'Organization and resident access checks',
            subtitle:
                'Additional scoped authorization checks returned by the backend',
            child: Column(
              children: [
                for (final entry in _rows('scoped_evidence'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _surfaceLow,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${entry['label']}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _ink,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            entry['verified'] == true
                                ? '${entry['note']} · ${entry['source']}'
                                : 'Unverified in the current database configuration.',
                            style: const TextStyle(fontSize: 12, color: _muted),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _aggregateTable({
    required String title,
    required String explanation,
    required String empty,
    required List<String> labels,
    required List<String> keys,
    required List<Map<String, dynamic>> rows,
  }) {
    return _stitchSection(
      title: title,
      subtitle: explanation,
      child: rows.isEmpty
          ? Text(empty, style: const TextStyle(fontSize: 13, color: _muted))
          : _stitchTable(
              minWidth: 520,
              columns: [
                for (var i = 0; i < labels.length; i++)
                  (
                    label: labels[i],
                    align: i > 0 ? TextAlign.right : TextAlign.left,
                  ),
              ],
              rows: [
                for (final row in rows)
                  [
                    for (var i = 0; i < keys.length; i++)
                      Text(
                        row[keys[i]]?.toString() ?? '—',
                        textAlign: i > 0 ? TextAlign.right : TextAlign.left,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: i == 0
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: _ink,
                        ),
                      ),
                  ],
              ],
            ),
    );
  }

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
                      runSpacing: 12,
                      children: [
                        const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'KAISA / ACCESS MANAGEMENT / RBAC',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.4,
                                color: _muted,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Roles & Permissions',
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                                color: _ink,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Monitor role-based access control, server-side authorization boundaries, and account permission consistency.',
                              style: TextStyle(fontSize: 14, color: _muted),
                            ),
                          ],
                        ),
                        OutlinedButton.icon(
                          onPressed: _loading ? null : _load,
                          style: OutlinedButton.styleFrom(
                            backgroundColor: _cardSurface,
                            foregroundColor: _ink,
                            side: const BorderSide(color: _border),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const Text(
                            'Refresh',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    if (_loading)
                      const LinearProgressIndicator(color: _primaryForest)
                    else if (_error != null)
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
                            Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: _danger,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(color: _ink),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: _load,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      LayoutBuilder(
                        builder: (context, metricBounds) =>
                            _summaryMetrics(metricBounds.maxWidth),
                      ),
                      const SizedBox(height: 24),
                      _roleSections(),
                      const SizedBox(height: 24),
                      _aggregateTable(
                        title: 'Organization membership roles',
                        explanation:
                            'Approved membership records for existing accounts. One account may belong to multiple organizations.',
                        empty: 'No approved membership records.',
                        labels: const [
                          'Role',
                          'Assignments',
                          'Accounts',
                          'Organizations',
                        ],
                        keys: const [
                          'role',
                          'assignments',
                          'accounts',
                          'organizations',
                        ],
                        rows: _rows('membership_roles'),
                      ),
                      const SizedBox(height: 24),
                      _aggregateTable(
                        title: 'Organization staff permission grants',
                        explanation:
                            'Recorded grants per permission key. These are not LGU privileges or a guarantee of effective access.',
                        empty: 'No organization staff grants recorded.',
                        labels: const [
                          'Permission key',
                          'Grants',
                          'Accounts',
                          'Organizations',
                        ],
                        keys: const [
                          'permission_key',
                          'grants',
                          'accounts',
                          'organizations',
                        ],
                        rows: _rows('staff_grants'),
                      ),
                      const SizedBox(height: 16),
                      const Text(
                        'Read-only review. Administrator role changes and organization staff grants are not modified here.',
                        style: TextStyle(fontSize: 12, color: _muted),
                      ),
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
}
