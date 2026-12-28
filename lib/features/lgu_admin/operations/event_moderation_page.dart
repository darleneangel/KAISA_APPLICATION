import '../../../core/widgets/action_reason.dart';
import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'operations_moderation_model.dart';
import 'operations_moderation_service.dart';

class EventModerationPage extends StatefulWidget {
  const EventModerationPage({super.key, this.loadReports});

  final Future<List<ModerationReport>> Function()? loadReports;
  @override
  State<EventModerationPage> createState() => _EventModerationPageState();
}

class _EventModerationPageState extends State<EventModerationPage> {
  final _service = OperationsModerationService.instance;
  final _search = TextEditingController();
  List<ModerationReport>? _rows;
  bool _loading = true, _failed = false, _saving = false;
  String _status = 'all';
  int _request = 0;
  DatabaseReconciler? _reconciler;
  @override
  void initState() {
    super.initState();
    _load();
    if (widget.loadReports != null) return;
    _reconciler = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: const {'kaisa_event_private_reports': null, 'kaisa_events': null},
      refresh: () async {
        if (!_loading && !_saving) await _load(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    final request = ++_request;
    if (!background) {
      setState(() {
        _loading = true;
        _failed = false;
        _rows = null;
      });
    }
    try {
      final rows = await (widget.loadReports ?? _service.fetchReports)();
      if (!mounted || request != _request) return;
      setState(() {
        _rows = rows;
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _rows = null;
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _review(ModerationReport report, String next) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _ReasonDialog(next: next),
    );
    if (!mounted || reason == null) return;
    setState(() => _saving = true);
    String message;
    try {
      await _service.review(report, next, reason);
      message = 'Decision recorded successfully.';
    } catch (_) {
      message =
          'Decision could not be confirmed. Refresh and check the current status before retrying.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    await _load();
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _details(ModerationReport r) async {
    final next = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(r.title),
        content: SizedBox(
          width: 640,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('${r.host} • ${moderationLabel(r.status)}'),
                const Divider(),
                if (r.historicalDuplicate)
                  const Text(
                    'Historical duplicate. Excluded from report counts.',
                  ),
                _field('Case reference', r.id),
                _field('Reported at', r.reportedAt),
                _field('Report category (allegation)', r.category),
                _field('Original explanation', r.explanation),
                const Divider(),
                _field(
                  'Event description',
                  moderationText(r.data['event_description']),
                ),
                _field('Venue', moderationText(r.data['location'])),
                _field('Event status', moderationText(r.data['event_status'])),
                _field('Starts', moderationDate(r.data['starts_at'])),
                _field('Ends', moderationDate(r.data['ends_at'])),
                if (r.data['latest_reason'] != null)
                  _field(
                    'Latest administrative reason',
                    moderationText(r.data['latest_reason']),
                  ),
                const Text(
                  'Case decisions do not change the event publication status.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (r.status == 'pending')
            FilledButton(
              onPressed: () => Navigator.pop(context, 'investigating'),
              child: const Text('Start investigation'),
            ),
          if (r.status == 'investigating') ...[
            OutlinedButton(
              onPressed: () => Navigator.pop(context, 'dismissed'),
              child: const Text('Dismiss report'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'resolved'),
              child: const Text('Resolve case'),
            ),
          ],
        ],
      ),
    );
    if (mounted && next != null) await _review(r, next);
  }

  Widget _field(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
        Text(value),
      ],
    ),
  );
  Widget _metric(String label, int value) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$value',
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: Color(0xff00492c),
            ),
          ),
          Text(label),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final primary = rows?.where((report) => !report.historicalDuplicate);
    final duplicateCount =
        rows?.where((report) => report.historicalDuplicate).length ?? 0;
    final showingDuplicates = _status == 'duplicates';
    final query = _search.text.trim().toLowerCase();
    final filtered = rows
        ?.where(
          (r) =>
              r.historicalDuplicate == showingDuplicates &&
              (showingDuplicates || _status == 'all' || r.status == _status) &&
              SearchQuery(
                query,
              ).matches(['${r.title} ${r.host} ${r.category} ${r.id}']),
        )
        .toList();
    return Material(
      color: const Color(0xfff9f9ff),
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Moderation queue',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              OutlinedButton.icon(
                onPressed: _loading || _saving ? null : _load,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Restricted workspace • Submitted allegations are not confirmed findings. Do not include unnecessary personal details in review notes.',
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_failed)
            const Text(
              'Unable to load moderation reports. Check access and refresh.',
            )
          else if (rows != null) ...[
            LayoutBuilder(
              builder: (context, bounds) {
                final columns = bounds.maxWidth >= 850
                    ? (duplicateCount > 0 ? 5 : 4)
                    : bounds.maxWidth >= 500
                    ? 2
                    : 1;
                final width = (bounds.maxWidth - 8 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: width,
                      child: _metric('Total reports', primary!.length),
                    ),
                    SizedBox(
                      width: width,
                      child: _metric(
                        'Pending review',
                        primary.where((r) => r.status == 'pending').length,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _metric(
                        'Investigating',
                        primary
                            .where((r) => r.status == 'investigating')
                            .length,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _metric(
                        'Closed cases',
                        primary.where((r) => r.closed).length,
                      ),
                    ),
                    if (duplicateCount > 0)
                      SizedBox(
                        width: width,
                        child: _metric('Historical duplicates', duplicateCount),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'Search event, host, category or case ID',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in [
                  'all',
                  'pending',
                  'investigating',
                  'resolved',
                  'dismissed',
                ])
                  ChoiceChip(
                    label: Text(s == 'all' ? 'All cases' : moderationLabel(s)),
                    selected: _status == s,
                    onSelected: (_) => setState(() => _status = s),
                  ),
                if (duplicateCount > 0)
                  ChoiceChip(
                    label: const Text('Historical duplicates'),
                    selected: showingDuplicates,
                    onSelected: (_) => setState(() => _status = 'duplicates'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (filtered!.isEmpty)
              const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No matching reports.'),
                ),
              ),
            if (filtered.isNotEmpty)
              LayoutBuilder(
                builder: (context, bounds) => Card(
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: (bounds.maxWidth - 8).clamp(0.0, double.infinity)),
                      child: DataTable(
                        columnSpacing: 16,
                        horizontalMargin: 16,
                        headingRowColor: const WidgetStatePropertyAll(
                          Color(0xfff0f3ff),
                        ),
                        columns: const [
                          DataColumn(label: Text('Event')),
                          DataColumn(label: Text('Organization')),
                          DataColumn(label: Text('Report Category')),
                          DataColumn(label: Text('Date Reported (PHT)')),
                          DataColumn(label: Text('Status')),
                          DataColumn(label: Text('Action')),
                        ],
                        rows: [
                          for (final report in filtered)
                            DataRow(
                              cells: [
                                DataCell(
                                  onTap: _saving ? null : () => _details(report),
                                  Text(
                                    report.historicalDuplicate
                                        ? '${report.title} (historical duplicate)'
                                        : report.title,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                DataCell(Text(report.host)),
                                DataCell(Text(report.category)),
                                DataCell(Text(report.reportedAt)),
                                DataCell(
                                  Chip(
                                    label: Text(moderationLabel(report.status)),
                                    backgroundColor: switch (report.status) {
                                      'pending' => const Color(0xfffff0c2),
                                      'investigating' => const Color(
                                        0xffdceafe,
                                      ),
                                      'resolved' => const Color(0xffd9f4e4),
                                      _ => const Color(0xffe7e9ed),
                                    },
                                  ),
                                ),
                                DataCell(
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: TextButton(
                                      onPressed: _saving
                                          ? null
                                          : () => _details(report),
                                      child: const Text('View Details'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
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

class _ReasonDialog extends StatefulWidget {
  final String next;
  const _ReasonDialog({required this.next});
  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  String? _code;
  final _controller = TextEditingController();

  List<String> get _codes => switch (widget.next) {
    'resolved' => const ['R09', 'R10'],
    'dismissed' => const ['R06', 'R10'],
    _ => const ['R05', 'R06', 'R10'],
  };

  bool get _canConfirm =>
      _code != null && (_code != 'R10' || _controller.text.trim().length >= 5);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = _code;
    return AlertDialog(
      title: Text('Confirm: ${moderationLabel(widget.next)}'),
      content: SizedBox(
        width: 450,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'This decision and its reason will be recorded in the administrative history.',
              ),
              const SizedBox(height: 16),
              ActionReason(
                codes: _codes,
                value: selected,
                onChanged: (value) => setState(() {
                  if (_code != value) _controller.clear();
                  _code = value;
                }),
              ),
              if (selected == 'R10') ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _controller,
                  maxLength: 2000,
                  minLines: 3,
                  maxLines: 5,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Specify other reason *',
                    helperText: 'Minimum 5 characters',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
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
          onPressed: !_canConfirm
              ? null
              : () => Navigator.pop(
                  context,
                  decisionReason(
                    _code!,
                    _code == 'R10' ? _controller.text : '',
                  ),
                ),
          child: const Text('Confirm decision'),
        ),
      ],
    );
  }
}
