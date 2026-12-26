import '../../../core/widgets/action_reason.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/search/search_query.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/database_reconciler.dart';
import '../../../shared/models/organization_membership_model.dart';
import '../../../shared/repositories/membership_intake_repository.dart';
import '../../../shared/repositories/organization_membership_repository.dart';
import 'membership_requirements_dialog.dart';

/// Embedded in the existing Organization Admin shell; no second Scaffold.
class OrganizationMembersPage extends StatefulWidget {
  final String organizationId;

  const OrganizationMembersPage({super.key, required this.organizationId});

  @override
  State<OrganizationMembersPage> createState() =>
      _OrganizationMembersPageState();
}

enum _Workspace { requests, directory, history, requirements }

enum _HistoryFilter { all, approved, rejected, withdrawn }

enum _Sort { recent, oldest, name }

enum _Decision { approve, reject, followUp }

class _MemberRecord {
  final String id, residentId, residentName, residentEmail;
  final DateTime requestedAt;
  final DateTime? reviewedAt;
  final MembershipStatus status;
  final MembershipIntake? intake;

  const _MemberRecord({
    required this.id,
    required this.residentId,
    required this.residentName,
    required this.residentEmail,
    required this.requestedAt,
    required this.status,
    this.reviewedAt,
    this.intake,
  });

  factory _MemberRecord.fromMembership(
    OrganizationMembership m,
    MembershipIntake? intake,
  ) => _MemberRecord(
    id: m.id,
    residentId: m.residentId,
    residentName: m.residentName,
    residentEmail: m.residentEmail,
    requestedAt: m.requestedAt,
    reviewedAt: m.reviewedAt,
    status: m.status,
    intake: intake,
  );
}

class _OrganizationMembersPageState extends State<OrganizationMembersPage> {
  ColorScheme get _colors => Theme.of(context).colorScheme;

  Color get forest => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF00301B);
  Color get green => _colors.brightness == Brightness.dark
      ? _colors.primary
      : const Color(0xFF2C6A4A);
  Color get ink => _colors.brightness == Brightness.dark
      ? _colors.onSurface
      : const Color(0xFF151C27);
  Color get muted => _colors.brightness == Brightness.dark
      ? _colors.onSurfaceVariant
      : const Color(0xFF526259);
  Color get canvas => _colors.brightness == Brightness.dark
      ? Theme.of(context).scaffoldBackgroundColor
      : const Color(0xFFF9F9FF);
  Color get soft => _colors.brightness == Brightness.dark
      ? _colors.surfaceContainerHigh
      : const Color(0xFFF0F3FF);
  Color get line => _colors.brightness == Brightness.dark
      ? _colors.outlineVariant
      : const Color(0xFFD3DAEA);
  Color get red => _colors.brightness == Brightness.dark
      ? _colors.onErrorContainer
      : const Color(0xFFBA1A1A);
  Color get amber => _colors.brightness == Brightness.dark
      ? _colors.onTertiaryContainer
      : const Color(0xFF7B5900);
  static const pageSize = 8;

  final repository = OrganizationMembershipRepository.instance;
  final intakeRepository = const MembershipIntakeRepository();
  final searchController = TextEditingController();
  late Future<List<_MemberRecord>> _recordsFuture;
  DatabaseReconciler? _reconciler;
  _Workspace workspace = _Workspace.requests;
  _HistoryFilter historyFilter = _HistoryFilter.all;
  _Sort sort = _Sort.recent;
  int page = 0;
  bool reviewing = false, exporting = false, editing = false;

  @override
  void initState() {
    super.initState();
    _recordsFuture = _loadRecords();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant OrganizationMembersPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.organizationId != widget.organizationId) {
      searchController.clear();
      workspace = _Workspace.requests;
      historyFilter = _HistoryFilter.all;
      sort = _Sort.recent;
      page = 0;
      _recordsFuture = _loadRecords();
      _subscribe();
    }
  }

  void _subscribe() {
    _reconciler?.dispose();
    final id = widget.organizationId.trim();
    if (id.isEmpty) return;
    _reconciler = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: {
        'kaisa_organization_memberships': PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'organization_id',
          value: id,
        ),
      },
      refresh: () async {
        if (reviewing || editing || exporting) return;
        final next = _loadRecords();
        try {
          await next;
        } catch (_) {
          /* FutureBuilder displays the failed fetch. */
        }
        if (mounted && widget.organizationId.trim() == id) {
          setState(() => _recordsFuture = next);
        }
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  Future<List<_MemberRecord>> _loadRecords() async {
    final organizationId = widget.organizationId.trim();
    if (organizationId.isEmpty) {
      return const [];
    }
    final records = await repository.forOrganization(organizationId);
    final intake = await intakeRepository.adminApplications(organizationId);
    return [
      for (final record in records)
        _MemberRecord.fromMembership(record, intake[record.id]),
    ];
  }

  void _reloadRecords() {
    setState(() {
      page = 0;
      _recordsFuture = _loadRecords();
    });
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    searchController.dispose();
    super.dispose();
  }

  void _select(_Workspace next, {_HistoryFilter filter = _HistoryFilter.all}) {
    setState(() {
      workspace = next;
      historyFilter = filter;
      searchController.clear();
      sort = _Sort.recent;
      page = 0;
    });
  }

  DateTime _recordDate(_MemberRecord member) => workspace == _Workspace.requests
      ? member.requestedAt
      : member.reviewedAt ?? member.requestedAt;

  List<_MemberRecord> _filtered(List<_MemberRecord> records) {
    final query = SearchQuery(searchController.text);
    final result = records.where((m) {
      final matchesWorkspace = switch (workspace) {
        _Workspace.requests => m.status == MembershipStatus.pending,
        _Workspace.directory => m.status == MembershipStatus.approved,
        _Workspace.history =>
          m.status != MembershipStatus.pending &&
              (historyFilter == _HistoryFilter.all ||
                  (historyFilter == _HistoryFilter.approved &&
                      m.status == MembershipStatus.approved) ||
                  (historyFilter == _HistoryFilter.rejected &&
                      m.status == MembershipStatus.rejected) ||
                  (historyFilter == _HistoryFilter.withdrawn &&
                      m.status == MembershipStatus.withdrawn)),
        _Workspace.requirements => false,
      };
      return matchesWorkspace &&
          query.matches([m.residentName, m.residentEmail, m.residentId]);
    }).toList();
    result.sort((a, b) {
      final comparison = switch (sort) {
        _Sort.recent => _recordDate(b).compareTo(_recordDate(a)),
        _Sort.oldest => _recordDate(a).compareTo(_recordDate(b)),
        _Sort.name => a.residentName.toLowerCase().compareTo(
          b.residentName.toLowerCase(),
        ),
      };
      return comparison == 0
          ? a.id.toString().compareTo(b.id.toString())
          : comparison;
    });
    return result;
  }

  String _date(DateTime? value) {
    if (value == null) return 'Not recorded';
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
    final d = value.toLocal();
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .take(2);
    return parts.isEmpty
        ? '?'
        : parts.map((s) => s.characters.first.toUpperCase()).join();
  }

  TextStyle _heading(double size) => TextStyle(
    fontFamily: 'Outfit',
    fontSize: size,
    fontWeight: FontWeight.w600,
    color: ink,
  );

  TextStyle get _body =>
      TextStyle(fontFamily: 'Inter', color: muted, fontSize: 13, height: 1.5);

  BoxDecoration _surface({Color? color}) => BoxDecoration(
    color: color ?? _colors.surface,
    borderRadius: BorderRadius.circular(12),
    border: Border.all(color: line),
  );

  ButtonStyle _primary({Color? color}) => FilledButton.styleFrom(
    backgroundColor: color ?? forest,
    foregroundColor: _colors.brightness == Brightness.dark
        ? (color == red ? _colors.errorContainer : _colors.onPrimary)
        : Colors.white,
    minimumSize: const Size(0, 40),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  );

  ButtonStyle _outline({Color? color}) => OutlinedButton.styleFrom(
    foregroundColor: color ?? forest,
    minimumSize: const Size(0, 40),
    side: BorderSide(color: (color ?? forest).withValues(alpha: .35)),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
  );

  Widget _avatar(_MemberRecord m) => Container(
    width: 42,
    height: 42,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: soft,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      _initials(m.residentName),
      style: TextStyle(color: forest, fontWeight: FontWeight.w700),
    ),
  );

  Widget _status(_MemberRecord m) {
    final (label, fg, bg, icon) = switch (m.status) {
      MembershipStatus.pending => (
        m.intake?.complete == false
            ? 'Awaiting requirements'
            : 'Pending review',
        amber,
        (_colors.brightness == Brightness.dark
            ? _colors.tertiaryContainer
            : const Color(0xFFFFEDC9)),
        Icons.schedule_rounded,
      ),
      MembershipStatus.approved => (
        'Approved',
        forest,
        (_colors.brightness == Brightness.dark
            ? _colors.primaryContainer
            : const Color(0xFFD4F4E0)),
        Icons.check_rounded,
      ),
      MembershipStatus.rejected => (
        'Rejected',
        red,
        (_colors.brightness == Brightness.dark
            ? _colors.errorContainer
            : const Color(0xFFFFE5E2)),
        Icons.close_rounded,
      ),
      MembershipStatus.withdrawn => (
        'Withdrawn',
        muted,
        (_colors.brightness == Brightness.dark
            ? _colors.surfaceContainerHighest
            : const Color(0xFFE9EEEA)),
        Icons.undo_rounded,
      ),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice(
    String text, {
    IconData icon = Icons.info_outline,
    Color? color,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: _surface(color: soft),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color ?? green, size: 19),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: _body)),
      ],
    ),
  );

  Widget _detail(String title, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: _body),
        const SizedBox(height: 4),
        SelectableText(
          value,
          style: TextStyle(
            color: ink,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    ),
  );

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // A single review dialog is used for pending requests and historical records.
  Future<void> _openRecord(_MemberRecord m) async {
    if (reviewing || widget.organizationId.trim().isEmpty) return;
    final organization = widget.organizationId;
    final pending = m.status == MembershipStatus.pending;
    setState(() => reviewing = true);
    try {
      final decision = await showGeneralDialog<_Decision>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Close membership review',
        transitionDuration: const Duration(milliseconds: 220),
        transitionBuilder: (_, animation, _, child) => SlideTransition(
          position: Tween(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOut)),
          child: child,
        ),
        pageBuilder: (dialogContext, _, _) => Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: _colors.surface,
            child: SafeArea(
              child: SizedBox(
                width: 620,
                height: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 14, 12, 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              pending
                                  ? 'Review Membership Request'
                                  : 'Membership Record',
                              style: _heading(24),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close membership review',
                            onPressed: () => Navigator.pop(dialogContext),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: _reviewDetails(dialogContext, m, pending),
                      ),
                    ),
                    if (pending)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton(
                              style: _outline(color: red),
                              onPressed: () => Navigator.pop(
                                dialogContext,
                                _Decision.reject,
                              ),
                              child: const Text('Reject application'),
                            ),
                            FilledButton.icon(
                              style: _primary(),
                              onPressed: m.intake?.complete == false
                                  ? null
                                  : () => Navigator.pop(
                                      dialogContext,
                                      _Decision.approve,
                                    ),
                              icon: const Icon(Icons.check_circle_outline),
                              label: const Text('Approve membership'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      if (!mounted ||
          decision == null ||
          organization != widget.organizationId ||
          !pending) {
        return;
      }
      if (decision == _Decision.followUp && m.intake != null) {
        final updated = await editMembershipRequirements(
          context,
          m.intake!,
          forApplicant: true,
        );
        if (updated == null ||
            !mounted ||
            organization != widget.organizationId)
          return;
        await intakeRepository.saveRequirements(
          organization,
          updated,
          membershipId: m.id,
          intakeId: m.intake?.id,
        );
        if (!mounted || organization != widget.organizationId) return;
        _reloadRecords();
        _message('Application requirements updated.');
        return;
      }
      final approve = decision == _Decision.approve;
      String? code;
      String remarks = '';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(
              approve ? 'Approve membership?' : 'Reject application?',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    approve
                        ? 'Approve ${m.residentName} as a member of this organization? Staff permissions are managed separately.'
                        : 'Reject the membership request of ${m.residentName}? The record will remain in application history.',
                  ),
                  ActionReason(
                    codes: approve
                        ? const ['R01']
                        : const ['R02', 'R03', 'R04', 'R06'],
                    value: code,
                    onChanged: (v) => update(() => code = v),
                  ),
                  TextField(
                    maxLength: 400,
                    decoration: InputDecoration(
                      labelText: code == 'R10'
                          ? 'Explanation required'
                          : 'Supporting remarks',
                    ),
                    onChanged: (v) => update(() => remarks = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Back'),
              ),
              FilledButton(
                style: _primary(color: approve ? forest : red),
                onPressed:
                    code == null || (code == 'R10' && remarks.trim().isEmpty)
                    ? null
                    : () => Navigator.pop(dialogContext, true),
                child: Text(approve ? 'Confirm approval' : 'Confirm rejection'),
              ),
            ],
          ),
        ),
      );
      if (!mounted ||
          confirmed != true ||
          organization != widget.organizationId) {
        return;
      }
      await repository.reviewMembership(
        reason: decisionReason(code!, remarks),
        membershipId: m.id,
        organizationId: organization,
        intakeId: m.intake?.id,
        decision: approve
            ? MembershipStatus.approved
            : MembershipStatus.rejected,
      );
      if (!mounted || organization != widget.organizationId) return;
      setState(() {
        page = 0;
        _recordsFuture = _loadRecords();
      });
      _message(
        approve
            ? 'Membership approved. The resident is now in the Members Directory.'
            : 'Application rejected. The decision is in Application History.',
      );
    } on PostgrestException catch (error) {
      if (!mounted || organization != widget.organizationId) return;
      _reloadRecords();
      _message(switch (error.message) {
        'KAISA_MEMBERSHIP_NOT_PENDING' =>
          'This application has already changed. Review the latest status.',
        'KAISA_MEMBERSHIP_REQUIREMENTS_INCOMPLETE' =>
          'The applicant still has outstanding requirements.',
        _ => 'Unable to update the membership request.',
      });
    } catch (_) {
      _message('Unable to update the membership request.');
    } finally {
      if (mounted) setState(() => reviewing = false);
    }
  }

  Widget _reviewDetails(
    BuildContext drawerContext,
    _MemberRecord record,
    bool pending,
  ) {
    final intake = record.intake;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: _surface(color: soft),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _avatar(record),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(record.residentName, style: _heading(22)),
                    const SizedBox(height: 8),
                    _status(record),
                    if (intake?.tier2 == true)
                      const Chip(
                        label: Text('Tier 2 verified'),
                        avatar: Icon(Icons.verified_outlined, size: 17),
                      ),
                    Text(
                      'Submitted ${_date(record.requestedAt)}',
                      style: _body,
                    ),
                    if (intake?.barangay.isNotEmpty == true)
                      Text(intake!.barangay, style: _body),
                    if (record.residentEmail.isNotEmpty)
                      SelectableText(record.residentEmail, style: _body),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        if (record.reviewedAt != null)
          _detail('Decision recorded', _date(record.reviewedAt)),
        Text('Application Statement & Skills', style: _heading(19)),
        const SizedBox(height: 8),
        Text(
          intake == null || intake.statement.isEmpty
              ? 'No statement submitted.'
              : intake.statement,
          style: _body,
        ),
        if (intake?.skills.isNotEmpty == true) ...[
          const SizedBox(height: 8),
          Text(intake!.skills, style: _body),
        ],
        const SizedBox(height: 20),
        Text('Submitted Files & Google Form', style: _heading(19)),
        const SizedBox(height: 8),
        if (intake == null || intake.documents.isEmpty)
          Text(
            intake?.fileRequired == true
                ? '${intake!.documentName} pending.'
                : 'No supporting file submitted.',
            style: _body,
          ),
        for (final path in intake?.documents ?? const <String>[])
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.attach_file, size: 18, color: green),
              Text(intake!.documentName, style: _body),
              TextButton(
                onPressed: () => _openDocument(path),
                child: const Text('View'),
              ),
              TextButton(
                onPressed: () => _openDocument(path, download: true),
                child: const Text('Download'),
              ),
            ],
          ),
        if (intake?.formUrl case final link?) ...[
          const SizedBox(height: 8),
          Text(
            intake!.formConfirmed
                ? 'Applicant marked the form submitted.'
                : 'Awaiting the applicant’s form confirmation.',
            style: _body,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _openForm(link),
              icon: const Icon(Icons.open_in_new, size: 17),
              label: const Text('Open Google Form'),
            ),
          ),
        ],
        if (intake?.note.isNotEmpty == true)
          _detail('Instructions sent to applicant', intake!.note),
        if (pending && intake != null) ...[
          const Divider(height: 28),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => Navigator.pop(drawerContext, _Decision.followUp),
              icon: const Icon(Icons.assignment_outlined),
              label: const Text('Request additional files or form'),
            ),
          ),
          if (!intake.complete)
            Text(
              'Approval is available once the requested items are submitted.',
              style: _body,
            ),
        ],
      ],
    );
  }

  Future<void> _openForm(String link) async {
    try {
      final uri = MembershipIntake.googleFormUri(link);
      if (uri != null &&
          await launchUrl(uri, mode: LaunchMode.externalApplication))
        return;
    } catch (_) {
      // Leave the drawer open for retry.
    }
    _message('Unable to open the Google Form.');
  }

  Future<void> _openDocument(String path, {bool download = false}) async {
    try {
      if (download) {
        final bytes = await intakeRepository.downloadDocument(path);
        await FilePicker.saveFile(fileName: path.split('/').last, bytes: bytes);
      } else if (!await intakeRepository.viewDocument(path)) {
        _message('Unable to open the document. Use Download to save a copy.');
      }
    } catch (_) {
      _message('Unable to access the supporting document.');
    }
  }

  Future<void> _editRequirements() async {
    final organization = widget.organizationId;
    if (editing || organization.isEmpty) return;
    setState(() => editing = true);
    try {
      final current = await intakeRepository.requirements(organization);
      if (!mounted || organization != widget.organizationId) return;
      if (current == null) {
        _message('The membership intake database update is required.');
        return;
      }
      final updated = await editMembershipRequirements(
        context,
        current,
        forApplicant: false,
      );
      if (updated == null || !mounted || organization != widget.organizationId)
        return;
      await intakeRepository.saveRequirements(organization, updated);
      if (!mounted || organization != widget.organizationId) return;
      _reloadRecords();
      _message('Requirements saved for new applications.');
    } catch (_) {
      _message('Unable to save the organization’s requirements.');
    } finally {
      if (mounted) setState(() => editing = false);
    }
  }

  Future<void> _exportRoster(List<_MemberRecord> records) async {
    if (exporting) return;
    setState(() => exporting = true);
    String cell(String value) {
      final escaped = value.replaceAll('"', '""');
      final prefix =
          RegExp(r'^[=+\-@]').hasMatch(value.trimLeft()) ||
              value.startsWith(RegExp(r'[\t\r\n]'))
          ? "'"
          : '';
      return '"$prefix$escaped"';
    }

    try {
      final members = records.where(
        (record) => record.status == MembershipStatus.approved,
      );
      final lines = [
        'Member,Email,Barangay,Approval date',
        for (final record in members)
          [
            record.residentName,
            record.residentEmail,
            record.intake?.barangay ?? '',
            record.reviewedAt == null ? '' : _date(record.reviewedAt),
          ].map(cell).join(','),
      ];
      await FilePicker.saveFile(
        fileName: 'kaisa-members-roster.csv',
        mimeType: 'text/csv',
        bytes: Uint8List.fromList(utf8.encode('\uFEFF${lines.join('\r\n')}')),
      );
    } catch (_) {
      _message('Unable to export the roster.');
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  Widget _summary(
    String title,
    int count,
    IconData icon,
    Color color,
    String subtitle,
    VoidCallback onTap,
  ) => Material(
    color: _colors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: BorderSide(color: line),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: _body)),
                const SizedBox(width: 8),
                Icon(icon, color: color, size: 23),
              ],
            ),
            const SizedBox(height: 12),
            Text('$count', style: _heading(32)),
            const SizedBox(height: 5),
            Text(subtitle, style: _body),
          ],
        ),
      ),
    ),
  );

  Widget _summaries(
    int pending,
    int approved,
    int rejected,
    int withdrawn,
  ) => LayoutBuilder(
    builder: (_, c) {
      final n = c.maxWidth >= 1000
          ? 4
          : c.maxWidth >= 460
          ? 2
          : 1;
      final width = (c.maxWidth - (n - 1) * 12) / n;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          SizedBox(
            width: width,
            child: _summary(
              'Pending requests',
              pending,
              Icons.inbox_outlined,
              amber,
              'Awaiting membership review',
              () => _select(_Workspace.requests),
            ),
          ),
          SizedBox(
            width: width,
            child: _summary(
              'Approved members',
              approved,
              Icons.groups_outlined,
              green,
              'Current approved roster',
              () => _select(_Workspace.directory),
            ),
          ),
          SizedBox(
            width: width,
            child: _summary(
              'Rejected applications',
              rejected,
              Icons.person_off_outlined,
              red,
              'Previous rejection decisions',
              () =>
                  _select(_Workspace.history, filter: _HistoryFilter.rejected),
            ),
          ),
          SizedBox(
            width: width,
            child: _summary(
              'Withdrawn requests',
              withdrawn,
              Icons.undo_rounded,
              muted,
              'Applications withdrawn by residents',
              () =>
                  _select(_Workspace.history, filter: _HistoryFilter.withdrawn),
            ),
          ),
        ],
      );
    },
  );

  Widget _tab(_Workspace target, String label, IconData icon) {
    final active = workspace == target;
    return TextButton.icon(
      onPressed: () => _select(target),
      icon: Icon(icon, size: 17),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: active
            ? (_colors.brightness == Brightness.dark
                  ? _colors.onPrimary
                  : Colors.white)
            : muted,
        backgroundColor: active ? forest : soft,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  String get _sectionTitle => switch (workspace) {
    _Workspace.requests => 'Membership requests',
    _Workspace.directory => 'Members directory',
    _Workspace.history => 'Application history',
    _Workspace.requirements => 'Membership requirements',
  };

  String get _sectionDescription => switch (workspace) {
    _Workspace.requests =>
      'Review pending applications to join this organization.',
    _Workspace.directory => 'Internal roster of approved membership records.',
    _Workspace.history =>
      'Previous decisions and resident-withdrawn applications.',
    _Workspace.requirements =>
      'Organization-specific eligibility and application requirements.',
  };

  Widget _searchAndSort() => LayoutBuilder(
    builder: (_, c) {
      final search = TextField(
        controller: searchController,
        onChanged: (_) => setState(() => page = 0),
        decoration: InputDecoration(
          hintText: 'Search name, email or resident ID',
          prefixIcon: const Icon(Icons.search),
          filled: true,
          fillColor: _colors.surface,
          isDense: true,
          suffixIcon: searchController.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    searchController.clear();
                    page = 0;
                  }),
                ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: line),
          ),
        ),
      );
      final order = Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: _surface(),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<_Sort>(
            value: sort,
            isExpanded: true,
            items: const [
              DropdownMenuItem(value: _Sort.recent, child: Text('Most recent')),
              DropdownMenuItem(
                value: _Sort.oldest,
                child: Text('Oldest first'),
              ),
              DropdownMenuItem(value: _Sort.name, child: Text('Name A–Z')),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() {
                  sort = value;
                  page = 0;
                });
              }
            },
          ),
        ),
      );
      return c.maxWidth >= 560
          ? Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 12),
                SizedBox(width: 190, child: order),
              ],
            )
          : Column(children: [search, const SizedBox(height: 10), order]);
    },
  );

  Widget _person(_MemberRecord m) => Row(
    children: [
      _avatar(m),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              m.residentName,
              style: TextStyle(color: ink, fontWeight: FontWeight.w600),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (m.residentEmail.isNotEmpty ||
                m.intake?.barangay.isNotEmpty == true)
              Text(
                [
                  m.residentEmail,
                  m.intake?.barangay ?? '',
                ].where((part) => part.isNotEmpty).join(' · '),
                style: _body,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
      ),
    ],
  );

  Widget _action(_MemberRecord m) => m.status == MembershipStatus.pending
      ? FilledButton(
          style: _primary(),
          onPressed: reviewing ? null : () => _openRecord(m),
          child: const Text('Review request'),
        )
      : OutlinedButton(
          style: _outline(),
          onPressed: reviewing ? null : () => _openRecord(m),
          child: const Text('View record'),
        );

  String _attachmentSummary(_MemberRecord record) {
    final intake = record.intake;
    if (intake == null) return '—';
    final parts = [
      if (intake.documents.isNotEmpty) '${intake.documents.length} file(s)',
      if (intake.formUrl != null)
        intake.formConfirmed ? 'Form confirmed' : 'Form linked',
    ];
    return parts.isEmpty ? '—' : parts.join(' · ');
  }

  Widget _desktop(List<_MemberRecord> rows) => LayoutBuilder(
    builder: (_, c) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: c.maxWidth),
        child: DataTable(
          showCheckboxColumn: false,
          headingRowColor: WidgetStateProperty.all(soft),
          headingTextStyle: TextStyle(
            fontFamily: 'Inter',
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: muted,
          ),
          dataTextStyle: TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            color: ink,
          ),
          dataRowMinHeight: 74,
          dataRowMaxHeight: 100,
          horizontalMargin: 16,
          columnSpacing: 16,
          columns: [
            DataColumn(
              label: Text(
                workspace == _Workspace.directory ? 'MEMBER' : 'APPLICANT',
              ),
            ),
            const DataColumn(label: Text('ATTACHMENTS')),
            DataColumn(
              label: Text(
                workspace == _Workspace.requests ? 'SUBMITTED' : 'DATE',
              ),
            ),
            const DataColumn(label: Text('STATUS')),
            const DataColumn(label: Text('ACTION')),
          ],
          rows: [
            for (final m in rows)
              DataRow(
                cells: [
                  DataCell(SizedBox(width: 170, child: _person(m))),
                  DataCell(
                    SizedBox(
                      width: 120,
                      child: Text(
                        _attachmentSummary(m),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  DataCell(Text(_date(_recordDate(m)))),
                  DataCell(SizedBox(width: 130, child: _status(m))),
                  DataCell(_action(m)),
                ],
              ),
          ],
        ),
      ),
    ),
  );

  Widget _mobile(List<_MemberRecord> rows) => Column(
    children: [
      for (final m in rows)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _person(m),
              const SizedBox(height: 12),
              Text(_attachmentSummary(m), style: _body),
              Text(
                workspace == _Workspace.requests
                    ? 'Submitted ${_date(m.requestedAt)}'
                    : 'Date: ${_date(_recordDate(m))}',
                style: _body,
              ),
              const SizedBox(height: 10),
              _status(m),
              const SizedBox(height: 12),
              _action(m),
            ],
          ),
        ),
    ],
  );

  Widget _empty() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 44),
    child: Column(
      children: [
        Icon(Icons.people_outline, color: green, size: 38),
        const SizedBox(height: 12),
        Text(
          searchController.text.trim().isNotEmpty
              ? 'No matching records'
              : switch (workspace) {
                  _Workspace.requests => 'No pending membership requests',
                  _Workspace.directory => 'No approved members yet',
                  _Workspace.history => 'No matching decisions yet',
                  _Workspace.requirements => 'No records',
                },
          style: _heading(19),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 6),
        Text(
          searchController.text.trim().isNotEmpty
              ? 'Try another name or resident ID.'
              : 'Records will appear here when available.',
          style: _body,
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _records(List<_MemberRecord> records) {
    final filtered = _filtered(records);
    final pages = filtered.isEmpty ? 1 : (filtered.length / pageSize).ceil();
    final current = page.clamp(0, pages - 1).toInt();
    final rows = filtered.skip(current * pageSize).take(pageSize).toList();
    return Container(
      decoration: _surface(),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_sectionTitle, style: _heading(22)),
                const SizedBox(height: 4),
                Text(_sectionDescription, style: _body),
                const SizedBox(height: 16),
                if (workspace == _Workspace.history) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final filter in _HistoryFilter.values)
                        ChoiceChip(
                          label: Text(switch (filter) {
                            _HistoryFilter.all => 'All records',
                            _HistoryFilter.approved => 'Approved',
                            _HistoryFilter.rejected => 'Rejected',
                            _HistoryFilter.withdrawn => 'Withdrawn',
                          }),
                          selected: historyFilter == filter,
                          onSelected: (_) => setState(() {
                            historyFilter = filter;
                            page = 0;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                _searchAndSort(),
              ],
            ),
          ),
          if (rows.isEmpty)
            _empty()
          else
            LayoutBuilder(
              builder: (_, c) =>
                  c.maxWidth >= 820 ? _desktop(rows) : _mobile(rows),
            ),
          Container(
            color: soft,
            padding: const EdgeInsets.all(14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Text(
                  filtered.isEmpty
                      ? 'Showing 0 records'
                      : 'Showing ${current * pageSize + 1}–${current * pageSize + rows.length} of ${filtered.length}',
                  style: _body,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: current == 0
                          ? null
                          : () => setState(() => page = current - 1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text('${current + 1} / $pages', style: _body),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: current >= pages - 1
                          ? null
                          : () => setState(() => page = current + 1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _requirements() => Container(
    padding: const EdgeInsets.all(20),
    decoration: _surface(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_sectionTitle, style: _heading(22)),
        const SizedBox(height: 8),
        Text(
          'Set the instructions, supporting file, and Google Form for new membership applications.',
          style: _body,
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          style: _primary(),
          onPressed: editing ? null : _editRequirements,
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Edit requirements'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final hasOrganization = widget.organizationId.trim().isNotEmpty;
    return Material(
      color: canvas,
      child: LayoutBuilder(
        builder: (_, c) => SingleChildScrollView(
          padding: EdgeInsets.all(c.maxWidth < 600 ? 16 : 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1400),
              child: DefaultTextStyle.merge(
                style: TextStyle(fontFamily: 'Inter', color: ink),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'KAISA / PEOPLE MANAGEMENT',
                      style: TextStyle(
                        color: forest,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text('Members & Requests', style: _heading(32)),
                    const SizedBox(height: 6),
                    Text(
                      'Manage membership applications and the internal organization roster.',
                      style: _body,
                    ),
                    const SizedBox(height: 22),
                    if (!hasOrganization)
                      _notice(
                        'Select an organization to load membership records.',
                      )
                    else
                      FutureBuilder<List<_MemberRecord>>(
                        future: _recordsFuture,
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return const Padding(
                              padding: EdgeInsets.all(48),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          if (snapshot.hasError) {
                            return Container(
                              padding: const EdgeInsets.all(18),
                              decoration: _surface(),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Membership records could not be loaded',
                                    style: _heading(19),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Refresh to try loading this organization again.',
                                    style: _body,
                                  ),
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    style: _outline(),
                                    onPressed: _reloadRecords,
                                    icon: const Icon(Icons.refresh),
                                    label: const Text('Retry'),
                                  ),
                                ],
                              ),
                            );
                          }

                          final records =
                              snapshot.data ?? const <_MemberRecord>[];
                          final pending = records
                              .where(
                                (m) => m.status == MembershipStatus.pending,
                              )
                              .length;
                          final approved = records
                              .where(
                                (m) => m.status == MembershipStatus.approved,
                              )
                              .length;
                          final rejected = records
                              .where(
                                (m) => m.status == MembershipStatus.rejected,
                              )
                              .length;
                          final withdrawn = records
                              .where(
                                (m) => m.status == MembershipStatus.withdrawn,
                              )
                              .length;

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    style: _outline(),
                                    onPressed: editing
                                        ? null
                                        : _editRequirements,
                                    icon: const Icon(Icons.add),
                                    label: const Text(
                                      'Requirements / Google Form',
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    style: _outline(),
                                    onPressed: exporting || approved == 0
                                        ? null
                                        : () => _exportRoster(records),
                                    icon: const Icon(Icons.download_outlined),
                                    label: const Text('Export Roster'),
                                  ),
                                  IconButton(
                                    tooltip: 'Refresh membership requests',
                                    onPressed: _reloadRecords,
                                    icon: const Icon(Icons.refresh),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              _summaries(
                                pending,
                                approved,
                                rejected,
                                withdrawn,
                              ),
                              const SizedBox(height: 22),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _tab(
                                    _Workspace.requests,
                                    'Requests ($pending)',
                                    Icons.inbox_outlined,
                                  ),
                                  _tab(
                                    _Workspace.directory,
                                    'Members directory',
                                    Icons.groups_outlined,
                                  ),
                                  _tab(
                                    _Workspace.history,
                                    'Application history',
                                    Icons.history,
                                  ),
                                  _tab(
                                    _Workspace.requirements,
                                    'Requirements',
                                    Icons.fact_check_outlined,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              if (workspace == _Workspace.requirements)
                                _requirements()
                              else
                                _records(records),
                              const SizedBox(height: 16),
                              _notice(
                                'Approval grants membership only. Staff invitations and permissions are managed separately.',
                              ),
                            ],
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
