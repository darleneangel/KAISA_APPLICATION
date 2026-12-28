import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'operations_audit_service.dart';
import 'operations_data_service.dart';
import 'operations_moderation_service.dart';

const _categories = [
  'All Decisions',
  'Resident Reports',
  'Administrative Holds',
  'Released Holds',
  'LGU Cancellations',
];

class EventModerationHistory extends StatefulWidget {
  const EventModerationHistory({super.key});

  @override
  State<EventModerationHistory> createState() =>
      _EventModerationHistoryState();
}

class _EventModerationHistoryState extends State<EventModerationHistory> {
  late Future<List<_HistoryRow>> _future = _load();
  String _category = _categories.first;
  String _query = '';

  static String? _adminCategory(String action) => switch (action) {
    'Placed On Hold' || 'Warning Acknowledged' || 'Review Requested' =>
      'Administrative Holds',
    'Hold Released' => 'Released Holds',
    'Cancelled' => 'LGU Cancellations',
    _ => null,
  };

  Future<Map<String, String>> _loadOrganizations() async {
    List<Map<String, dynamic>> links;
    try {
      links = await OperationsModerationService.instance.eventOrganizations();
    } on PostgrestException catch (error) {
      if (error.code != 'PGRST202') rethrow;
      final events = await OperationsDataService.instance.fetchEvents();
      return {for (final event in events) event.id: event.organizationName};
    }
    final names = <String, Set<String>>{};
    for (final link in links) {
      final eventId = '${link['event_id'] ?? ''}';
      if (eventId.isEmpty) continue;
      names.putIfAbsent(eventId, () => <String>{}).add(
        _text(link['organization_name']),
      );
    }
    return {
      for (final entry in names.entries)
        entry.key: (entry.value.toList()..sort()).join(', '),
    };
  }

  Future<List<_HistoryRow>> _load() async {
    final service = OperationsModerationService.instance;
    final results = await (
      service.fetchHistory(),
      const OperationsAuditService().load(),
      _loadOrganizations(),
    ).wait;
    final organizations = results.$3;
    final rows = <_HistoryRow>[
      for (final report in results.$1)
        _HistoryRow(
          event: report.title,
          organization: organizations['${report.data['event_id']}'] ??
              _text(report.data['organization_name']),
          category: 'Resident Reports',
          action: report.next,
          administrator: report.actor,
          at: _date(report.data['created_at']),
          reason: report.reason,
          reference: report.reportId,
          actorReference: report.actorId,
        ),
    ];
    final eventAudit = results.$2.records.where((record) => record.module == 'Event Management');
    for (final audit in eventAudit) {
      final category = _adminCategory(audit.action);
      if (category == null) continue;
      rows.add(_HistoryRow(
        event: _text(audit.subject, 'Event unavailable'),
        organization: organizations[audit.reference] ?? 'Not provided',
        category: category,
        action: audit.action,
        administrator: _text(audit.administrator, 'Operations administrator'),
        at: audit.createdAt,
        reason: _text(audit.description),
        reference: _text(audit.reference),
        actorReference: _text(audit.email),
        deadline: audit.updated['Deadline'],
        correctiveAction: audit.updated['Corrective Action'],
      ));
    }
    rows.sort((a, b) => b.at.compareTo(a.at));
    return rows;
  }

  static String _text(Object? value, [String fallback = 'Not provided']) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static DateTime _date(Object? value) =>
      DateTime.tryParse(value?.toString() ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  String _formatDate(DateTime value) {
    if (value.millisecondsSinceEpoch == 0) return 'Not recorded';
    final ph = value.toUtc().add(const Duration(hours: 8));
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ];
    final hour = ph.hour % 12 == 0 ? 12 : ph.hour % 12;
    final minute = ph.minute.toString().padLeft(2, '0');
    return '${months[ph.month - 1]} ${ph.day}, ${ph.year} · $hour:$minute ${ph.hour < 12 ? 'AM' : 'PM'} PHT';
  }

  void _refresh() => setState(() => _future = _load());

  Widget _categoryBadge(String category) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (category) {
      'LGU Cancellations' => colors.error,
      'Administrative Holds' => const Color(0xFFB45309),
      'Released Holds' => const Color(0xFF237A50),
      _ => colors.primary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(category, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<_HistoryRow>>(
    future: _future,
    builder: (context, snapshot) {
      final all = snapshot.data ?? const <_HistoryRow>[];
      final rows = all.where((row) {
        final matchesCategory = _category == 'All Decisions' || row.category == _category;
        final search = '${row.event} ${row.organization} ${row.category} ${row.action} ${row.administrator}'.toLowerCase();
        return matchesCategory && search.contains(_query.toLowerCase());
      }).toList();
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              const Text('Moderation history', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
              OutlinedButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Refresh')),
            ],
          ),
          const SizedBox(height: 4),
          const Text('Resident report and administrative event decisions · Read only · Philippine time'),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 250,
                child: DropdownButtonFormField<String>(
                  value: _category,
                  decoration: const InputDecoration(labelText: 'Category', border: OutlineInputBorder()),
                  items: [for (final category in _categories) DropdownMenuItem(value: category, child: Text(category))],
                  onChanged: (value) => setState(() => _category = value ?? _categories.first),
                ),
              ),
              SizedBox(
                width: 360,
                child: TextField(
                  onChanged: (value) => setState(() => _query = value.trim()),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Search event, organization or decision', border: OutlineInputBorder()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (snapshot.connectionState != ConnectionState.done)
            const Center(child: CircularProgressIndicator())
          else if (snapshot.hasError)
            const Text('Unable to load history. Check access and refresh.')
          else if (rows.isEmpty)
            const Card(child: Padding(padding: EdgeInsets.all(24), child: Text('No matching moderation decisions recorded.')))
          else
            LayoutBuilder(
              builder: (context, bounds) => Card(
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: math.max(bounds.maxWidth, 1160.0),
                    child: DataTable(
                    horizontalMargin: 20,
                    columnSpacing: 24,
                    headingRowColor: WidgetStatePropertyAll(Theme.of(context).colorScheme.surfaceContainerLow),
                    columns: const [
                      DataColumn(label: Text('Event')),
                      DataColumn(label: Text('Organization')),
                      DataColumn(label: Text('Category')),
                      DataColumn(label: Text('Action')),
                      DataColumn(label: Text('Administrator')),
                      DataColumn(label: Text('Date & Time (PHT)')),
                      DataColumn(label: Align(alignment: Alignment.centerRight, child: Text('Details'))),
                    ],
                    rows: [
                      for (final row in rows)
                        DataRow(cells: [
                          DataCell(Text(row.event, style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text(row.organization)),
                          DataCell(_categoryBadge(row.category)),
                          DataCell(Text(row.action, style: const TextStyle(fontWeight: FontWeight.w600))),
                          DataCell(Text(row.administrator)),
                          DataCell(Text(_formatDate(row.at))),
                          DataCell(Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(onPressed: () => _showDetails(row), child: const Text('View Details')),
                          )),
                        ]),
                    ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );

  void _showDetails(_HistoryRow row) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Decision details'),
      content: SingleChildScrollView(
        child: SelectableText([
          'Event: ${row.event}',
          'Organization: ${row.organization}',
          'Category: ${row.category}',
          'Action: ${row.action}',
          'Administrator: ${row.administrator}',
          'Date & time: ${_formatDate(row.at)}',
          'Reason: ${row.reason}',
          if (row.correctiveAction != null && row.correctiveAction!.isNotEmpty) 'Corrective action: ${row.correctiveAction}',
          if (row.deadline != null && row.deadline!.isNotEmpty) 'Deadline: ${row.deadline} PHT',
          'Record reference: ${row.reference}',
          'Administrator reference: ${row.actorReference}',
        ].join('\n')),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
    ),
  );
}

class _HistoryRow {
  const _HistoryRow({
    required this.event,
    required this.organization,
    required this.category,
    required this.action,
    required this.administrator,
    required this.at,
    required this.reason,
    required this.reference,
    required this.actorReference,
    this.deadline,
    this.correctiveAction,
  });
  final String event, organization, category, action, administrator, reason;
  final String reference, actorReference;
  final DateTime at;
  final String? deadline, correctiveAction;
}
