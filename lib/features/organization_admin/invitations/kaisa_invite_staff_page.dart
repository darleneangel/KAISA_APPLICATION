import '../../../core/search/search_query.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/organization/kaisa_organization_access.dart';

const _gold = Color(0xFFFDBC19);

class KaisaInviteStaffPage extends StatelessWidget {
  const KaisaInviteStaffPage({super.key, required this.organizationId});

  final String organizationId;

  @override
  Widget build(BuildContext context) =>
      _StaffPermissionsWorkspace(organizationId: organizationId);
}

class _StaffPermissionsWorkspace extends StatefulWidget {
  const _StaffPermissionsWorkspace({required this.organizationId});

  final String organizationId;

  @override
  State<_StaffPermissionsWorkspace> createState() =>
      _StaffPermissionsWorkspaceState();
}

class _StaffPermissionsWorkspaceState
    extends State<_StaffPermissionsWorkspace> {
  ColorScheme get _colors => Theme.of(context).colorScheme;
  Color get _onSelection =>
      _colors.brightness == Brightness.dark ? _colors.onPrimary : Colors.white;
  Color get _forest => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF00492C);
  Color get _green => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF2C6A4A);
  Color get _ink => _colors.brightness == Brightness.dark
      ? _colors.onSurface
      : const Color(0xFF151C27);
  Color get _muted => _colors.brightness == Brightness.dark
      ? _colors.onSurfaceVariant
      : const Color(0xFF56615A);
  Color get _canvas => _colors.brightness == Brightness.dark
      ? Theme.of(context).scaffoldBackgroundColor
      : const Color(0xFFF9F9FF);
  Color get _line => _colors.brightness == Brightness.dark
      ? _colors.outlineVariant
      : const Color(0xFFD3DAEA);
  Color get _softGreen => _colors.brightness == Brightness.dark
      ? _colors.primaryContainer
      : const Color(0xFFE3F5EA);
  Color get _red => _colors.brightness == Brightness.dark
      ? _colors.onErrorContainer
      : const Color(0xFFBA1A1A);
  Color get _softRed => _colors.brightness == Brightness.dark
      ? _colors.errorContainer
      : const Color(0xFFFFE5E2);

  final _search = TextEditingController();
  List<Map<String, dynamic>> _staff = [];
  List<Map<String, dynamic>> _invitations = [];
  List<Map<String, dynamic>> _audit = [];
  Map<String, dynamic>? _emailStatus;
  String _tab = 'Staff Directory';
  String _query = '';
  String? _roleFilter, _statusFilter;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _StaffPermissionsWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.organizationId != widget.organizationId) {
      _search.clear();
      _query = '';
      _roleFilter = null;
      _statusFilter = null;
      _tab = 'Staff Directory';
      _staff = [];
      _invitations = [];
      _audit = [];
      _emailStatus = null;
      _load();
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _rows(Object? value, String field) {
    if (value is! List) {
      throw FormatException('The staff workspace "$field" value is malformed.');
    }
    return value.map((row) {
      if (row is! Map) {
        throw FormatException(
          'The staff workspace "$field" contains a malformed record.',
        );
      }
      return Map<String, dynamic>.from(row);
    }).toList();
  }

  Future<void> _load({bool showSpinner = true}) async {
    final organizationId = widget.organizationId;
    final generation = ++_loadGeneration;
    if (organizationId.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Select an organization before managing staff.';
        });
      }
      return;
    }
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final access = KaisaOrganizationAccess.instance;
      final (result, emailStatus) = await (
        access.staffWorkspace(organizationId),
        access
            .staffInvitationEmailStatus(organizationId)
            .onError((_, _) => null),
      ).wait;
      if (!mounted || generation != _loadGeneration) return;
      final staff = _rows(result['staff'], 'staff');
      final invitations = _rows(result['invitations'], 'invitations');
      final audit = _rows(result['audit'], 'audit');
      setState(() {
        _staff = staff;
        _invitations = invitations;
        _audit = audit;
        _emailStatus = emailStatus;
        _error = null;
      });
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = 'Could not load staff workspace: $error');
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _runAction(
    String successMessage,
    Future<void> Function() action,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _load(showSpinner: false);
      if (!mounted) return;
      if (_error == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(successMessage)));
      }
    } catch (error) {
      if (mounted) setState(() => _error = 'The action failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _invite({String? preset}) async {
    if (_busy || _loading || _error != null || widget.organizationId.isEmpty)
      return;
    final organizationId = widget.organizationId;
    final draft = await showDialog<_InviteDraft>(
      context: context,
      barrierDismissible: !_busy,
      builder: (_) => _InviteStaffDialog(
        organizationId: organizationId,
        deliveryAvailable: _emailStatus != null,
        initialPreset: preset,
      ),
    );
    if (!mounted || draft == null || organizationId != widget.organizationId)
      return;
    await _runAction(
      'Staff invitation created.',
      () => KaisaOrganizationAccess.instance.inviteStaff(
        organizationId: organizationId,
        residentId: draft.userId,
        role: draft.role,
        designation: draft.designation,
        permissions: draft.permissions,
        note: draft.note,
      ),
    );
  }

  Future<void> _editStaff(Map<String, dynamic> staff) async {
    final userId = staff['user_id']?.toString();
    if (userId == null || userId.isEmpty) return;
    final changes = await showDialog<_StaffChanges>(
      context: context,
      builder: (_) => _EditStaffDialog(staff: staff),
    );
    if (!mounted || changes == null) return;
    await _runAction(
      'Staff permissions updated.',
      () => KaisaOrganizationAccess.instance.updateStaffPermissions(
        organizationId: widget.organizationId,
        userId: userId,
        designation: changes.designation,
        permissions: changes.permissions,
      ),
    );
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String actionLabel,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _forest,
                foregroundColor: _onSelection,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(actionLabel),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _revoke(Map<String, dynamic> staff) async {
    final userId = staff['user_id']?.toString();
    if (userId == null || userId.isEmpty) return;
    final name = _displayName(staff);
    if (!await _confirm(
      title: 'Revoke staff access?',
      message:
          '$name will lose organization staff permissions and return to Member status. This will not remove their membership.',
      actionLabel: 'Revoke access',
    )) {
      return;
    }
    await _runAction(
      'Staff access revoked.',
      () => KaisaOrganizationAccess.instance.revokeStaff(
        organizationId: widget.organizationId,
        userId: userId,
      ),
    );
  }

  Future<void> _cancelInvitation(Map<String, dynamic> invitation) async {
    final id = invitation['id']?.toString();
    if (id == null || id.isEmpty) return;
    if (!await _confirm(
      title: 'Cancel invitation?',
      message: 'The invitee will no longer be able to accept this invitation.',
      actionLabel: 'Cancel invitation',
    )) {
      return;
    }
    await _runAction(
      'Invitation cancelled.',
      () => KaisaOrganizationAccess.instance.cancelStaffInvitation(id),
    );
  }

  Future<void> _resendInvitation(Map<String, dynamic> invitation) async {
    final id = invitation['id']?.toString();
    if (id == null || id.isEmpty) return;
    if (!await _confirm(
      title: 'Resend invitation?',
      message:
          'A new invitation will be created using the previous role and permissions.',
      actionLabel: 'Resend',
    )) {
      return;
    }
    await _runAction(
      'Invitation resent.',
      () => KaisaOrganizationAccess.instance.resendStaffInvitation(id),
    );
  }

  String _displayName(Map<String, dynamic> row) {
    final name = row['full_name']?.toString().trim() ?? '';
    return name.isEmpty ? 'KAISA resident' : name;
  }

  bool _matches(Map<String, dynamic> row) {
    final value = [
      row['full_name'],
      row['email'],
      row['designation'],
      row['role'],
      row['status'],
      if (row['permissions'] case final List permissions)
        ...permissions.whereType<String>().map(_permissionLabel),
    ].whereType<Object>().join(' ').toLowerCase();
    return SearchQuery(_query).matches([value]);
  }

  Widget _header() => LayoutBuilder(
    builder: (context, constraints) {
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'KAISA / PEOPLE MANAGEMENT',
            style: TextStyle(
              color: _forest,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: .8,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Staff & Permissions',
            style: TextStyle(
              color: _ink,
              fontFamily: 'Outfit',
              fontSize: 32,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Assign staff roles, manage permissions, and track invitations.',
            style: TextStyle(color: _muted, height: 1.4),
          ),
        ],
      );
      final actions = Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _selectTab('Role Presets'),
            icon: const Icon(Icons.tune_rounded),
            label: const Text('Role Presets'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Refresh'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _forest,
              foregroundColor: _onSelection,
            ),
            onPressed: _busy || _loading || _error != null
                ? null
                : () => _invite(),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Invite staff'),
          ),
        ],
      );
      if (constraints.maxWidth < 880) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [title, const SizedBox(height: 14), actions],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: title),
          const SizedBox(width: 16),
          actions,
        ],
      );
    },
  );

  Widget _stat(
    String label,
    int value,
    IconData icon, {
    bool highlight = false,
  }) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: _colors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: _line),
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: highlight ? _gold.withValues(alpha: .22) : _softGreen,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, color: _forest),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$value',
                style: TextStyle(
                  color: _forest,
                  fontFamily: 'Outfit',
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(label, style: TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ],
    ),
  );

  void _selectTab(String tab) => setState(() {
    _tab = tab;
    _search.clear();
    _query = '';
    _roleFilter = null;
    _statusFilter = null;
  });

  Widget _tabs() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final tab in const [
        'Staff Directory',
        'Invitations',
        'Role Presets',
        'Access History',
      ])
        ChoiceChip(
          label: Text(tab),
          selected: _tab == tab,
          selectedColor: _forest,
          checkmarkColor: _onSelection,
          labelStyle: TextStyle(
            fontFamily: 'Plus Jakarta Sans',
            color: _tab == tab ? _onSelection : _ink,
          ),
          onSelected: _busy ? null : (_) => _selectTab(tab),
        ),
    ],
  );

  Widget _searchBox() => TextField(
    controller: _search,
    onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
    decoration: InputDecoration(
      hintText: 'Search by name, email, role, or status',
      prefixIcon: const Icon(Icons.search_rounded),
      filled: true,
      fillColor: _colors.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: _line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: _line),
      ),
      suffixIcon: _search.text.isEmpty
          ? null
          : IconButton(
              tooltip: 'Clear search',
              onPressed: () {
                _search.clear();
                setState(() => _query = '');
              },
              icon: const Icon(Icons.close),
            ),
    ),
  );

  Widget _recordFilters() => LayoutBuilder(
    builder: (_, bounds) {
      final isDirectory = _tab == 'Staff Directory';
      final filter = DropdownButtonFormField<String>(
        key: ValueKey(_tab),
        initialValue: (isDirectory ? _roleFilter : _statusFilter) ?? '',
        decoration: const InputDecoration(
          isDense: true,
          border: OutlineInputBorder(),
        ),
        isExpanded: true,
        items: [
          DropdownMenuItem(
            value: '',
            child: Text(isDirectory ? 'All roles' : 'All statuses'),
          ),
          if (isDirectory) ...const [
            DropdownMenuItem(value: 'Admin', child: Text('Administrator')),
            DropdownMenuItem(value: 'Officer', child: Text('Officer')),
          ] else ...const [
            DropdownMenuItem(value: 'pending', child: Text('Pending response')),
            DropdownMenuItem(
              value: 'pending_superadmin',
              child: Text('Awaiting Super Admin'),
            ),
            DropdownMenuItem(value: 'approved', child: Text('Approved')),
            DropdownMenuItem(value: 'declined', child: Text('Declined')),
            DropdownMenuItem(value: 'rejected', child: Text('Rejected')),
            DropdownMenuItem(value: 'cancelled', child: Text('Cancelled')),
            DropdownMenuItem(value: 'expired', child: Text('Expired')),
          ],
        ],
        onChanged: (value) => setState(() {
          final selection = value == '' ? null : value;
          if (isDirectory) {
            _roleFilter = selection;
          } else {
            _statusFilter = selection;
          }
        }),
      );
      return bounds.maxWidth < 540
          ? Column(children: [_searchBox(), const SizedBox(height: 10), filter])
          : Row(
              children: [
                Expanded(child: _searchBox()),
                const SizedBox(width: 12),
                SizedBox(width: 208, child: filter),
              ],
            );
    },
  );

  Widget _permissionChips(Object? value) {
    final permissions = value is List ? value.map((v) => '$v').toList() : [];
    if (permissions.isEmpty) {
      return Text(
        'No delegated permissions',
        style: TextStyle(color: _muted, fontSize: 12),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final permission in permissions)
          Chip(
            visualDensity: VisualDensity.compact,
            backgroundColor: _softGreen,
            side: BorderSide.none,
            label: Text(
              _permissionLabel(permission),
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                color: _forest,
                fontSize: 11,
              ),
            ),
          ),
      ],
    );
  }

  Widget _staffIdentity(Map<String, dynamic> staff) => Row(
    children: [
      _avatar(_displayName(staff)),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _displayName(staff),
              style: TextStyle(
                color: _ink,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            if (staff['email'] case final String email when email.isNotEmpty)
              Text(email, style: TextStyle(color: _muted, fontSize: 12)),
          ],
        ),
      ),
    ],
  );

  Widget _staffRole(Map<String, dynamic> staff) {
    final admin = staff['role'] == 'Admin';
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        _statusPill(
          admin ? 'Administrator' : '${staff['designation'] ?? 'Officer'}',
          admin
              ? (_colors.brightness == Brightness.dark
                    ? _colors.onTertiaryContainer
                    : const Color(0xFF805900))
              : _ink,
          admin
              ? (_colors.brightness == Brightness.dark
                    ? _colors.tertiaryContainer
                    : const Color(0xFFFFF1D6))
              : (_colors.brightness == Brightness.dark
                    ? _colors.surfaceContainerHigh
                    : const Color(0xFFF0F3FF)),
        ),
        _statusPill('Active', _forest, _softGreen),
      ],
    );
  }

  Widget _staffCapabilities(Map<String, dynamic> staff) =>
      staff['role'] == 'Admin'
      ? _statusPill('Administrator access', _forest, _softGreen)
      : _permissionChips(staff['permissions']);

  Widget _staffActions(Map<String, dynamic> staff) {
    if (staff['role'] == 'Admin') {
      return Text(
        'Super Admin managed',
        style: TextStyle(color: _muted, fontSize: 12),
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _editStaff(staff),
          icon: const Icon(Icons.tune_rounded, size: 16),
          label: const Text('Edit permissions'),
        ),
        TextButton.icon(
          onPressed: _busy ? null : () => _revoke(staff),
          style: TextButton.styleFrom(foregroundColor: _red),
          icon: const Icon(Icons.block, size: 16),
          label: const Text('Revoke access'),
        ),
      ],
    );
  }

  Widget _staffDirectory(List<Map<String, dynamic>> records) => LayoutBuilder(
    builder: (_, bounds) {
      if (bounds.maxWidth < 800) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final staff in records)
              _surfaceCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 10,
                  children: [
                    _staffIdentity(staff),
                    _staffRole(staff),
                    _staffCapabilities(staff),
                    _staffActions(staff),
                  ],
                ),
              ),
          ],
        );
      }
      return Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: _colors.surface,
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            ColoredBox(
              color: (_colors.brightness == Brightness.dark
                  ? _colors.surfaceContainerHigh
                  : const Color(0xFFF0F3FF)),
              child: _directoryRow([
                for (final label in const [
                  'Staff member',
                  'Role & status',
                  'Delegated capabilities',
                  'Actions',
                ])
                  Text(
                    label,
                    style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
                  ),
              ]),
            ),
            for (final staff in records) ...[
              Divider(height: 1, color: _line),
              _directoryRow([
                _staffIdentity(staff),
                _staffRole(staff),
                _staffCapabilities(staff),
                _staffActions(staff),
              ]),
            ],
          ],
        ),
      );
    },
  );

  Widget _directoryRow(List<Widget> cells) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      children: [
        Expanded(flex: 3, child: cells[0]),
        const SizedBox(width: 12),
        Expanded(flex: 2, child: cells[1]),
        const SizedBox(width: 12),
        Expanded(flex: 3, child: cells[2]),
        const SizedBox(width: 12),
        Expanded(flex: 2, child: cells[3]),
      ],
    ),
  );

  Widget _presets() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final preset in _rolePresets.entries)
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                preset.key,
                style: TextStyle(
                  fontFamily: 'Outfit',
                  color: _ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              _permissionChips(preset.value.toList()),
              OutlinedButton(
                onPressed: _busy || _loading || _error != null
                    ? null
                    : () => _invite(preset: preset.key),
                child: const Text('Use preset'),
              ),
            ],
          ),
        ),
    ],
  );

  Widget _invitationCard(Map<String, dynamic> invitation) {
    final status = '${invitation['status'] ?? 'unknown'}';
    final open = status == 'pending' || status == 'pending_superadmin';
    final canResend = const {
      'declined',
      'rejected',
      'cancelled',
      'expired',
    }.contains(status);
    final name = _displayName(invitation);
    final role = '${invitation['role'] ?? 'Officer'}';
    final email = _emailStatus?[invitation['id']];
    final deliveryLabel = switch (email) {
      'pending' => 'Email queued',
      'sent' => 'Email sent',
      'failed' => 'Email delivery failed',
      'skipped' => 'Email skipped',
      _ => null,
    };
    return _surfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _avatar(name),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${invitation['email'] ?? ''}',
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              _statusPill(
                status.replaceAll('_', ' '),
                _statusColor(status),
                _statusBackground(status),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '${invitation['designation'] ?? role} · $role',
            style: TextStyle(color: _ink, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _permissionChips(invitation['permissions']),
          if ((invitation['note']?.toString() ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${invitation['note']}',
              style: TextStyle(color: _muted, fontSize: 13),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'Created ${_date(invitation['created_at'])}'
            '${invitation['expires_at'] == null ? '' : ' · Expires ${_date(invitation['expires_at'])}'}',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          if (deliveryLabel != null) ...[
            const SizedBox(height: 8),
            _statusPill(
              deliveryLabel,
              email == 'failed' ? _red : _forest,
              email == 'failed' ? _softRed : _softGreen,
            ),
          ],
          if (open || canResend) ...[
            const Divider(height: 24),
            Wrap(
              spacing: 8,
              children: [
                if (open)
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _cancelInvitation(invitation),
                    style: TextButton.styleFrom(foregroundColor: _red),
                    icon: const Icon(Icons.cancel_outlined, size: 18),
                    label: const Text('Cancel invitation'),
                  ),
                if (canResend)
                  OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _resendInvitation(invitation),
                    icon: const Icon(Icons.send_outlined, size: 18),
                    label: const Text('Resend'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _auditCard(Map<String, dynamic> entry) {
    final details = entry['details'] is Map
        ? Map<String, dynamic>.from(entry['details'] as Map)
        : <String, dynamic>{};
    final actor = entry['actor_name']?.toString().trim();
    final target = entry['target_name']?.toString().trim();
    final action = '${entry['action'] ?? 'Staff access updated'}'.replaceAll(
      '_',
      ' ',
    );
    final detailText = [
      if (details['role'] != null) 'Role: ${details['role']}',
      if (details['from'] != null || details['to'] != null)
        'Status: ${details['from'] ?? 'new'} → ${details['to'] ?? ''}',
      if (details['designation'] != null)
        'Designation: ${details['designation']}',
      if (details['permissions'] is List)
        'Permissions: ${(details['permissions'] as List).map((value) => _permissionLabel('$value')).join(', ')}',
    ].join(' · ');
    return _surfaceCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.history_rounded, color: _green),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  action,
                  style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  '${actor == null || actor.isEmpty ? 'Organization administrator' : actor}'
                  '${target == null || target.isEmpty ? '' : ' · $target'}',
                  style: TextStyle(color: _muted, fontSize: 13),
                ),
                if (detailText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    detailText,
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          Text(
            _date(entry['created_at']),
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _surfaceCard({required Widget child}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: _colors.surface,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _line),
    ),
    child: child,
  );

  Widget _avatar(String name) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part.characters.first.toUpperCase())
        .join();
    return CircleAvatar(
      radius: 22,
      backgroundColor: _softGreen,
      child: Text(
        initials.isEmpty ? '?' : initials,
        style: TextStyle(color: _forest, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _statusPill(String label, Color foreground, Color background) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Color _statusColor(String status) => switch (status) {
    'pending' =>
      (_colors.brightness == Brightness.dark
          ? _colors.onTertiaryContainer
          : const Color(0xFF805900)),
    'pending_superadmin' =>
      (_colors.brightness == Brightness.dark
          ? _colors.onSecondaryContainer
          : const Color(0xFF335D84)),
    'approved' => _forest,
    'declined' || 'rejected' || 'cancelled' => _red,
    _ => _muted,
  };

  Color _statusBackground(String status) => switch (status) {
    'pending' =>
      (_colors.brightness == Brightness.dark
          ? _colors.tertiaryContainer
          : const Color(0xFFFFF1D6)),
    'pending_superadmin' =>
      (_colors.brightness == Brightness.dark
          ? _colors.secondaryContainer
          : const Color(0xFFE7F1FB)),
    'approved' => _softGreen,
    'declined' || 'rejected' || 'cancelled' => _softRed,
    _ =>
      (_colors.brightness == Brightness.dark
          ? _colors.surfaceContainerHigh
          : const Color(0xFFECEFED)),
  };

  String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '—';
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    final hour = (date.hour % 12 == 0 ? 12 : date.hour % 12).toString().padLeft(
      2,
      '0',
    );
    final minute = date.minute.toString().padLeft(2, '0');
    return '$month/$day/${date.year} $hour:$minute ${date.hour >= 12 ? 'PM' : 'AM'}';
  }

  Widget _empty(String message, IconData icon) => _surfaceCard(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 26),
      child: Column(
        children: [
          Icon(icon, color: _green, size: 34),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final activeStaff = _staff.where((row) => row['role'] == 'Officer').length;
    final pendingInvitations = _invitations
        .where(
          (row) =>
              row['status'] == 'pending' ||
              row['status'] == 'pending_superadmin',
        )
        .length;
    final source = switch (_tab) {
      'Invitations' => _invitations,
      'Access History' => _audit,
      _ => _staff,
    };
    final filtered = source
        .where(
          (row) =>
              _matches(row) &&
              (_roleFilter == null || row['role'] == _roleFilter) &&
              (_statusFilter == null || row['status'] == _statusFilter),
        )
        .toList();
    final hasFilter =
        _query.isNotEmpty || _roleFilter != null || _statusFilter != null;

    return ColoredBox(
      color: _canvas,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: EdgeInsets.all(constraints.maxWidth < 600 ? 16 : 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(),
                  const SizedBox(height: 22),
                  LayoutBuilder(
                    builder: (_, bounds) {
                      final columns = bounds.maxWidth >= 880
                          ? 4
                          : bounds.maxWidth >= 450
                          ? 2
                          : 1;
                      final width =
                          (bounds.maxWidth - 12 * (columns - 1)) / columns;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: width,
                            child: _stat(
                              'Active officers',
                              activeStaff,
                              Icons.groups_outlined,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: _stat(
                              'Open invitations',
                              pendingInvitations,
                              Icons.mail_outline,
                              highlight: true,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: _stat(
                              'Role presets',
                              _rolePresets.length,
                              Icons.shield_outlined,
                            ),
                          ),
                          SizedBox(
                            width: width,
                            child: _stat(
                              'Access history entries',
                              _audit.length,
                              Icons.history_rounded,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: _colors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _tabs(),
                        if (_tab == 'Staff Directory' ||
                            _tab == 'Invitations') ...[
                          const SizedBox(height: 14),
                          _recordFilters(),
                        ],
                      ],
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _softRed,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, color: _red),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(_error!, style: TextStyle(color: _red)),
                          ),
                          TextButton(
                            onPressed: _busy ? null : () => _load(),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  if (_tab == 'Staff Directory')
                    const _ScopeNote(
                      text:
                          'Only database-backed capabilities can be delegated. Administrator access remains controlled by Super Admin approval.',
                    ),
                  if (_loading)
                    Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(
                        child: CircularProgressIndicator(color: _forest),
                      ),
                    )
                  else if (_tab == 'Role Presets')
                    _presets()
                  else if (filtered.isEmpty)
                    _empty(
                      !hasFilter
                          ? switch (_tab) {
                              'Invitations' => 'There are no invitations yet.',
                              'Access History' =>
                                'No access changes have been recorded.',
                              _ => 'No staff members were found.',
                            }
                          : 'No records match your search.',
                      _tab == 'Invitations'
                          ? Icons.mail_outline
                          : _tab == 'Access History'
                          ? Icons.history_rounded
                          : Icons.groups_outlined,
                    )
                  else if (_tab == 'Staff Directory')
                    _staffDirectory(filtered)
                  else
                    for (final row in filtered)
                      if (_tab == 'Invitations')
                        _invitationCard(row)
                      else
                        _auditCard(row),
                  if (_busy)
                    LinearProgressIndicator(minHeight: 2, color: _green),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScopeNote extends StatelessWidget {
  const _ScopeNote({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final foreground = dark
        ? colors.onSecondaryContainer
        : const Color(0xFF335D84);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: dark ? colors.secondaryContainer : const Color(0xFFEAF2F8),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, color: foreground),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: TextStyle(color: foreground, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

const _rolePresets = <String, Set<String>>{
  'Event Coordinator': {KaisaOrgPermissionKeys.eventsView},
  'Attendance Officer': {KaisaOrgPermissionKeys.attendanceScan},
  'Report Officer': {
    KaisaOrgPermissionKeys.reportsView,
    KaisaOrgPermissionKeys.reportsExport,
  },
  'Profile Editor': {KaisaOrgPermissionKeys.organizationEditProfile},
};

const _permissionOptions = <_PermissionOption>[
  _PermissionOption(
    group: 'Events Management',
    label: 'View event schedule',
    key: KaisaOrgPermissionKeys.eventsView,
  ),
  _PermissionOption(
    group: 'Attendance Management',
    label: 'Scan QR passes and sync attendance',
    key: KaisaOrgPermissionKeys.attendanceScan,
  ),
  _PermissionOption(
    group: 'Reports & Exports',
    label: 'View reports',
    key: KaisaOrgPermissionKeys.reportsView,
  ),
  _PermissionOption(
    group: 'Reports & Exports',
    label: 'Export attendance records',
    key: KaisaOrgPermissionKeys.reportsExport,
  ),
  _PermissionOption(
    group: 'Organization Profile',
    label: 'Edit public profile',
    key: KaisaOrgPermissionKeys.organizationEditProfile,
  ),
];

class _PermissionOption {
  const _PermissionOption({
    required this.group,
    required this.label,
    required this.key,
  });

  final String group;
  final String label;
  final String key;
}

String _permissionLabel(String key) {
  for (final option in _permissionOptions) {
    if (option.key == key) return option.label;
  }
  return key;
}

class _InviteDraft {
  const _InviteDraft({
    required this.userId,
    required this.role,
    required this.designation,
    required this.permissions,
    required this.note,
  });

  final String userId;
  final String role;
  final String designation;
  final List<String> permissions;
  final String note;
}

class _StaffChanges {
  const _StaffChanges({required this.designation, required this.permissions});

  final String designation;
  final List<String> permissions;
}

class _InviteStaffDialog extends StatefulWidget {
  const _InviteStaffDialog({
    required this.organizationId,
    required this.deliveryAvailable,
    this.initialPreset,
  });

  final String organizationId;
  final bool deliveryAvailable;
  final String? initialPreset;

  @override
  State<_InviteStaffDialog> createState() => _InviteStaffDialogState();
}

class _InviteStaffDialogState extends State<_InviteStaffDialog> {
  ColorScheme get _colors => Theme.of(context).colorScheme;
  Color get _onSelection =>
      _colors.brightness == Brightness.dark ? _colors.onPrimary : Colors.white;
  Color get _forest => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF00492C);
  Color get _green => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF2C6A4A);
  Color get _ink => _colors.brightness == Brightness.dark
      ? _colors.onSurface
      : const Color(0xFF151C27);
  Color get _muted => _colors.brightness == Brightness.dark
      ? _colors.onSurfaceVariant
      : const Color(0xFF56615A);
  Color get _line => _colors.brightness == Brightness.dark
      ? _colors.outlineVariant
      : const Color(0xFFD3DAEA);
  Color get _red => _colors.brightness == Brightness.dark
      ? _colors.onErrorContainer
      : const Color(0xFFBA1A1A);

  final _search = TextEditingController();
  late final _designation = TextEditingController(
    text: widget.initialPreset ?? 'Officer',
  );
  final _note = TextEditingController();
  late final Set<String> _permissions = {
    ...?_rolePresets[widget.initialPreset],
  };
  Timer? _debounce;
  List<Map<String, dynamic>> _matches = [];
  Map<String, dynamic>? _selected;
  String _role = 'Officer';
  late String _preset = widget.initialPreset ?? 'Custom';
  String? _error;
  bool _searching = false;
  int _generation = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _designation.dispose();
    _note.dispose();
    super.dispose();
  }

  void _searchResidents(String query) {
    _debounce?.cancel();
    final generation = ++_generation;
    final value = query.trim();
    setState(() {
      _selected = null;
      _matches = [];
      _error = null;
      _searching = value.length >= 3;
    });
    if (value.length < 3) return;

    _debounce = Timer(const Duration(milliseconds: 320), () async {
      try {
        final results = await KaisaOrganizationAccess.instance.searchResidents(
          widget.organizationId,
          value,
        );
        if (mounted && generation == _generation) {
          setState(() {
            _matches = results;
            _searching = false;
          });
        }
      } catch (error) {
        if (mounted && generation == _generation) {
          setState(() {
            _error = 'Resident search failed: $error';
            _searching = false;
          });
        }
      }
    });
  }

  void _applyPreset(String preset) {
    final selected = _rolePresets[preset];
    setState(() {
      _preset = preset;
      if (selected != null) {
        _permissions
          ..clear()
          ..addAll(selected);
        _designation.text = preset;
      }
    });
  }

  void _togglePermission(String key, bool? selected) {
    setState(() {
      _preset = 'Custom';
      if (selected == true) {
        _permissions.add(key);
        if (key == KaisaOrgPermissionKeys.reportsExport) {
          _permissions.add(KaisaOrgPermissionKeys.reportsView);
        }
      } else {
        _permissions.remove(key);
        if (key == KaisaOrgPermissionKeys.reportsView) {
          _permissions.remove(KaisaOrgPermissionKeys.reportsExport);
        }
      }
    });
  }

  Widget _permissionControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: [
      Wrap(
        spacing: 12,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            'Permission preset',
            style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
          ),
          Text(
            '${_permissions.length} of ${_permissionOptions.length} capabilities selected',
            style: TextStyle(
              color: _forest,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final preset in ['Custom', ..._rolePresets.keys])
            ChoiceChip(
              label: Text(preset),
              selected: _preset == preset,
              selectedColor: _forest,
              checkmarkColor: _onSelection,
              labelStyle: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                color: _preset == preset ? _onSelection : _ink,
              ),
              onSelected: (selected) {
                if (selected) _applyPreset(preset);
              },
            ),
        ],
      ),
      Container(
        decoration: BoxDecoration(
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final group
                in _permissionOptions
                    .map((option) => option.group)
                    .toSet()) ...[
              if (group != _permissionOptions.first.group)
                Divider(height: 1, color: _line),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 2),
                child: Text(
                  group.toUpperCase(),
                  style: TextStyle(
                    color: _forest,
                    fontWeight: FontWeight.w700,
                    fontSize: 11,
                    letterSpacing: .6,
                  ),
                ),
              ),
              for (final option in _permissionOptions.where(
                (item) => item.group == group,
              ))
                CheckboxListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14),
                  title: Text(option.label),
                  value: _permissions.contains(option.key),
                  onChanged: (value) => _togglePermission(option.key, value),
                ),
            ],
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Row(
      children: [
        const Expanded(
          child: Text(
            'Invite Staff & Delegate Permissions',
            style: TextStyle(fontFamily: 'Outfit', fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
    content: SizedBox(
      width: 700,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Search by name, a member’s partial email, or a resident’s exact email.',
              style: TextStyle(color: _muted, height: 1.4),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _search,
              onChanged: _searchResidents,
              decoration: const InputDecoration(
                labelText: 'Find a resident',
                hintText: 'Enter at least 3 characters',
                prefixIcon: Icon(Icons.search_rounded),
                border: OutlineInputBorder(),
              ),
            ),
            if (_searching)
              Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(color: _green),
              ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: TextStyle(color: _red)),
            ],
            if (_matches.isNotEmpty) ...[
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _selected?['user_id']?.toString(),
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    _selected = _matches.firstWhere(
                      (person) => person['user_id']?.toString() == value,
                    );
                    _error = null;
                  });
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.builder(
                    primary: false,
                    shrinkWrap: true,
                    itemCount: _matches.length,
                    itemBuilder: (_, index) {
                      final person = _matches[index];
                      final email = person['member_email'] as String?;
                      final status =
                          person['blocked_reason'] as String? ??
                          (person['is_member'] == true
                              ? 'Organization member'
                              : 'Tier 2 verified');
                      return RadioListTile<String>(
                        contentPadding: EdgeInsets.zero,
                        value: person['user_id']?.toString() ?? '',
                        enabled: person['can_invite'] != false,
                        title: Text('${person['full_name'] ?? 'Resident'}'),
                        subtitle: Text(
                          [
                            if (email != null && email.isNotEmpty) email,
                            status,
                          ].join('\n'),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ] else if (!_searching &&
                _search.text.trim().length >= 3 &&
                _error == null)
              Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'No residents matched that search.',
                  style: TextStyle(color: _muted),
                ),
              ),
            const SizedBox(height: 14),
            const Divider(height: 24),
            const Text(
              'Staff assignment',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            _roleAndDesignation(),
            if (_role == 'Officer') ...[
              const SizedBox(height: 12),
              _permissionControls(),
            ] else ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: (_colors.brightness == Brightness.dark
                      ? _colors.tertiaryContainer
                      : const Color(0xFFFFF1D6)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Administrator access requires the resident’s acceptance and Super Admin approval.',
                  style: TextStyle(
                    color: (_colors.brightness == Brightness.dark
                        ? _colors.onTertiaryContainer
                        : const Color(0xFF805900)),
                    height: 1.4,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              maxLines: 3,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Invitation message (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            Text(
              widget.deliveryAvailable
                  ? 'KAISA will notify the resident and queue an email to their verified address.'
                  : 'The resident can review the invitation under Staff Invitations.',
              style: TextStyle(color: _muted, height: 1.35),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: _forest,
          foregroundColor: _onSelection,
        ),
        onPressed:
            _selected == null ||
                (_role == 'Officer' && _designation.text.trim().isEmpty)
            ? null
            : () {
                final userId = _selected?['user_id']?.toString();
                if (userId == null || userId.isEmpty) return;
                Navigator.pop(
                  context,
                  _InviteDraft(
                    userId: userId,
                    role: _role,
                    designation: _designation.text.trim(),
                    permissions: _role == 'Officer'
                        ? _permissions.toList()
                        : [],
                    note: _note.text.trim(),
                  ),
                );
              },
        icon: const Icon(Icons.send_outlined),
        label: const Text('Send invitation'),
      ),
    ],
  );

  Widget _roleAndDesignation() => LayoutBuilder(
    builder: (_, bounds) {
      final role = DropdownButtonFormField<String>(
        initialValue: _role,
        decoration: const InputDecoration(
          labelText: 'Proposed role',
          border: OutlineInputBorder(),
        ),
        items: const [
          DropdownMenuItem(value: 'Officer', child: Text('Officer')),
          DropdownMenuItem(value: 'Admin', child: Text('Administrator')),
        ],
        onChanged: (value) {
          if (value == null || _role == value) return;
          setState(() {
            _role = value;
            _permissions.clear();
            _preset = 'Custom';
            _designation.text = value == 'Admin' ? 'Administrator' : 'Officer';
          });
        },
      );
      if (_role == 'Admin') return role;
      final designation = TextField(
        controller: _designation,
        onChanged: (_) => setState(() {}),
        maxLength: 80,
        decoration: const InputDecoration(
          labelText: 'Designation',
          border: OutlineInputBorder(),
        ),
      );
      return bounds.maxWidth >= 480
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: role),
                const SizedBox(width: 12),
                Expanded(child: designation),
              ],
            )
          : Column(children: [role, const SizedBox(height: 12), designation]);
    },
  );
}

class _EditStaffDialog extends StatefulWidget {
  const _EditStaffDialog({required this.staff});
  final Map<String, dynamic> staff;

  @override
  State<_EditStaffDialog> createState() => _EditStaffDialogState();
}

class _EditStaffDialogState extends State<_EditStaffDialog> {
  ColorScheme get _colors => Theme.of(context).colorScheme;
  Color get _onSelection =>
      _colors.brightness == Brightness.dark ? _colors.onPrimary : Colors.white;
  Color get _forest => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF00492C);
  Color get _ink => _colors.brightness == Brightness.dark
      ? _colors.onSurface
      : const Color(0xFF151C27);

  late final TextEditingController _designation;
  late final Set<String> _permissions;

  @override
  void initState() {
    super.initState();
    _designation = TextEditingController(
      text: '${widget.staff['designation'] ?? 'Officer'}',
    );
    final raw = widget.staff['permissions'];
    _permissions = raw is List
        ? raw.map((permission) => '$permission').toSet()
        : {};
  }

  @override
  void dispose() {
    _designation.dispose();
    super.dispose();
  }

  void _toggle(String key, bool? selected) {
    setState(() {
      if (selected == true) {
        _permissions.add(key);
        if (key == KaisaOrgPermissionKeys.reportsExport) {
          _permissions.add(KaisaOrgPermissionKeys.reportsView);
        }
      } else {
        _permissions.remove(key);
        if (key == KaisaOrgPermissionKeys.reportsView) {
          _permissions.remove(KaisaOrgPermissionKeys.reportsExport);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Permissions · ${widget.staff['full_name'] ?? 'Officer'}'),
    content: SizedBox(
      width: 600,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _designation,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Designation'),
            ),
            for (final group
                in _permissionOptions.map((option) => option.group).toSet())
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      group,
                      style: TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  for (final option in _permissionOptions.where(
                    (item) => item.group == group,
                  ))
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(option.label),
                      value: _permissions.contains(option.key),
                      onChanged: (value) => _toggle(option.key, value),
                    ),
                ],
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: _forest,
          foregroundColor: _onSelection,
        ),
        onPressed: _designation.text.trim().isEmpty
            ? null
            : () => Navigator.pop(
                context,
                _StaffChanges(
                  designation: _designation.text.trim(),
                  permissions: _permissions.toList(),
                ),
              ),
        child: const Text('Save permissions'),
      ),
    ],
  );
}
