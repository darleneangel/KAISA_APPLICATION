import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/resident/widgets/kaisa_resident_design.dart';
import '../../features/resident/widgets/resident_collection_page.dart';
import 'kaisa_organization_access.dart';

class KaisaMyStaffInvitationsPage extends StatefulWidget {
  const KaisaMyStaffInvitationsPage({super.key, this.invitationId});

  final String? invitationId;

  @override
  State<KaisaMyStaffInvitationsPage> createState() =>
      _KaisaMyStaffInvitationsPageState();
}

class _KaisaMyStaffInvitationsPageState
    extends State<KaisaMyStaffInvitationsPage> {
  late Future<List<Map<String, dynamic>>> _invitations;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _invitations = _load(openLinkedInvitation: true);
  }

  @override
  void didUpdateWidget(covariant KaisaMyStaffInvitationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.invitationId != oldWidget.invitationId) {
      _invitations = _load(openLinkedInvitation: true);
    }
  }

  Future<List<Map<String, dynamic>>> _load({
    bool openLinkedInvitation = false,
  }) async {
    final id = widget.invitationId;
    final rows = await KaisaOrganizationAccess.instance.pendingInvitations();
    if (id != null &&
        openLinkedInvitation &&
        mounted &&
        id == widget.invitationId) {
      for (final invitation in rows) {
        if (invitation['id'] != id) continue;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              widget.invitationId == id &&
              ModalRoute.of(context)?.isCurrent == true) {
            _open(invitation);
          }
        });
        break;
      }
    }
    return rows;
  }

  Future<void> _refresh() async {
    final future = _load();
    setState(() => _invitations = future);
    try {
      await future;
    } catch (_) {
      // The page shows the retry action for this load.
    }
  }

  String _organization(Map<String, dynamic> invitation) =>
      invitation['organization_name'] as String? ?? 'Organization';

  String _role(Map<String, dynamic> invitation) =>
      invitation['role'] == 'Admin' ? 'Administrator' : 'Officer';

  bool _expired(Map<String, dynamic> invitation) {
    if (invitation['status'] != 'pending') return false;
    final expires = DateTime.tryParse(
      invitation['expires_at']?.toString() ?? '',
    );
    return expires != null && !expires.isAfter(DateTime.now());
  }

  Future<void> _open(Map<String, dynamic> invitation) async {
    if (_working) return;
    final id = invitation['id'] as String?;
    if (id == null) return;
    final pending = invitation['status'] == 'pending' && !_expired(invitation);
    final organization = _organization(invitation);
    final designation = invitation['designation'] as String?;
    final note = (invitation['note'] as String?)?.trim() ?? '';
    final expires = DateTime.tryParse(
      invitation['expires_at']?.toString() ?? '',
    );
    final permissions = (invitation['permissions'] as List? ?? const [])
        .whereType<String>()
        .map(
          (key) => switch (key) {
            KaisaOrgPermissionKeys.eventsView => 'View events',
            KaisaOrgPermissionKeys.attendanceScan => 'Scan attendance',
            KaisaOrgPermissionKeys.reportsView => 'View reports',
            KaisaOrgPermissionKeys.reportsExport => 'Export reports',
            KaisaOrgPermissionKeys.organizationEditProfile =>
              'Edit organization profile',
            _ => key,
          },
        );
    setState(() => _working = true);
    try {
      final accept = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Staff invitation'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Text(
                    organization,
                    style: KaisaTypography.heading(
                      const TextStyle(fontSize: 22),
                    ),
                  ),
                  Text('Invited as ${designation ?? _role(invitation)}'),
                  if (expires != null && pending)
                    Text(
                      'Respond by ${MaterialLocalizations.of(dialogContext).formatMediumDate(expires.toLocal())}',
                    ),
                  if (note.isNotEmpty) SelectableText(note),
                  if (permissions.isNotEmpty)
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final permission in permissions)
                          Chip(label: Text(permission)),
                      ],
                    ),
                  if (_expired(invitation))
                    const Text('This invitation has expired.')
                  else if (invitation['status'] == 'pending_superadmin')
                    const Text(
                      'You accepted this invitation. Super Admin approval is pending.',
                    )
                  else if (invitation['role'] == 'Admin')
                    const Text(
                      'Administrator access requires Super Admin approval after you accept.',
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
            if (pending) ...[
              OutlinedButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Decline'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Accept'),
              ),
            ],
          ],
        ),
      );
      if (accept == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            accept ? 'Accept this invitation?' : 'Decline this invitation?',
          ),
          content: Text(
            accept
                ? 'Are you sure you want to accept the staff invitation from $organization?'
                : 'Are you sure you want to decline the staff invitation from $organization?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(accept ? 'Confirm acceptance' : 'Confirm decline'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await KaisaOrganizationAccess.instance.respond(
        id,
        accept: accept,
      );
      _message(switch (result) {
        'pending_superadmin' =>
          'Invitation accepted. Super Admin approval is pending.',
        'approved' =>
          'Invitation accepted. Open Organization workspaces from your profile.',
        'declined' => 'Invitation declined.',
        'expired' => 'This invitation has expired.',
        _ => 'Invitation updated.',
      });
      if (mounted) await _refresh();
    } on PostgrestException catch (error) {
      _message(switch (error.message) {
        'KAISA_INVITATION_NOT_FOUND' || 'KAISA_INVITATION_NOT_PENDING' =>
          'This invitation is no longer available for a response.',
        'KAISA_TIER2_REQUIRED' =>
          'Tier 2 verification is required to accept this invitation.',
        _ => 'Unable to respond to the invitation. Try again.',
      });
      if (mounted) await _refresh();
    } catch (_) {
      _message('Unable to respond to the invitation. Try again.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _message(String message) {
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => ResidentCollectionPage(
    title: 'Staff Invitations',
    description: 'Review invitations sent to your KAISA resident account.',
    onRefresh: _refresh,
    actions: [
      TextButton.icon(
        onPressed: () => context.go('/resident/profile'),
        icon: const Icon(Icons.arrow_back),
        label: const Text('My Profile'),
      ),
    ],
    children: [
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _invitations,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          if (snapshot.hasError) {
            return ResidentCollectionNotice(
              icon: Icons.error_outline,
              title: 'Unable to load invitations',
              action: TextButton(
                onPressed: _refresh,
                child: const Text('Try again'),
              ),
            );
          }
          final rows = snapshot.data ?? const [];
          final unavailable =
              widget.invitationId != null &&
              !rows.any(
                (invitation) => invitation['id'] == widget.invitationId,
              );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (unavailable || rows.isEmpty)
                ResidentCollectionNotice(
                  icon: Icons.mark_email_read_outlined,
                  title: unavailable
                      ? 'This invitation is no longer available'
                      : 'No staff invitations',
                ),
              for (final invitation in rows)
                KaisaResidentCard(
                  child: Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.badge_outlined),
                      title: Text(_organization(invitation)),
                      subtitle: Text(
                        '${_role(invitation)} · ${_expired(invitation)
                            ? 'Expired'
                            : invitation['status'] == 'pending_superadmin'
                            ? 'Awaiting approval'
                            : 'Pending response'}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _working ? null : () => _open(invitation),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}
