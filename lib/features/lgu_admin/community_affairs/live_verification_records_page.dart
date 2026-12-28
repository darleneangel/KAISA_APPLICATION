import '../../../core/widgets/action_reason.dart';
import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import 'community_analytics_export.dart';
import 'verification_review_design.dart';

typedef _Request = Map<String, dynamic>;

const _reasons = {
  'invalid_document': 'Invalid or unsupported identification document',
  'expired_document': 'Expired identification document',
  'unreadable_document': 'Blurry or unreadable document',
  'incomplete_document': 'Incomplete identification document',
  'information_mismatch': 'Personal information mismatch',
  'insufficient_information': 'Insufficient supporting information',
  'identity_unverified': 'Unable to verify identity',
  'residency_unverified': 'Unable to verify residency',
  'duplicate_request': 'Duplicate verification request',
  'other': 'Other (Please specify)',
};

String _value(_Request row, String key) {
  final value = row[key]?.toString().trim() ?? '';
  return value.isEmpty ? 'Not recorded' : value;
}

String _date(BuildContext context, Object? value) {
  final date = DateTime.tryParse(
    '$value',
  )?.toUtc().add(const Duration(hours: 8));
  if (date == null) return 'Not recorded';
  final local = MaterialLocalizations.of(context);
  return '${local.formatMediumDate(date)} · ${local.formatTimeOfDay(TimeOfDay.fromDateTime(date))} PHT';
}

class LiveVerificationRecordsPage extends StatefulWidget {
  const LiveVerificationRecordsPage({
    super.key,
    this.pending = false,
    this.requestId,
  });
  final bool pending;
  final String? requestId;

  @override
  State<LiveVerificationRecordsPage> createState() =>
      _LiveVerificationRecordsPageState();
}

class _LiveVerificationRecordsPageState
    extends State<LiveVerificationRecordsPage> {
  final _client = Supabase.instance.client;
  final _search = TextEditingController();
  static const _pageSize = 8;
  List<_Request> _rows = [];
  DatabaseReconciler? _sync;
  int _page = 0, _request = 0;
  bool _loading = true, _newest = true;
  String? _error;
  String _filter = 'All';
  bool _openedInitial = false, _archived = false, _archiveAvailable = false;
  Map<String, dynamic> _archives = {};

  @override
  void initState() {
    super.initState();
    _load();
    _sync = DatabaseReconciler(
      client: _client,
      tables: const {},
      refresh: () async {
        if (!_loading) await _load(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _sync?.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    final token = ++_request;
    final user = _client.auth.currentUser?.id;
    if (!background)
      setState(() {
        _loading = true;
        _error = null;
      });
    try {
      final data = await _client.rpc<List<dynamic>>(
        'kaisa_community_verification_records',
        params: {'p_pending': widget.pending},
      );
      if (!mounted || token != _request) return;
      if (user == null || user != _client.auth.currentUser?.id) {
        throw StateError('The authorized account changed.');
      }
      final rows = data.map((row) => _Request.from(row as Map)).toList();
      var archiveAvailable = false;
      var archives = <String, dynamic>{};
      if (!widget.pending) {
        try {
          archives = await _client.rpc<Map<String, dynamic>>(
            'kaisa_community_verification_archives',
          );
          archiveAvailable = true;
        } on PostgrestException catch (error) {
          if (error.code != 'PGRST202') rethrow;
        }
      }
      if (!mounted || token != _request || user != _client.auth.currentUser?.id)
        return;
      setState(() {
        _rows = rows;
        _archives = archives;
        _archiveAvailable = archiveAvailable;
        _loading = false;
        _error = null;
      });
      final initial = widget.requestId;
      if (!_openedInitial && initial != null) {
        _openedInitial = true;
        final match = rows.where((row) => row['id'] == initial).firstOrNull;
        if (match != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _details(match);
          });
        }
      }
    } catch (error) {
      if (!mounted || token != _request) return;
      setState(() {
        _rows = [];
        _loading = false;
        _error = error is PostgrestException && error.code == 'PGRST202'
            ? 'The live verification service is awaiting its database migration.'
            : 'Unable to load verification records. Check your Community Affairs access and retry.';
      });
    }
  }

  Future<void> _details(_Request row) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: !widget.pending,
      builder: (_) => _LiveReviewDialog(
        row: row,
        canReview: widget.pending,
        archive: _archives[row['id']] as Map?,
        onArchive: !widget.pending && !_archives.containsKey(row['id'])
            ? () => _archive(row)
            : null,
      ),
    );
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.pending
              ? 'Verification decision saved.'
              : 'Review record archived.',
        ),
      ),
    );
    await _load();
  }

  Future<bool?> _archive(_Request row) => showDialog<bool>(
    context: context,
    builder: (_) =>
        _ArchiveReviewDialog(row: row, available: _archiveAvailable),
  );

  Future<void> _summary(_Request row) async {
    final open = await showDialog<bool>(
      context: context,
      builder: (dialog) => VerificationReviewDialog(
        title: _value(row, 'resident'),
        subtitle: 'Application Summary',
        width: 490,
        body: VerificationFacts(
          fields: [
            ('Application ID', _value(row, 'id')),
            ('Applicant', _value(row, 'resident')),
            ('Request', 'Resident Tier 2'),
            ('ID type', _value(row, 'id_type')),
            ('Submitted', _date(dialog, row['submitted_at'])),
            ('Status', _decision(row)),
          ],
        ),
        onClose: () => Navigator.pop(dialog),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Close'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Open Review'),
          ),
        ],
      ),
    );
    if (mounted && open == true) await _details(row);
  }

  void _reset() => setState(() {
    _search.clear();
    _filter = 'All';
    _page = 0;
    _newest = true;
  });

  Future<void> _copy(Iterable<_Request> rows) async {
    String escape(Object? raw) {
      final value = raw?.toString() ?? '';
      final safe = RegExp(r'^[\s]*[=+@\-]|^[\r\n\t]').hasMatch(value)
          ? "'$value"
          : value;
      return '"${safe.replaceAll('"', '""')}"';
    }

    final csv = [
      const [
        'Application ID',
        'Applicant',
        'ID type',
        'Decision',
        'Submitted',
        'Reviewed',
        'Reviewer',
      ],
      for (final row in rows)
        [
          row['id'],
          row['resident'],
          row['id_type'],
          _decision(row),
          _date(context, row['submitted_at']),
          _date(context, row['reviewed_at']),
          row['reviewer'],
        ],
    ].map((row) => row.map(escape).join(',')).join('\r\n');
    try {
      await Clipboard.setData(ClipboardData(text: csv));
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('CSV copied.')));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not copy the CSV.')),
        );
    }
  }

  Future<void> _exportApproved(Iterable<_Request> rows) async {
    final data = [
      ['Application ID', 'Applicant', 'ID type', 'Approved at', 'Reviewer'],
      for (final row in rows)
        if (row['status'] == 'approved')
          [
            _value(row, 'id'),
            _value(row, 'resident'),
            _value(row, 'id_type'),
            _date(context, row['reviewed_at']),
            _value(row, 'reviewer'),
          ],
    ];
    try {
      await CommunityReportExport.saveRows(
        'kaisa_approved_tier_2',
        data,
        pdf: false,
      );
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export the approved records.'),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = KaisaTypography.homeTheme(context);
    final pending = widget.pending;
    final query = _search.text.trim().toLowerCase();
    final filtered =
        _rows.where((row) {
          return (pending || _archives.containsKey(row['id']) == _archived) &&
              (_filter == 'All' || row['status'] == _filter) &&
              SearchQuery(query).matches(
                [
                  'id',
                  'resident',
                  'status',
                  'id_type',
                  'reviewer',
                ].map((key) => row[key]),
              );
        }).toList()..sort((a, b) {
          final key = pending ? 'submitted_at' : 'reviewed_at';
          final first = DateTime.tryParse('${a[key]}');
          final second = DateTime.tryParse('${b[key]}');
          final date = (first?.millisecondsSinceEpoch ?? 0).compareTo(
            second?.millisecondsSinceEpoch ?? 0,
          );
          return date == 0
              ? _value(a, 'id').compareTo(_value(b, 'id'))
              : _newest
              ? -date
              : date;
        });
    final approved = _rows.where((row) => row['status'] == 'approved').length;
    final rejected = _rows.where((row) => row['status'] == 'rejected').length;
    final pages = (filtered.length / _pageSize).ceil();
    final page = _page.clamp(0, pages == 0 ? 0 : pages - 1);
    final visible = filtered.skip(page * _pageSize).take(_pageSize);
    final metrics = pending
        ? [
            ('Active applications', _rows.length, Icons.description_outlined),
            ('Needs action', _rows.length, Icons.assignment_late_outlined),
            ('Pending', _rows.length, Icons.hourglass_empty),
          ]
        : [
            ('History entries', _rows.length, Icons.fact_check_outlined),
            ('Approved', approved, Icons.verified_outlined),
            ('Disapproved', rejected, Icons.cancel_outlined),
            if (_archiveAvailable)
              ('Archived', _archives.length, Icons.archive_outlined),
          ];
    return Theme(
      data: theme,
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 12,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pending
                          ? 'KAISA / LGU VERIFICATION'
                          : 'KAISA / LGU VERIFICATION / AUDIT HISTORY',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      pending
                          ? 'Verification Applications'
                          : 'Verification Review History',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      pending
                          ? 'Review submitted Tier 2 identity applications.'
                          : 'Review completed identity decisions and reviewer remarks.',
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _loading ? null : _load,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: const Text('Refresh'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _loading || _error != null ? null : _reset,
                      icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                      label: const Text('Reset filters'),
                    ),
                    FilledButton.icon(
                      onPressed: filtered.isEmpty || _loading
                          ? null
                          : () => _copy(filtered),
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copy filtered CSV'),
                    ),
                    if (!pending)
                      FilledButton.icon(
                        onPressed:
                            !_loading &&
                                filtered.any(
                                  (row) => row['status'] == 'approved',
                                )
                            ? () => _exportApproved(filtered)
                            : null,
                        icon: const Icon(Icons.download, size: 16),
                        label: const Text('Export Approved Tier 2 CSV'),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (_loading)
              const LinearProgressIndicator(minHeight: 2)
            else if (_error != null)
              VerificationNotice(_error!)
            else ...[
              LayoutBuilder(
                builder: (context, box) {
                  final columns = box.maxWidth >= 720
                      ? metrics.length
                      : box.maxWidth >= 390
                      ? 2
                      : 1;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final (label, count, icon) in metrics)
                        SizedBox(
                          width: (box.maxWidth - (columns - 1) * 12) / columns,
                          child: VerificationPanel(
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$count',
                                        style: theme.textTheme.headlineSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                            ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        label,
                                        style: theme.textTheme.labelLarge,
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  icon,
                                  color: theme.colorScheme.primary,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              if (!pending && _rows.isNotEmpty) ...[
                const SizedBox(height: 14),
                VerificationPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Recorded review outcomes',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: LinearProgressIndicator(
                          value: approved / _rows.length,
                          minHeight: 8,
                          color: theme.colorScheme.primary,
                          backgroundColor: theme.colorScheme.errorContainer,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text('$approved approved  •  $rejected disapproved'),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              VerificationPanel(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pending
                                    ? 'Application directory'
                                    : 'Verification decision records',
                                style: theme.textTheme.titleMedium,
                              ),
                              Text('${filtered.length} matching records'),
                            ],
                          ),
                          if (!pending && _archiveAvailable)
                            SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment(
                                  value: false,
                                  label: Text('Active history'),
                                ),
                                ButtonSegment(
                                  value: true,
                                  label: Text('Archived'),
                                ),
                              ],
                              showSelectedIcon: false,
                              selected: {_archived},
                              onSelectionChanged: (value) => setState(() {
                                _archived = value.single;
                                _page = 0;
                              }),
                            ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    ColoredBox(
                      color: theme.colorScheme.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            SizedBox(
                              width: 252,
                              child: TextField(
                                controller: _search,
                                onChanged: (_) => setState(() => _page = 0),
                                decoration: const InputDecoration(
                                  isDense: true,
                                  prefixIcon: Icon(Icons.search, size: 17),
                                  hintText: 'Search applicant or ID',
                                ),
                              ),
                            ),
                            if (!pending)
                              DropdownButton<String>(
                                value: _filter,
                                items: const [
                                  DropdownMenuItem(
                                    value: 'All',
                                    child: Text('Decision: All'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'approved',
                                    child: Text('Approved'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'rejected',
                                    child: Text('Disapproved'),
                                  ),
                                ],
                                onChanged: (value) => setState(() {
                                  _filter = value ?? 'All';
                                  _page = 0;
                                }),
                              ),
                            OutlinedButton.icon(
                              onPressed: () => setState(() {
                                _newest = !_newest;
                                _page = 0;
                              }),
                              icon: const Icon(Icons.sort, size: 16),
                              label: Text(
                                _newest ? 'Newest first' : 'Oldest first',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (visible.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Text('No matching verification records.'),
                      )
                    else
                      LayoutBuilder(
                        builder: (context, box) {
                          final headings = pending
                              ? const [
                                  'Application',
                                  'ID type',
                                  'Submitted',
                                  'Status',
                                  'Actions',
                                ]
                              : const [
                                  'Application',
                                  'ID type',
                                  'Reviewer',
                                  'Decision',
                                  'Reviewed at',
                                  'Actions',
                                ];
                          return SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                              width: box.maxWidth < 760 ? 760 : box.maxWidth,
                              child: Table(
                                defaultVerticalAlignment:
                                    TableCellVerticalAlignment.middle,
                                columnWidths: const {
                                  0: FlexColumnWidth(1.8),
                                  1: FlexColumnWidth(1.1),
                                },
                                border: TableBorder(
                                  horizontalInside: BorderSide(
                                    color: theme.colorScheme.outlineVariant,
                                  ),
                                ),
                                children: [
                                  TableRow(
                                    decoration: BoxDecoration(
                                      color: theme
                                          .colorScheme
                                          .surfaceContainerHigh,
                                    ),
                                    children: [
                                      for (final heading in headings)
                                        _cell(
                                          Text(
                                            heading.toUpperCase(),
                                            style: theme.textTheme.labelSmall,
                                          ),
                                        ),
                                    ],
                                  ),
                                  for (final row in visible)
                                    TableRow(
                                      children: [
                                        _cell(
                                          Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                _value(row, 'resident'),
                                                style:
                                                    theme.textTheme.labelLarge,
                                              ),
                                              Text(
                                                _value(row, 'id'),
                                                style:
                                                    theme.textTheme.bodySmall,
                                              ),
                                            ],
                                          ),
                                        ),
                                        _cell(Text(_value(row, 'id_type'))),
                                        if (pending)
                                          _cell(
                                            Text(
                                              _date(
                                                context,
                                                row['submitted_at'],
                                              ),
                                            ),
                                          )
                                        else
                                          _cell(Text(_value(row, 'reviewer'))),
                                        _cell(_DecisionBadge(row)),
                                        if (!pending)
                                          _cell(
                                            Text(
                                              _date(
                                                context,
                                                row['reviewed_at'],
                                              ),
                                            ),
                                          ),
                                        _cell(
                                          Align(
                                            alignment: Alignment.centerLeft,
                                            child: TextButton(
                                              onPressed: () => pending
                                                  ? _summary(row)
                                                  : _details(row),
                                              child: const Text('View details'),
                                            ),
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
                    if (pages > 1)
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            OutlinedButton(
                              onPressed: page > 0
                                  ? () => setState(() => _page = page - 1)
                                  : null,
                              child: const Text('Previous'),
                            ),
                            Text('${page + 1} of $pages'),
                            OutlinedButton(
                              onPressed: page + 1 < pages
                                  ? () => setState(() => _page = page + 1)
                                  : null,
                              child: const Text('Next'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Widget _cell(Widget child) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  child: child,
);

String _decision(_Request row) => switch (row['status']) {
  'approved' => 'Approved',
  'rejected' => 'Disapproved',
  'pending' => 'Pending',
  _ => _value(row, 'status'),
};

class _DecisionBadge extends StatelessWidget {
  const _DecisionBadge(this.row);
  final _Request row;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = switch (row['status']) {
      'approved' => (scheme.primaryContainer, scheme.onPrimaryContainer),
      'rejected' => (scheme.errorContainer, scheme.onErrorContainer),
      _ => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
    };
    return Align(
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Text(
            _decision(row),
            style: TextStyle(fontSize: 11, color: foreground),
          ),
        ),
      ),
    );
  }
}

class _ArchiveReviewDialog extends StatefulWidget {
  const _ArchiveReviewDialog({required this.row, required this.available});
  final _Request row;
  final bool available;

  @override
  State<_ArchiveReviewDialog> createState() => _ArchiveReviewDialogState();
}

class _ArchiveReviewDialogState extends State<_ArchiveReviewDialog> {
  final _notes = TextEditingController();
  String? _reason, _error;
  bool _saving = false;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_reason == null || _saving || !widget.available) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc(
        'kaisa_community_archive_verification',
        params: {
          'p_request_id': widget.row['id'],
          'p_reason': _reason,
          'p_notes': _notes.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted)
        setState(() {
          _saving = false;
          _error =
              'Unable to archive this review. Refresh the directory and try again.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: VerificationReviewDialog(
      title: 'Archive review record?',
      subtitle: 'Application: ${_value(widget.row, 'id')}',
      width: 500,
      icon: Icons.archive_outlined,
      onClose: () {
        if (!_saving) Navigator.pop(context);
      },
      feedback: _error == null ? null : VerificationNotice(_error!),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VerificationNotice(
            widget.available
                ? 'Archiving hides this record from active history. The decision and audit history are retained.'
                : 'Archiving requires the Verification History archive migration.',
          ),
          const SizedBox(height: 14),
          const Text('Archive reason'),
          const SizedBox(height: 5),
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: const InputDecoration(hintText: 'Select a reason'),
            items: const [
              DropdownMenuItem(
                value: 'retention',
                child: Text('Record retention policy — completed case'),
              ),
              DropdownMenuItem(
                value: 'administrative',
                child: Text('Administrative record organization'),
              ),
            ],
            onChanged: _saving || !widget.available
                ? null
                : (value) => setState(() => _reason = value),
          ),
          const SizedBox(height: 12),
          const Text('Additional notes (optional)'),
          const SizedBox(height: 5),
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 3,
            maxLength: 400,
            enabled: !_saving && widget.available,
            decoration: const InputDecoration(
              hintText: 'Enter relevant administrative context',
            ),
          ),
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _saving || !widget.available || _reason == null
              ? null
              : _save,
          icon: const Icon(Icons.archive_outlined, size: 16),
          label: Text(_saving ? 'Archiving…' : 'Archive'),
        ),
      ],
    ),
  );
}

class _LiveReviewDialog extends StatefulWidget {
  const _LiveReviewDialog({
    required this.row,
    required this.canReview,
    this.archive,
    this.onArchive,
  });
  final _Request row;
  final bool canReview;
  final Map? archive;
  final Future<bool?> Function()? onArchive;

  @override
  State<_LiveReviewDialog> createState() => _LiveReviewDialogState();
}

class _LiveReviewDialogState extends State<_LiveReviewDialog> {
  final _other = TextEditingController();
  final _remarks = TextEditingController();
  bool? _approve;
  bool _checked = false, _saving = false, _loadingDocument = false;
  String? _reason, _error;

  @override
  void dispose() {
    _other.dispose();
    _remarks.dispose();
    super.dispose();
  }

  Future<void> _document() async {
    setState(() {
      _loadingDocument = true;
      _error = null;
    });
    try {
      final db = Supabase.instance.client;
      final path = await db.rpc<String>(
        'kaisa_community_verification_evidence',
        params: {'p_request_id': widget.row['id']},
      );
      final bytes = await db.storage.from('kaisa-identity').download(path);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          child: SizedBox(
            width: 700,
            height: 500,
            child: InteractiveViewer(
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          ),
        ),
      );
      if (mounted) setState(() => _checked = true);
    } catch (_) {
      if (mounted)
        setState(
          () => _error = 'Unable to open the private identification image.',
        );
    } finally {
      if (mounted) setState(() => _loadingDocument = false);
    }
  }

  Future<void> _save() async {
    if (_approve == null ||
        _saving ||
        (_approve == true && (!_checked || _reason != 'R01')) ||
        (_approve == false &&
            (_reason == null ||
                (_reason == 'other' && _other.text.trim().isEmpty)))) {
      setState(
        () => _error =
            'Review the evidence and complete the required decision fields.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc(
        'kaisa_community_decide_identity',
        params: {
          'p_request_id': widget.row['id'],
          'p_approve': _approve,
          'p_reason_code': _reason,
          'p_other': _other.text.trim(),
          'p_remarks': _remarks.text.trim(),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted)
        setState(() {
          _saving = false;
          _error = error is PostgrestException && error.code == '22023'
              ? error.message
              : 'Unable to save this decision. Check your access and retry.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: VerificationReviewDialog(
      title: widget.canReview
          ? 'Identity & Credential Review'
          : 'Verification Review Details',
      subtitle: '${_value(widget.row, 'resident')} · ${_decision(widget.row)}',
      onClose: () {
        if (!_saving) Navigator.pop(context);
      },
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VerificationFacts(
            fields: [
              ('Reference', _value(widget.row, 'id')),
              ('ID type', _value(widget.row, 'id_type')),
              ('Submitted', _date(context, widget.row['submitted_at'])),
              ('Decision', _decision(widget.row)),
              if (!widget.canReview) ...[
                ('Reviewed', _date(context, widget.row['reviewed_at'])),
                ('Reviewed by', _value(widget.row, 'reviewer')),
                ('Decision explanation', _value(widget.row, 'review_note')),
                ('Remarks', _value(widget.row, 'review_remarks')),
                (
                  'Policy reason code',
                  _value(widget.row, 'review_reason_code'),
                ),
                if (widget.archive case final archive?) ...[
                  ('Archived', _date(context, archive['archived_at'])),
                  (
                    'Archived by',
                    _value(Map<String, dynamic>.from(archive), 'actor'),
                  ),
                  (
                    'Archive reason',
                    archive['reason'] == 'retention'
                        ? 'Record retention policy — completed case'
                        : 'Administrative record organization',
                  ),
                  (
                    'Archive notes',
                    _value(Map<String, dynamic>.from(archive), 'notes'),
                  ),
                ],
              ],
            ],
          ),
          if (widget.canReview) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _loadingDocument || _saving ? null : _document,
              icon: const Icon(Icons.badge_outlined),
              label: Text(_loadingDocument ? 'Opening ID…' : 'View private ID'),
            ),
            ExpansionTile(
              title: const Text('View full application details'),
              children: [
                VerificationFacts(
                  fields: [
                    ('Application ID', _value(widget.row, 'id')),
                    ('Applicant', _value(widget.row, 'resident')),
                    ('Request type', 'Resident Tier 2'),
                  ],
                ),
              ],
            ),
            const Divider(),
            Text(
              'Manual review decision',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<bool>(
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Decision'),
              items: const [
                DropdownMenuItem(value: true, child: Text('Approve')),
                DropdownMenuItem(value: false, child: Text('Disapprove')),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() {
                      _approve = value;
                      _reason = null;
                    }),
            ),
            if (_approve == true)
              DropdownButtonFormField<String>(
                hint: const Text('Select a reason'),
                items: [
                  DropdownMenuItem(
                    value: 'R01',
                    child: Text(reasonLabel('R01')),
                  ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _reason = value),
              ),
            if (_approve == true && _reason == 'R01')
              const ReasonDefinition(code: 'R01'),
            if (_approve == false) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Disapproval reason',
                ),
                items: [
                  for (final option in _reasons.entries)
                    DropdownMenuItem(
                      value: option.key,
                      child: Text(
                        option.value,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _reason = value),
              ),
              if (_reason == 'other')
                TextField(
                  controller: _other,
                  onChanged: (_) => setState(() {}),
                  enabled: !_saving,
                  maxLength: 400,
                  decoration: const InputDecoration(
                    labelText: 'Specify the reason',
                  ),
                ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _remarks,
              enabled: !_saving,
              maxLength: 400,
              decoration: const InputDecoration(
                labelText: 'Additional remarks (optional)',
              ),
            ),
          ],
        ],
      ),
      feedback: _error == null ? null : VerificationNotice(_error!),
      actions: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        if (widget.canReview)
          FilledButton(
            onPressed:
                _saving ||
                    _loadingDocument ||
                    _approve == null ||
                    _reason == null ||
                    (_approve == true && !_checked) ||
                    (_reason == 'other' && _other.text.trim().isEmpty)
                ? null
                : _save,
            child: Text(_saving ? 'Saving…' : 'Save decision'),
          ),
        if (widget.onArchive case final open?)
          FilledButton.icon(
            onPressed: () async {
              final archived = await open();
              if (context.mounted && archived == true) {
                Navigator.pop(context, true);
              }
            },
            icon: const Icon(Icons.archive_outlined, size: 16),
            label: const Text('Archive'),
          ),
      ],
    ),
  );
}
