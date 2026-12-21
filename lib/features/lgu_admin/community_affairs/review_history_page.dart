import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';
import 'package:file_saver/file_saver.dart';
import '../../../shared/repositories/verification_case_repository.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import 'verification_review_design.dart';

// KAISA · Verification Superadmin · Screening & Decision History
// Demonstration only. No face recognition, identity images, or Supabase calls.
const _forest = Color(0xFF00492C);
const _gold = Color(0xFFFBC02D);
const _amber = Color(0xFF98650B);

class ReviewHistoryPage extends StatefulWidget {
  const ReviewHistoryPage({super.key});

  @override
  State<ReviewHistoryPage> createState() => _ReviewHistoryPageState();
}

class _ReviewHistoryPageState extends State<ReviewHistoryPage> {
  final _searchController = TextEditingController();
  String _decision = 'All';
  String _screening = 'All';
  String _reviewMode = 'All';
  String _sort = 'Newest first';
  int _visibleCount = 6;
  bool _showArchived = false;
  bool _exporting = false;
  // Archive visibility for orphaned fictional history rows only. Shared cases
  // are archived through VerificationCaseRepository instead.
  final Map<String, String> _localArchiveReasons = {};

  // Entirely fictional screening/decision metadata. Never use these rows to
  // assert that an ID, selfie, or person has actually been verified.
  static final List<_HistoryEntry> _records = [
    _HistoryEntry(
      'REV-DEMO-001',
      'VER-DEMO-004',
      'Demo Resident D',
      DateTime(2026, 11, 16, 15, 20),
      'Passed screening',
      'Manual quality review',
      'Approved',
      'Demo Verification Admin',
      'REQUIREMENTS_MET',
      'Document and application checks recorded for demo.',
      'ID and selfie inputs supplied (mock)',
      'No facial comparison performed',
    ),
    _HistoryEntry(
      'REV-DEMO-002',
      'VER-DEMO-005',
      'Demo Resident E',
      DateTime(2026, 11, 16, 10, 45),
      'Needs manual review',
      'Manual review',
      'Resubmission Requested',
      'Demo Verification Admin',
      'UNCLEAR_EVIDENCE',
      'Selfie/document quality insufficient in scenario; request clearer submission.',
      'ID and selfie inputs supplied (mock)',
      'Fictional quality issue; not a real mismatch',
    ),
    _HistoryEntry(
      'REV-DEMO-003',
      'VER-DEMO-006',
      'Demo Resident F',
      DateTime(2026, 11, 15, 14, 15),
      'Inconclusive',
      'Manual review',
      'Rejected',
      'Demo Verification Admin',
      'REQUIREMENTS_NOT_MET',
      'Simulated evidence failed the documented review checklist.',
      'ID and selfie inputs supplied (mock)',
      'Fictional assessment; no biometric conclusion',
    ),
    _HistoryEntry(
      'REV-DEMO-004',
      'VER-DEMO-007',
      'Demo Resident G',
      DateTime(2026, 11, 15, 9, 30),
      'Passed screening',
      'Manual quality review',
      'Approved',
      'Demo Verification Admin',
      'REQUIREMENTS_MET',
      'Illustrative applicant and credential details reviewed.',
      'ID and selfie inputs supplied (mock)',
      'No facial comparison performed',
    ),
    _HistoryEntry(
      'REV-DEMO-005',
      'VER-DEMO-008',
      'Demo Resident H',
      DateTime(2026, 11, 14, 11, 5),
      'Needs manual review',
      'Manual review',
      'Resubmission Requested',
      'Demo Verification Admin',
      'DOCUMENT_UNREADABLE',
      'Uploaded evidence requires a clearer replacement in this scenario.',
      'ID and selfie inputs supplied (mock)',
      'Fictional document-quality flag',
    ),
    _HistoryEntry(
      'REV-DEMO-006',
      'VER-DEMO-009',
      'Demo Resident I',
      DateTime(2026, 11, 13, 16, 50),
      'Inconclusive',
      'Manual review',
      'Approved',
      'Demo Verification Admin',
      'ALTERNATE_EVIDENCE_REVIEWED',
      'Illustrative secondary manual checks satisfied requirements.',
      'ID and selfie inputs supplied (mock)',
      'Fictional low-quality capture',
    ),
    _HistoryEntry(
      'REV-DEMO-007',
      'VER-DEMO-010',
      'Demo Resident J',
      DateTime(2026, 11, 12, 8, 25),
      'Passed screening',
      'Manual quality review',
      'Approved',
      'Demo Verification Admin',
      'REQUIREMENTS_MET',
      'Illustrative application review complete.',
      'ID and selfie inputs supplied (mock)',
      'No facial comparison performed',
    ),
    _HistoryEntry(
      'REV-DEMO-008',
      'VER-DEMO-011',
      'Demo Resident K',
      DateTime(2026, 11, 11, 13, 40),
      'Needs manual review',
      'Manual review',
      'Rejected',
      'Demo Verification Admin',
      'INCONSISTENT_DOCUMENT_DETAILS',
      'Fictional review found unresolved document inconsistencies.',
      'ID and selfie inputs supplied (mock)',
      'Fictional document metadata issue',
    ),
  ];

  final VerificationCaseRepository _repo = VerificationCaseRepository.instance;

  bool _archived(_HistoryEntry r) =>
      _repo.find(r.applicationId)?.archived ??
      _localArchiveReasons.containsKey(r.id);

  String? _archiveReason(_HistoryEntry r) =>
      _repo.find(r.applicationId)?.archiveReason ?? _localArchiveReasons[r.id];

  bool _canArchive(_HistoryEntry r) {
    final application = _repo.find(r.applicationId);
    return application == null
        ? const ['Approved', 'Rejected'].contains(r.decision)
        : (!application.archived && !application.needsAction);
  }

  Future<void> _archiveEntry(_HistoryEntry record) async {
    final application = _repo.find(record.applicationId);
    if (application != null && application.needsAction) {
      _message('Resolve this application before archiving it.');
      return;
    }
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _ArchiveReviewDialog(record: record),
    );
    if (!mounted || reason == null) return;
    if (application == null) {
      setState(() => _localArchiveReasons[record.id] = reason);
      _message('Fictional history row archived locally.');
    } else {
      final saved = _repo.archive(application.id, reason);
      _message(
        saved
            ? 'Application archived in shared prototype state.'
            : 'Archive failed. Check whether the case is complete.',
      );
    }
  }

  Future<void> _restoreEntry(_HistoryEntry record) async {
    final application = _repo.find(record.applicationId);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => VerificationReviewDialog(
        title: 'Restore archived record?',
        subtitle: record.applicationId,
        width: 440,
        icon: Icons.unarchive_outlined,
        onClose: () => Navigator.pop(ctx),
        body: const Text('Return this review record to active history?'),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (application == null) {
      setState(() => _localArchiveReasons.remove(record.id));
      _message('Fictional history row restored.');
    } else {
      _message(
        _repo.restore(application.id)
            ? 'Application restored.'
            : 'Restore failed.',
      );
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  /// Exports unique resident applications with actual Approved status in the
  /// shared demo repository. Never implies an ID or selfie was verified.
  Future<void> _exportApprovedTier2() async {
    if (_exporting) return;
    final residents =
        _repo.applications
            .where((a) => a.type == 'Resident Tier 2' && a.status == 'Approved')
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    if (residents.isEmpty) {
      _message('No approved Tier 2 resident records are available for export.');
      return;
    }
    final rows = <List<String>>[
      [
        'Application ID',
        'Resident Name (Demo)',
        'Application Type',
        'Verification Status (Demo)',
        'Submission Platform',
        'Submitted At',
        'Decision At (if recorded)',
        'Archived',
        'Archived At',
        'Data Source',
      ],
      for (final a in residents)
        [
          a.id,
          a.name,
          a.type,
          a.status,
          a.platform,
          a.submitted.toIso8601String(),
          _decisionEventFor(a.id)?.at.toIso8601String() ?? 'Not recorded',
          a.archived ? 'Yes' : 'No',
          a.archivedAt?.toIso8601String() ?? '',
          'Fictional in-memory prototype',
        ],
    ];
    final csv =
        '\uFEFF${rows.map((r) => r.map(_csvCell).join(',')).join('\r\n')}\r\n';
    setState(() => _exporting = true);
    try {
      await FileSaver.instance.saveFile(
        name: 'kaisa_approved_tier2_residents_demo',
        bytes: Uint8List.fromList(utf8.encode(csv)),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
      );
      _message(
        'Approved Tier 2 demonstration records exported (${residents.length}).',
      );
    } catch (error) {
      _message('Could not save CSV: $error');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  VerificationCaseEvent? _decisionEventFor(String caseId) {
    for (final event in _repo.events) {
      if (event.caseId == caseId && event.action == 'Approved') return event;
    }
    return null;
  }

  List<_HistoryEntry> get _allRecords {
    final liveDemo = _repo.events.map((e) {
      final app = _repo.find(e.caseId);
      return _HistoryEntry(
        'LOCAL-${e.at.microsecondsSinceEpoch}',
        e.caseId,
        app?.name ?? 'Demo applicant',
        e.at,
        'Not performed',
        'Manual demo decision',
        e.action == 'Resubmission' ? 'Resubmission Requested' : e.action,
        'Prototype reviewer',
        'LOCAL_DEMO',
        e.reason,
        'No real evidence provided',
        'No AI screening performed',
      );
    }).toList();
    return [...liveDemo, ..._records];
  }

  @override
  void initState() {
    super.initState();
    _repo.addListener(_repaint);
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _repo.removeListener(_repaint);
    _searchController.dispose();
    super.dispose();
  }

  String _date(DateTime date) {
    final h = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final min = date.minute.toString().padLeft(2, '0');
    final ampm = date.hour >= 12 ? 'PM' : 'AM';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year} · $h:$min $ampm';
  }

  List<_HistoryEntry> get _filtered {
    final q = _searchController.text.trim().toLowerCase();
    final result = _allRecords.where((r) {
      if (_archived(r) != _showArchived) return false;
      final inSearch =
          q.isEmpty ||
          SearchQuery(q).matches([
            '${r.id} ${r.applicationId} ${r.applicant} ${r.reviewer} ${r.code}',
          ]);
      return inSearch &&
          (_decision == 'All' || r.decision == _decision) &&
          (_screening == 'All' || r.screening == _screening) &&
          (_reviewMode == 'All' || r.reviewMode == _reviewMode);
    }).toList();
    result.sort(
      (a, b) =>
          _sort == 'Oldest first' ? a.at.compareTo(b.at) : b.at.compareTo(a.at),
    );
    return result;
  }

  ColorScheme get _colors => Theme.of(context).colorScheme;
  Color get _ink => _colors.onSurface;
  Color get _muted => _colors.onSurfaceVariant;
  Color get _stroke => _colors.outlineVariant;

  TextStyle? get _sectionTitle =>
      KaisaTypography.homeTheme(context).textTheme.titleLarge;

  Widget _card(Widget child, {EdgeInsets padding = const EdgeInsets.all(20)}) =>
      SizedBox(
        width: double.infinity,
        child: VerificationPanel(padding: padding, child: child),
      );

  Widget _tag(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );

  Color _screeningColor(String screening) => switch (screening) {
    'Passed screening' => _colors.primary,
    'Needs manual review' => _warningText,
    'Not performed' => _colors.outline,
    _ => _colors.tertiary,
  };

  Color get _warningText =>
      _colors.brightness == Brightness.dark ? _gold : _amber;

  Color _decisionColor(String decision) => switch (decision) {
    'Approved' => _colors.primary,
    'Rejected' => _colors.error,
    _ => _warningText,
  };

  Widget _metric(
    String label,
    String value,
    String description,
    Color accent,
  ) => Tooltip(
    message: description,
    child: _card(
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(color: accent, child: const SizedBox(width: 4)),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 14, 15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: KaisaTypography.metric(
                        TextStyle(
                          color: _ink,
                          fontSize: 34,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(label, style: _sectionTitle?.copyWith(fontSize: 17)),
                    const SizedBox(height: 3),
                    Text(
                      description,
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      padding: EdgeInsets.zero,
    ),
  );

  Widget _metrics() {
    final referred = _allRecords
        .where((r) => r.reviewMode == 'Manual review')
        .length;
    final approved = _allRecords.where((r) => r.decision == 'Approved').length;
    final resubmitted = _allRecords
        .where((r) => r.decision == 'Resubmission Requested')
        .length;
    final cards = [
      _metric(
        'History entries',
        '${_allRecords.length}',
        'Completed fictional review outcomes',
        _colors.primary,
      ),
      _metric(
        'Manual referrals',
        '$referred',
        'Inconclusive/flagged cases in demo',
        _gold,
      ),
      _metric(
        'Approved',
        '$approved',
        'Recorded reviewer approvals',
        _colors.primary,
      ),
      _metric(
        'Resubmissions',
        '$resubmitted',
        'Cases returned for clearer or corrected evidence',
        _gold,
      ),
    ];
    return LayoutBuilder(
      builder: (_, c) {
        final n = c.maxWidth >= 840
            ? 4
            : c.maxWidth >= 540
            ? 2
            : 1;
        const gap = 12.0;
        final w = (c.maxWidth - (n - 1) * gap) / n;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [for (final card in cards) SizedBox(width: w, child: card)],
        );
      },
    );
  }

  Widget _header(bool compact) => LayoutBuilder(
    builder: (context, bounds) {
      final theme = Theme.of(context);
      final heading = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'KAISA / LGU VERIFICATION / AUDIT HISTORY',
            style: theme.textTheme.labelSmall?.copyWith(
              color: _colors.primary,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Verification Review History',
            style: compact
                ? theme.textTheme.headlineMedium
                : theme.textTheme.headlineLarge,
          ),
          const SizedBox(height: 5),
          Text(
            'Trace ID-and-selfie screening outcomes, manual referrals, and documented reviewer decisions.',
            style: theme.textTheme.bodyMedium?.copyWith(color: _muted),
          ),
        ],
      );
      final actions = Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _copyCsv,
            icon: const Icon(Icons.copy_outlined, size: 18),
            label: const Text('Copy filtered CSV'),
          ),
          FilledButton.icon(
            onPressed: _exporting ? null : _exportApprovedTier2,
            icon: const Icon(Icons.file_download_outlined, size: 18),
            label: Text(
              _exporting ? 'Exporting...' : 'Export Approved Tier 2 CSV',
            ),
          ),
        ],
      );
      if (bounds.maxWidth < 1040) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [heading, const SizedBox(height: 14), actions],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: heading),
          const SizedBox(width: 20),
          actions,
        ],
      );
    },
  );

  Widget _workflow() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              'Proposed ID + Selfie Verification Flow',
              style: _sectionTitle,
            ),
            _tag('Audit Pipeline', _colors.primary),
          ],
        ),
        const SizedBox(height: 15),
        Wrap(
          spacing: 7,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _step('1', 'Submit ID + selfie'),
            Icon(Icons.arrow_forward_rounded, color: _muted, size: 16),
            _step('2', 'Python screening'),
            Icon(Icons.arrow_forward_rounded, color: _muted, size: 16),
            _step('3', 'Flagged or inconclusive → human review'),
            Icon(Icons.arrow_forward_rounded, color: _muted, size: 16),
            _step('4', 'Decision + audit entry'),
          ],
        ),
        const SizedBox(height: 12),
        const Divider(),
        Text(
          'A screening pass still requires document and eligibility checks. Pending referrals are handled in Identity Review.',
          style: TextStyle(color: _muted, fontSize: 12, height: 1.5),
        ),
      ],
    ),
  );

  Widget _step(String index, String label) {
    final flagged = index == '3';
    final accent = flagged ? _warningText : _colors.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: flagged
            ? _gold.withValues(alpha: .12)
            : _colors.surfaceContainerLow,
        border: Border.all(
          color: flagged ? accent.withValues(alpha: .45) : _stroke,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 10,
            backgroundColor: flagged ? _gold : _colors.primary,
            child: Text(
              index,
              style: TextStyle(
                color: flagged ? _forest : _colors.onPrimary,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(label, style: TextStyle(color: _ink, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _analytics() {
    final records = _allRecords;
    final buckets = [
      for (final label in [
        'Passed screening',
        'Needs manual review',
        'Inconclusive',
        'Not performed',
      ])
        (label, records.where((r) => r.screening == label).length),
    ];
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Screening outcomes · demonstration',
                  style: _sectionTitle,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '${records.length} total',
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ColoredBox(
              color: _colors.surfaceContainerLow,
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (final (label, count) in buckets)
                      if (count > 0)
                        Expanded(
                          flex: count,
                          child: Tooltip(
                            message:
                                '$label: $count of ${records.length} sample records',
                            child: ColoredBox(
                              color: label == 'Needs manual review'
                                  ? _gold
                                  : _screeningColor(label),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          for (final (label, count) in buckets)
            Tooltip(
              message: '$label: $count of ${records.length} sample records',
              child: Column(
                children: [
                  if (label != buckets.first.$1) const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 9,
                          color: label == 'Needs manual review'
                              ? _gold
                              : _screeningColor(label),
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(label)),
                        Text(
                          '$count · ${(records.isEmpty ? 0 : count * 100 / records.length).toStringAsFixed(0)}%',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _dropdown(
    String label,
    String value,
    List<String> options,
    ValueChanged<String?> callback,
  ) => SizedBox(
    width: label == 'Review method' ? 164 : 147,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$value'),
      initialValue: value,
      isExpanded: true,
      style: TextStyle(color: _ink, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        filled: true,
        fillColor: _colors.surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
      items: [
        for (final option in options)
          DropdownMenuItem(
            value: option,
            child: Text(option, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: callback,
    ),
  );

  Widget _filters() => Wrap(
    spacing: 10,
    runSpacing: 11,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      SizedBox(
        width: 255,
        child: TextField(
          controller: _searchController,
          onChanged: (_) => setState(() {
            _visibleCount = 6;
          }),
          decoration: InputDecoration(
            hintText: 'Search applicant, ID or reviewer',
            filled: true,
            fillColor: _colors.surface,
            prefixIcon: const Icon(Icons.search_rounded),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(11)),
          ),
        ),
      ),
      _dropdown(
        'Decision',
        _decision,
        [
          'All',
          'Approved',
          'Rejected',
          'Resubmission Requested',
          'Archived',
          'Restored',
        ],
        (v) => setState(() {
          _decision = v ?? 'All';
          _visibleCount = 6;
        }),
      ),
      _dropdown(
        'Screening',
        _screening,
        [
          'All',
          'Passed screening',
          'Needs manual review',
          'Inconclusive',
          'Not performed',
        ],
        (v) => setState(() {
          _screening = v ?? 'All';
          _visibleCount = 6;
        }),
      ),
      _dropdown(
        'Review method',
        _reviewMode,
        [
          'All',
          'Manual review',
          'Manual quality review',
          'Manual demo decision',
        ],
        (v) => setState(() {
          _reviewMode = v ?? 'All';
          _visibleCount = 6;
        }),
      ),
      _dropdown('Sort', _sort, [
        'Newest first',
        'Oldest first',
      ], (v) => setState(() => _sort = v ?? 'Newest first')),
      OutlinedButton.icon(
        onPressed: () => setState(() {
          _searchController.clear();
          _decision = 'All';
          _screening = 'All';
          _reviewMode = 'All';
          _sort = 'Newest first';
          _visibleCount = 6;
        }),
        icon: const Icon(Icons.restart_alt_rounded),
        label: const Text('Reset filters'),
      ),
    ],
  );

  String _csvCell(String value) {
    var safe = value.replaceAll('\r', ' ').replaceAll('\n', ' ');
    // Prefix spreadsheet formula-looking values to prevent CSV injection.
    if (RegExp(r'^\s*[=+@\-]').hasMatch(safe)) safe = "'$safe";
    return '"${safe.replaceAll('"', '""')}"';
  }

  Future<void> _copyCsv() async {
    final rows = <List<String>>[
      [
        'Review ID',
        'Application ID',
        'Applicant',
        'AI Screening (demo)',
        'Review Method',
        'Decision',
        'Reviewer',
        'Reviewed At',
        'Policy Code',
        'Notes',
      ],
      for (final r in _filtered)
        [
          r.id,
          r.applicationId,
          r.applicant,
          r.screening,
          r.reviewMode,
          r.decision,
          r.reviewer,
          _date(r.at),
          r.code,
          r.notes,
        ],
    ];
    await Clipboard.setData(
      ClipboardData(
        text:
            '\uFEFF${rows.map((row) => row.map(_csvCell).join(',')).join('\r\n')}',
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Filtered demo review history copied as CSV.'),
      ),
    );
  }

  Widget _directory() {
    final results = _filtered;
    final shown = results.take(_visibleCount).toList();
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 12,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 475),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Verification decision records', style: _sectionTitle),
                    const SizedBox(height: 4),
                    Text(
                      'Detailed audit log of resident identity verification outcomes',
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Active history'),
                    icon: Icon(Icons.history),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Archived'),
                    icon: Icon(Icons.archive_outlined),
                  ),
                ],
                selected: {_showArchived},
                onSelectionChanged: (value) => setState(() {
                  _showArchived = value.first;
                  _visibleCount = 6;
                }),
              ),
            ],
          ),
          const SizedBox(height: 14),
          VerificationPanel(
            tinted: true,
            padding: const EdgeInsets.all(12),
            child: _filters(),
          ),
          const SizedBox(height: 14),
          Text(
            'Showing ${shown.length} of ${results.length} matching records · ${_allRecords.length} total demo decisions',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 11),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Center(
                child: Text(
                  'No matching review records. Try resetting the filters.',
                  style: TextStyle(color: _muted),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, c) {
                if (c.maxWidth < 690) {
                  return Column(
                    children: [
                      for (final r in shown)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: InkWell(
                            onTap: () => _details(r),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                border: Border.all(color: _stroke),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.applicant,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: _ink,
                                    ),
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    '${r.applicationId} · ${_date(r.at)}',
                                    style: TextStyle(
                                      color: _muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 7,
                                    runSpacing: 7,
                                    children: [
                                      _tag(
                                        r.screening,
                                        _screeningColor(r.screening),
                                      ),
                                      _tag(
                                        r.decision,
                                        _decisionColor(r.decision),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 9),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton.icon(
                                      onPressed: _archived(r)
                                          ? () => _restoreEntry(r)
                                          : (_canArchive(r)
                                                ? () => _archiveEntry(r)
                                                : null),
                                      icon: Icon(
                                        _archived(r)
                                            ? Icons.unarchive_outlined
                                            : Icons.archive_outlined,
                                        size: 17,
                                      ),
                                      label: Text(
                                        _archived(r) ? 'Restore' : 'Archive',
                                      ),
                                    ),
                                  ),
                                  Text(
                                    'Tap to view review details',
                                    style: TextStyle(
                                      color: _muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                }
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: c.maxWidth),
                    child: DataTable(
                      headingRowColor: WidgetStatePropertyAll(
                        _colors.surfaceContainerLow,
                      ),
                      headingTextStyle: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: .65,
                        color: _muted,
                      ),
                      dataTextStyle: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        color: _ink,
                      ),
                      dataRowMinHeight: 55,
                      dataRowMaxHeight: 60,
                      columnSpacing: 18,
                      columns: const [
                        DataColumn(label: Text('REVIEW ID')),
                        DataColumn(label: Text('APPLICATION')),
                        DataColumn(label: Text('SCREENING')),
                        DataColumn(label: Text('REVIEW METHOD')),
                        DataColumn(label: Text('DECISION')),
                        DataColumn(label: Text('REVIEWED AT')),
                        DataColumn(label: Text('DETAILS')),
                      ],
                      rows: [
                        for (final r in shown)
                          DataRow(
                            cells: [
                              DataCell(
                                Tooltip(
                                  message: 'Review record ${r.id}',
                                  child: Text(r.id),
                                ),
                              ),
                              DataCell(
                                Tooltip(
                                  message: '${r.applicant}\n${r.applicationId}',
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        r.applicant,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        r.applicationId,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: _muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                Tooltip(
                                  message: '${r.screening}. ${r.screeningNote}',
                                  child: _tag(
                                    r.screening,
                                    _screeningColor(r.screening),
                                  ),
                                ),
                              ),
                              DataCell(Text(r.reviewMode)),
                              DataCell(
                                Tooltip(
                                  message: '${r.decision}\nPolicy: ${r.code}',
                                  child: _tag(
                                    r.decision,
                                    _decisionColor(r.decision),
                                  ),
                                ),
                              ),
                              DataCell(Text(_date(r.at))),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Inspect review details',
                                      onPressed: () => _details(r),
                                      icon: Icon(
                                        Icons.open_in_new_rounded,
                                        color: _colors.primary,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: _archived(r)
                                          ? 'Restore record'
                                          : (_canArchive(r)
                                                ? 'Archive completed record'
                                                : 'Unresolved case cannot be archived'),
                                      onPressed: _archived(r)
                                          ? () => _restoreEntry(r)
                                          : (_canArchive(r)
                                                ? () => _archiveEntry(r)
                                                : null),
                                      icon: Icon(
                                        _archived(r)
                                            ? Icons.unarchive_outlined
                                            : Icons.archive_outlined,
                                        color: _colors.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          if (results.length > shown.length) ...[
            const SizedBox(height: 12),
            Center(
              child: TextButton.icon(
                onPressed: () => setState(() => _visibleCount += 6),
                icon: const Icon(Icons.expand_more_rounded),
                label: const Text('Load more'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _details(_HistoryEntry record) async {
    final archived = _archived(record);
    final archiveReason = _archiveReason(record);
    final fields = [
      ('Review ID', record.id),
      ('Application ID', record.applicationId),
      ('Applicant', record.applicant),
      ('ID + selfie submission', record.evidence),
      ('Python screening result (simulated)', record.screening),
      ('Screening explanation', record.screeningNote),
      ('Review method', record.reviewMode),
      ('Final reviewer decision', record.decision),
      ('Policy reason code', record.code),
      ('Reviewer', record.reviewer),
      ('Reviewed at', _date(record.at)),
      ('Recorded rationale', record.notes),
      if (archived && archiveReason != null) ('Archive reason', archiveReason),
    ];
    final manageArchive = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => VerificationReviewDialog(
        title: 'Verification Review Details',
        subtitle: '${record.id} · ${record.applicationId}',
        icon: Icons.fact_check_outlined,
        width: 740,
        onClose: () => Navigator.pop(dialogContext),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _tag(record.decision, _decisionColor(record.decision)),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, bounds) {
                final twoColumns = bounds.maxWidth >= 520;
                final width = twoColumns
                    ? (bounds.maxWidth - 24) / 2
                    : bounds.maxWidth;
                return Wrap(
                  spacing: 24,
                  runSpacing: 10,
                  children: [
                    for (final (label, value) in fields)
                      SizedBox(
                        width: width,
                        child: _ReviewDetailField(label: label, value: value),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            onPressed: archived || _canArchive(record)
                ? () => Navigator.pop(dialogContext, true)
                : null,
            icon: Icon(
              archived ? Icons.unarchive_outlined : Icons.archive_outlined,
            ),
            label: Text(archived ? 'Restore' : 'Archive'),
          ),
        ],
      ),
    );
    if (!mounted || manageArchive != true) return;
    if (archived) {
      await _restoreEntry(record);
    } else {
      await _archiveEntry(record);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: ColoredBox(
      color: _colors.surfaceContainerLow,
      child: LayoutBuilder(
        builder: (context, c) {
          final compact = c.maxWidth < 650;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              compact ? 14 : 26,
              24,
              compact ? 14 : 26,
              45,
            ),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _header(compact),
                      const SizedBox(height: 22),
                      _metrics(),
                      const SizedBox(height: 20),
                      LayoutBuilder(
                        builder: (context, bounds) {
                          if (bounds.maxWidth < 800) {
                            return Column(
                              children: [
                                _analytics(),
                                const SizedBox(height: 14),
                                _workflow(),
                              ],
                            );
                          }
                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(child: _analytics()),
                                const SizedBox(width: 18),
                                Expanded(child: _workflow()),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 22),
                      _directory(),
                      const SizedBox(height: 14),
                      const VerificationNotice(
                        'Demonstration data. This history shows fictional screening and review records. Archiving changes record visibility and preserves the original decision.',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'The Tier 2 CSV contains approved application fields from the prototype repository.',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

class _ReviewDetailField extends StatelessWidget {
  const _ReviewDetailField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 3),
        SelectableText(
          value,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
      ],
    );
  }
}

class _ArchiveReviewDialog extends StatefulWidget {
  const _ArchiveReviewDialog({required this.record});

  final _HistoryEntry record;

  @override
  State<_ArchiveReviewDialog> createState() => _ArchiveReviewDialogState();
}

class _ArchiveReviewDialogState extends State<_ArchiveReviewDialog> {
  static const _customReason = 'Other reason';
  static const _reasons = [
    'Record Retention Policy: Completed Case',
    'Duplicate Entry',
    'Administrative Cleanup',
    'Applicant Request',
    _customReason,
  ];
  final _form = GlobalKey<FormState>();
  final _notes = TextEditingController();
  String? _reason;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  String get _archiveReason {
    final notes = _notes.text.trim();
    if (_reason == _customReason) return notes;
    return [?_reason, if (notes.isNotEmpty) notes].join('\n');
  }

  void _submit() {
    if (_form.currentState!.validate()) Navigator.pop(context, _archiveReason);
  }

  @override
  Widget build(BuildContext context) => VerificationReviewDialog(
    title: 'Archive review record?',
    subtitle: '${widget.record.applicationId} · ${widget.record.id}',
    width: 500,
    icon: Icons.archive_outlined,
    onClose: () => Navigator.pop(context),
    body: Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const VerificationNotice(
            'Archiving moves completed records out of active history and preserves the decision and audit history.',
          ),
          const SizedBox(height: 18),
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Archive reason',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final reason in _reasons)
                DropdownMenuItem(
                  value: reason,
                  child: Text(reason, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (reason) => setState(() => _reason = reason),
            validator: (reason) =>
                reason == null ? 'Select an archive reason.' : null,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _notes,
            minLines: 2,
            maxLines: 4,
            maxLength: 300,
            decoration: InputDecoration(
              labelText: _reason == _customReason
                  ? 'Reason (at least 10 characters)'
                  : 'Additional notes (optional)',
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
            ),
            validator: (_) {
              if (_reason == _customReason && _archiveReason.length < 10) {
                return 'Enter at least 10 characters.';
              }
              if (_archiveReason.length > 300) {
                return 'Use 300 characters or fewer for the reason and notes.';
              }
              return null;
            },
          ),
        ],
      ),
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: _submit,
        icon: const Icon(Icons.archive_outlined),
        label: const Text('Archive'),
      ),
    ],
  );
}

class _HistoryEntry {
  const _HistoryEntry(
    this.id,
    this.applicationId,
    this.applicant,
    this.at,
    this.screening,
    this.reviewMode,
    this.decision,
    this.reviewer,
    this.code,
    this.notes,
    this.evidence,
    this.screeningNote,
  );

  final String id;
  final String applicationId;
  final String applicant;
  final DateTime at;
  final String screening;
  final String reviewMode;
  final String decision;
  final String reviewer;
  final String code;
  final String notes;
  final String evidence;
  final String screeningNote;
}
