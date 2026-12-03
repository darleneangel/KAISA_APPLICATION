import 'dart:async';

import 'package:flutter/material.dart';

import '../../../shared/organization/kaisa_organization_access.dart';

const _forest = Color(0xFF00301B);
const _green = Color(0xFF2C6A4A);
const _ink = Color(0xFF151C27);
const _muted = Color(0xFF56615A);
const _canvas = Color(0xFFF7F9F7);
const _line = Color(0xFFDCE5DE);
const _softGreen = Color(0xFFE7F3EA);
const _red = Color(0xFFBA1A1A);
const _softRed = Color(0xFFFFE5E2);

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
  final _search = TextEditingController();
  List<Map<String, dynamic>> _staff = [];
  List<Map<String, dynamic>> _invitations = [];
  List<Map<String, dynamic>> _audit = [];
  String _tab = 'Staff Directory';
  String _query = '';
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
      _tab = 'Staff Directory';
      _staff = [];
      _invitations = [];
      _audit = [];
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
      final result = await KaisaOrganizationAccess.instance.staffWorkspace(
        organizationId,
      );
      if (!mounted || generation != _loadGeneration) return;
      final staff = _rows(result['staff'], 'staff');
      final invitations = _rows(result['invitations'], 'invitations');
      final audit = _rows(result['audit'], 'audit');
      setState(() {
        _staff = staff;
        _invitations = invitations;
        _audit = audit;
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

  Future<void> _invite() async {
    final draft = await showDialog<_InviteDraft>(
      context: context,
      barrierDismissible: !_busy,
      builder: (_) => _InviteStaffDialog(organizationId: widget.organizationId),
    );
    if (!mounted || draft == null) return;
    await _runAction(
      'Staff invitation sent.',
      () => KaisaOrganizationAccess.instance.inviteStaff(
        organizationId: widget.organizationId,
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
              style: FilledButton.styleFrom(backgroundColor: _forest),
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
    ].whereType<Object>().join(' ').toLowerCase();
    return value.contains(_query);
  }

  Widget _header() => LayoutBuilder(
    builder: (context, constraints) {
      final title = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'KAISA / PEOPLE MANAGEMENT',
            style: TextStyle(
              color: _forest,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: .8,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Staff & Permissions',
            style: TextStyle(
              color: _ink,
              fontFamily: 'Outfit',
              fontSize: 32,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Manage organization staff, invitations, and database-enforced access.',
            style: TextStyle(color: _muted, height: 1.4),
          ),
        ],
      );
      final actions = Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _load(),
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Refresh'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: _forest),
            onPressed: _busy ? null : _invite,
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Invite staff'),
          ),
        ],
      );
      if (constraints.maxWidth < 760) {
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

  Widget _stat(String label, int value, IconData icon) => Container(
    width: 230,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _line),
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _softGreen,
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
                style: const TextStyle(
                  color: _forest,
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _tabs() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final tab in const [
        'Staff Directory',
        'Invitations',
        'Access History',
      ])
        ChoiceChip(
          label: Text(tab),
          selected: _tab == tab,
          selectedColor: _softGreen,
          onSelected: _busy
              ? null
              : (_) => setState(() {
                  _tab = tab;
                  _search.clear();
                  _query = '';
                }),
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
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _line),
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

  Widget _permissionChips(Object? value) {
    final permissions = value is List ? value.map((v) => '$v').toList() : [];
    if (permissions.isEmpty) {
      return const Text(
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
              style: const TextStyle(color: _forest, fontSize: 11),
            ),
          ),
      ],
    );
  }

  Widget _staffCard(Map<String, dynamic> staff) {
    final isAdmin = staff['role'] == 'Admin';
    return _surfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _avatar(_displayName(staff)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _displayName(staff),
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      '${staff['email'] ?? ''}',
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              _statusPill(
                isAdmin ? 'Administrator' : 'Active Officer',
                isAdmin ? const Color(0xFF805900) : _forest,
                isAdmin ? const Color(0xFFFFF1D6) : _softGreen,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '${staff['designation'] ?? staff['role'] ?? 'Officer'}',
            style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _permissionChips(staff['permissions']),
          if (!isAdmin) ...[
            const Divider(height: 24),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _editStaff(staff),
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('Edit permissions'),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : () => _revoke(staff),
                  style: TextButton.styleFrom(foregroundColor: _red),
                  icon: const Icon(Icons.person_remove_alt_1, size: 18),
                  label: const Text('Revoke access'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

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
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '${invitation['email'] ?? ''}',
                      style: const TextStyle(color: _muted, fontSize: 12),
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
            style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _permissionChips(invitation['permissions']),
          if ((invitation['note']?.toString() ?? '').trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '${invitation['note']}',
              style: const TextStyle(color: _muted, fontSize: 13),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            'Sent ${_date(invitation['created_at'])}'
            '${invitation['expires_at'] == null ? '' : ' · Expires ${_date(invitation['expires_at'])}'}',
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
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
          const Icon(Icons.history_rounded, color: _green),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  action,
                  style: const TextStyle(
                    color: _ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${actor == null || actor.isEmpty ? 'Organization administrator' : actor}'
                  '${target == null || target.isEmpty ? '' : ' · $target'}',
                  style: const TextStyle(color: _muted, fontSize: 13),
                ),
                if (detailText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    detailText,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          Text(
            _date(entry['created_at']),
            style: const TextStyle(color: _muted, fontSize: 12),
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
      color: Colors.white,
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
        style: const TextStyle(color: _forest, fontWeight: FontWeight.w700),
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
    'pending' => const Color(0xFF805900),
    'pending_superadmin' => const Color(0xFF335D84),
    'approved' => _forest,
    'declined' || 'rejected' || 'cancelled' => _red,
    _ => _muted,
  };

  Color _statusBackground(String status) => switch (status) {
    'pending' => const Color(0xFFFFF1D6),
    'pending_superadmin' => const Color(0xFFE7F1FB),
    'approved' => _softGreen,
    'declined' || 'rejected' || 'cancelled' => _softRed,
    _ => const Color(0xFFECEFED),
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
            style: const TextStyle(color: _muted),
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
    final filtered = source.where(_matches).toList();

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
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      _stat(
                        'Active officers',
                        activeStaff,
                        Icons.groups_outlined,
                      ),
                      _stat(
                        'Open invitations',
                        pendingInvitations,
                        Icons.mail_outline,
                      ),
                      _stat(
                        'Access history entries',
                        _audit.length,
                        Icons.history_rounded,
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _tabs(),
                        if (_tab != 'Access History') ...[
                          const SizedBox(height: 14),
                          _searchBox(),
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
                          const Icon(Icons.error_outline, color: _red),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(color: _red),
                            ),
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
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(
                        child: CircularProgressIndicator(color: _forest),
                      ),
                    )
                  else if (filtered.isEmpty)
                    _empty(
                      _query.isEmpty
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
                  else
                    for (final row in filtered)
                      if (_tab == 'Staff Directory')
                        _staffCard(row)
                      else if (_tab == 'Invitations')
                        _invitationCard(row)
                      else
                        _auditCard(row),
                  if (_busy)
                    const LinearProgressIndicator(minHeight: 2, color: _green),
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
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xFFEAF2F8),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      children: [
        const Icon(Icons.info_outline, color: Color(0xFF335D84)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: Color(0xFF335D84), height: 1.4),
          ),
        ),
      ],
    ),
  );
}

const _permissionOptions = <_PermissionOption>[
  _PermissionOption(
    group: 'Events Management',
    label: 'View event schedule',
    key: KaisaOrgPermissionKeys.eventsView,
  ),
  _PermissionOption(
    group: 'Attendance Management',
    label: 'Scan QR and sync check-ins',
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
  const _InviteStaffDialog({required this.organizationId});

  final String organizationId;

  @override
  State<_InviteStaffDialog> createState() => _InviteStaffDialogState();
}

class _InviteStaffDialogState extends State<_InviteStaffDialog> {
  final _search = TextEditingController();
  final _designation = TextEditingController(text: 'Officer');
  final _note = TextEditingController();
  final Set<String> _permissions = {};
  Timer? _debounce;
  List<Map<String, dynamic>> _matches = [];
  Map<String, dynamic>? _selected;
  String _role = 'Officer';
  String _preset = 'Custom';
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

  void _applyPreset(String? preset) {
    if (preset == null) return;
    final selected = switch (preset) {
      'Event Coordinator' => {KaisaOrgPermissionKeys.eventsView},
      'Attendance Officer' => {KaisaOrgPermissionKeys.attendanceScan},
      'Report Officer' => {
        KaisaOrgPermissionKeys.reportsView,
        KaisaOrgPermissionKeys.reportsExport,
      },
      'Profile Editor' => {KaisaOrgPermissionKeys.organizationEditProfile},
      _ => <String>{},
    };
    setState(() {
      _preset = preset;
      _permissions
        ..clear()
        ..addAll(selected);
      if (preset != 'Custom') _designation.text = preset;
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
    children: [
      DropdownButtonFormField<String>(
        initialValue: _preset,
        decoration: const InputDecoration(labelText: 'Permission preset'),
        items:
            const [
              'Custom',
              'Event Coordinator',
              'Attendance Officer',
              'Report Officer',
              'Profile Editor',
            ].map((value) {
              return DropdownMenuItem(value: value, child: Text(value));
            }).toList(),
        onChanged: _applyPreset,
      ),
      const SizedBox(height: 8),
      for (final group
          in _permissionOptions.map((option) => option.group).toSet())
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                group,
                style: const TextStyle(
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
                onChanged: (value) => _togglePermission(option.key, value),
              ),
          ],
        ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Invite staff'),
    content: SizedBox(
      width: 620,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Search verified Tier 2 residents by name or exact email. Email addresses are not displayed in suggestions.',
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
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(color: _green),
              ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: const TextStyle(color: _red)),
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
                child: Column(
                  children: [
                    for (final person in _matches)
                      RadioListTile<String>(
                        contentPadding: EdgeInsets.zero,
                        value: person['user_id']?.toString() ?? '',
                        title: Text('${person['full_name'] ?? 'Resident'}'),
                        subtitle: const Text('Tier 2 · Verified'),
                      ),
                  ],
                ),
              ),
            ] else if (!_searching &&
                _search.text.trim().length >= 3 &&
                _error == null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'No eligible residents matched that search.',
                  style: TextStyle(color: _muted),
                ),
              ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Proposed role'),
              items: const [
                DropdownMenuItem(value: 'Officer', child: Text('Officer')),
                DropdownMenuItem(value: 'Admin', child: Text('Administrator')),
              ],
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  _role = value;
                  if (value == 'Admin') {
                    _permissions.clear();
                    _preset = 'Custom';
                    _designation.text = 'Administrator';
                  } else {
                    _designation.text = 'Officer';
                  }
                });
              },
            ),
            if (_role == 'Officer') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _designation,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Designation'),
              ),
              _permissionControls(),
            ] else ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1D6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'Administrator access is not granted automatically. The resident must accept and a Super Admin must approve the role.',
                  style: TextStyle(color: Color(0xFF805900), height: 1.4),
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
        style: FilledButton.styleFrom(backgroundColor: _forest),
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
}

class _EditStaffDialog extends StatefulWidget {
  const _EditStaffDialog({required this.staff});
  final Map<String, dynamic> staff;

  @override
  State<_EditStaffDialog> createState() => _EditStaffDialogState();
}

class _EditStaffDialogState extends State<_EditStaffDialog> {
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
                      style: const TextStyle(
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
        style: FilledButton.styleFrom(backgroundColor: _forest),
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
