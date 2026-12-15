import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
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
  bool _openedInitial = false;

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
      setState(() {
        _rows = rows;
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
      builder: (_) => _LiveReviewDialog(row: row, canReview: widget.pending),
    );
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Verification decision saved.')),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = KaisaTypography.homeTheme(context);
    final query = _search.text.trim().toLowerCase();
    final filtered =
        _rows
            .where(
              (row) =>
                  (_filter == 'All' ||
                      row['status'] == _filter.toLowerCase()) &&
                  [
                    'id',
                    'resident',
                    'status',
                    'id_type',
                    'reviewer',
                    'review_note',
                  ].any(
                    (field) => _value(row, field).toLowerCase().contains(query),
                  ),
            )
            .toList()
          ..sort((a, b) {
            final result =
                _value(
                  a,
                  widget.pending ? 'submitted_at' : 'reviewed_at',
                ).compareTo(
                  _value(b, widget.pending ? 'submitted_at' : 'reviewed_at'),
                );
            if (result == 0) return _value(a, 'id').compareTo(_value(b, 'id'));
            return _newest ? -result : result;
          });
    final pages = (filtered.length / _pageSize).ceil();
    final page = _page.clamp(0, pages == 0 ? 0 : pages - 1);
    final visible = filtered.skip(page * _pageSize).take(_pageSize);
    return Theme(
      data: theme,
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        child: ListView(
          padding: const EdgeInsets.all(22),
          children: [
            Text(
              widget.pending
                  ? 'Verification Applications'
                  : 'Verification Review History',
              style: theme.textTheme.headlineLarge,
            ),
            Text(
              widget.pending
                  ? 'Review submitted identity applications.'
                  : 'Review recorded identity verification decisions.',
            ),
            const SizedBox(height: 16),
            if (_loading)
              const LinearProgressIndicator()
            else if (_error != null)
              VerificationPanel(
                child: Wrap(
                  spacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(_error!),
                    OutlinedButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else
              VerificationPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${_rows.length} records',
                          style: theme.textTheme.titleMedium,
                        ),
                        if (!widget.pending) ...[
                          Chip(
                            label: Text(
                              '${_rows.where((row) => row['status'] == 'approved').length} approved',
                            ),
                          ),
                          Chip(
                            label: Text(
                              '${_rows.where((row) => row['status'] == 'rejected').length} disapproved',
                            ),
                          ),
                        ],
                        OutlinedButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Refresh'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 270,
                          child: TextField(
                            controller: _search,
                            onChanged: (_) => setState(() => _page = 0),
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              labelText: 'Search resident or reference',
                            ),
                          ),
                        ),
                        if (!widget.pending)
                          for (final value in ['All', 'Approved', 'Rejected'])
                            ChoiceChip(
                              label: Text(
                                value == 'Rejected' ? 'Disapproved' : value,
                              ),
                              selected: _filter == value,
                              onSelected: (_) => setState(() {
                                _filter = value;
                                _page = 0;
                              }),
                            ),
                        OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _newest = !_newest;
                            _page = 0;
                          }),
                          icon: const Icon(Icons.sort),
                          label: Text(
                            _newest ? 'Newest first' : 'Oldest first',
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    if (visible.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Text('No matching verification records.'),
                      ),
                    for (final row in visible) ...[
                      ListTile(
                        leading: const Icon(Icons.badge_outlined),
                        title: Text(
                          _value(row, 'resident'),
                          style: theme.textTheme.titleMedium,
                        ),
                        subtitle: Text(
                          '${_value(row, 'id_type')} · ${_date(context, row[widget.pending ? 'submitted_at' : 'reviewed_at'])}\n${_value(row, 'id')}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _details(row),
                      ),
                      const Divider(height: 1),
                    ],
                    if (pages > 1)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          IconButton(
                            onPressed: page > 0
                                ? () => setState(() => _page = page - 1)
                                : null,
                            tooltip: 'Previous page',
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text('Page ${page + 1} of $pages'),
                          IconButton(
                            onPressed: page + 1 < pages
                                ? () => setState(() => _page = page + 1)
                                : null,
                            tooltip: 'Next page',
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LiveReviewDialog extends StatefulWidget {
  const _LiveReviewDialog({required this.row, required this.canReview});
  final _Request row;
  final bool canReview;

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
        (_approve == true && !_checked) ||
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
      subtitle: _value(widget.row, 'resident'),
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
              ('Status', _value(widget.row, 'status')),
              if (!widget.canReview) ...[
                ('Reviewed', _date(context, widget.row['reviewed_at'])),
                ('Reviewed by', _value(widget.row, 'reviewer')),
                ('Decision explanation', _value(widget.row, 'review_note')),
                ('Remarks', _value(widget.row, 'review_remarks')),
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
                  : (value) => setState(() => _approve = value),
            ),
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
            onPressed: _saving || _loadingDocument ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save decision'),
          ),
      ],
    ),
  );
}
