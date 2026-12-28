import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/widgets/action_reason.dart';
import 'operations_event_details_dialog.dart';
import 'operations_moderation_service.dart';

const eventDecisionLabels = {
  'hold': 'Place Event on Hold',
  'release': 'Release Hold',
  'cancel': 'Cancel Event',
};

Future<void> confirmEventCancellation(
  BuildContext context,
  Future<void> Function() cancel,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Confirm event cancellation'),
      content: const Text(
        'Cancellation is permanent. The event will be removed from public discovery and new registrations will stop. Existing registrations, attendance, feedback and audit history will be preserved.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Back'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(dialogContext).colorScheme.error,
            foregroundColor: Theme.of(dialogContext).colorScheme.onError,
          ),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Confirm Cancellation'),
        ),
      ],
    ),
  );
  if (context.mounted && confirmed == true) await cancel();
}

String eventDecisionError(Object error) {
  if (error is StateError) {
    return 'Check your Operations administrator access and sign in again.';
  }
  if (error is! PostgrestException) {
    return 'Could not confirm the decision. Refresh the event before retrying.';
  }
  switch (error.code) {
    case 'PGRST202':
    case '42883':
      return 'Event moderation is unavailable. Ask an administrator to apply the event holds migration and refresh the Supabase schema cache.';
    case '42501':
      return 'Operations administrator access is required. Check your account permissions.';
    case '23P01':
      return 'The venue is already reserved for this time. Choose another venue or reschedule before release.';
    case 'P0002':
      return 'This event is no longer available. Refresh the event list.';
  }
  return switch (error.message) {
    'KAISA_INVALID_EVENT_TRANSITION' =>
      'This action is unavailable for the current event status. Refresh the event and check its end time.',
    'KAISA_INVALID_DEADLINE' =>
      'Choose today or a later compliance deadline in PHT.',
    'KAISA_INVALID_REASON' =>
      'Select a valid reason and provide an explanation for Other.',
    'KAISA_INVALID_EVENT_SCHEDULE' =>
      'Check the venue and event times. The start must be at least one day ahead in PHT and the end must follow the start.',
    'KAISA_ORG_ADMIN_NOT_AUTHORIZED' =>
      'Check your organization administrator permissions.',
    'KAISA_EVENT_UNAVAILABLE' =>
      'This event is no longer available. Refresh the event list.',
    _ => error.message,
  };
}

Future<void> showEventDecision(
  BuildContext context, {
  required String id,
  required String title,
  required String action,
  required Future<void> Function(Map<String, dynamic>) save,
  required Future<void> Function() refresh,
}) async {
  final params = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (_) => _DecisionDialog(id: id, title: title, action: action),
  );
  if (!context.mounted || params == null) return;
  try {
    await save(params);
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(eventDecisionError(error))));
    }
  }
  if (context.mounted) await refresh();
}

class EventDecisionsPage extends StatefulWidget {
  const EventDecisionsPage({super.key});

  @override
  State<EventDecisionsPage> createState() => _EventDecisionsPageState();
}

class _EventDecisionsPageState extends State<EventDecisionsPage> {
  final _service = OperationsModerationService.instance;
  late var _events = _service.eventDecisions();
  bool _saving = false;

  void _refresh() => setState(() => _events = _service.eventDecisions());

  Future<void> _decide(Map<String, dynamic> event, String action) async {
    if (action == 'cancel') {
      final params = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _DecisionDialog(
          id: event['id'] as String,
          title: event['title'] as String,
          action: action,
        ),
      );
      if (!mounted || params == null) return;
      await confirmEventCancellation(context, () async {
        await _commit(params);
      });
      return;
    }
    await _saveDecision(event, action);
  }

  Future<void> _commit(Map<String, dynamic> params) async {
    if (mounted) setState(() => _saving = true);
    try {
      await _service.decideEvent(params);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(eventDecisionError(error))),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _events = _service.eventDecisions();
        });
      }
    }
  }

  Future<void> _saveDecision(Map<String, dynamic> event, String action) async {
    await showEventDecision(
      context,
      id: event['id'] as String,
      title: event['title'] as String,
      action: action,
      save: _service.decideEvent,
      refresh: () async => _refresh(),
    );
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _events,
        builder: (context, snapshot) {
          final rows = snapshot.data
                  ?.where((event) => event['status'] == 'on_hold')
                  .toList() ??
              const <Map<String, dynamic>>[];
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Active Holds', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, fontFamily: 'Outfit')),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : _refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
              const Text('Review held events and organization responses.'),
              const SizedBox(height: 16),
              if (_saving ||
                  snapshot.connectionState != ConnectionState.done)
                const LinearProgressIndicator()
              else if (snapshot.hasError)
                Text(eventDecisionError(snapshot.error!))
              else if (rows.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No active event holds'),
                  ),
                )
              else
                LayoutBuilder(builder: (context, bounds) => Card(
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: bounds.maxWidth < 1160 ? 1160 : bounds.maxWidth,
                      child: DataTable(
                        headingRowColor: const WidgetStatePropertyAll(Color(0xfff0f3ff)),
                        columns: const [
                          DataColumn(label: Text('Event')),
                          DataColumn(label: Text('Organization')),
                          DataColumn(label: Text('Hold Reason')),
                          DataColumn(label: Text('Deadline')),
                          DataColumn(label: Text('Organization Response')),
                          DataColumn(label: Text('Status')),
                          DataColumn(label: Text('Action')),
                        ],
                        rows: [for (final event in rows) DataRow(cells: [
                          DataCell(Text('${event['title'] ?? 'Event'}', style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text('${event['organization'] ?? 'Not recorded'}')),
                          DataCell(Text('${event['warning']?['reason'] ?? 'Not recorded'}')),
                          DataCell(Text('${event['warning']?['deadline'] ?? 'No deadline'}')),
                          DataCell(Chip(
                            label: Text(event['warning']?['requested'] == true ? 'Review requested' : event['warning']?['acknowledged'] == true ? 'Acknowledged' : 'Awaiting acknowledgment'),
                            backgroundColor: event['warning']?['requested'] == true
                                ? const Color(0xffdceafe)
                                : event['warning']?['acknowledged'] == true
                                ? const Color(0xffd9f4e4)
                                : const Color(0xfffff0c2),
                          )),
                          DataCell(Chip(label: Text(event['warning']?['overdue'] == true ? 'Overdue' : 'On Hold'), backgroundColor: event['warning']?['overdue'] == true ? const Color(0xffffdad6) : const Color(0xfffff0c2))),
                          DataCell(TextButton(onPressed: _saving ? null : () => showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
                            title: Text('${event['title'] ?? 'Event'}'),
                            content: SizedBox(width: 700, child: SingleChildScrollView(child: _eventCard(event))),
                            actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Close'))],
                          )), child: const Text('View Details'))),
                        ])],
                      ),
                    ),
                  ),
                )),
            ],
          );
        },
      );

  Widget _eventCard(Map<String, dynamic> event) {
    final warning = event['warning'];
    final held = event['status'] == 'on_hold';
    final startDate = DateTime.tryParse('${event['starts_at'] ?? ''}')
        ?.toUtc()
        .add(const Duration(hours: 8));
    final start = startDate == null
        ? 'Schedule unavailable'
        : '${startDate.year}-${startDate.month.toString().padLeft(2, '0')}-${startDate.day.toString().padLeft(2, '0')} ${startDate.hour.toString().padLeft(2, '0')}:${startDate.minute.toString().padLeft(2, '0')} PHT';
    final endDate = DateTime.tryParse('${event['ends_at'] ?? ''}')
        ?.toUtc()
        .add(const Duration(hours: 8));
    final schedule = endDate == null
        ? start
        : '$start – ${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')} ${endDate.hour.toString().padLeft(2, '0')}:${endDate.minute.toString().padLeft(2, '0')} PHT';
    final deadline = DateTime.tryParse('${warning?['deadline'] ?? ''}')
        ?.toUtc()
        .add(const Duration(hours: 8));
    final deadlineLabel = deadline == null
        ? 'No deadline'
        : '${deadline.year}-${deadline.month.toString().padLeft(2, '0')}-${deadline.day.toString().padLeft(2, '0')} PHT';
    if (!held) return const SizedBox.shrink();
    return Card(
      child: ExpansionTile(
        initiallyExpanded: true,
        title: Text('${event['title']}'),
        subtitle: Text(
          [
            event['organization'],
            event['location'],
            schedule,
            if (held)
              'On Hold'
            else if (event['status'] == 'cancelled')
              'Cancelled',
            if (warning?['overdue'] == true) 'Overdue',
            if (warning?['requested'] == true) 'Review requested',
            if (warning?['acknowledged'] == true) 'Warning acknowledged',
          ].join(' · '),
        ),
        childrenPadding: const EdgeInsets.all(16),
        children: [
          if (held)
            Text(
              "Reason: ${warning?['reason'] ?? 'Not provided'}\n"
              "Required corrective action: ${warning?['corrective_action'] ?? 'Not provided'}\n"
              "Compliance deadline: $deadlineLabel\n"
              "Acknowledgment: ${warning?['acknowledged'] == true ? 'Acknowledged' : 'Awaiting acknowledgment'}\n"
              "Review request: ${warning?['requested'] == true ? 'Requested' : 'Not requested'}",
            ),
          if (held)
            Wrap(
              spacing: 12,
              children: [
                OutlinedButton(
                  onPressed: _saving
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => OperationsEventDetailsDialog(
                            eventId: event['id'] as String,
                            title: event['title'] as String,
                            allowUnpublished: true,
                          ),
                        ),
                  child: const Text('View Details'),
                ),
                for (final action in [
                  if (held && event['releasable'] == true) 'release',
                  'cancel',
                ])
                  OutlinedButton(
                    onPressed: _saving ? null : () => _decide(event, action),
                    child: Text(eventDecisionLabels[action]!),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog({
    required this.id,
    required this.title,
    required this.action,
  });
  final String id, title, action;

  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  final _form = GlobalKey<FormState>();
  String? _code;
  String? _other;
  DateTime? _deadline;

  Future<void> _chooseDate() async {
    final now = DateTime.now().toUtc().add(const Duration(hours: 8));
    final today = DateTime(now.year, now.month, now.day);
    final date = await showDatePicker(
      context: context,
      initialDate: _deadline ?? today,
      firstDate: today,
      lastDate: DateTime(now.year + 10),
    );
    if (mounted && date != null) setState(() => _deadline = date);
  }

  @override
  Widget build(BuildContext context) {
    final hold = widget.action == 'hold';
    final label = eventDecisionLabels[widget.action]!;
    return AlertDialog(
      title: Text(label),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.title),
              ActionReason(
                codes: widget.action == 'release'
                    ? const ['R01', 'R09']
                    : const ['R02', 'R03', 'R05', 'R06', 'R07', 'R08'],
                value: _code,
                onChanged: (code) => setState(() {
                  _code = code;
                  _other = null;
                }),
              ),
              if (_code == 'R10')
                TextFormField(
                  maxLength: 500,
                  decoration: const InputDecoration(labelText: 'Explanation *'),
                  onChanged: (value) => _other = value.trim(),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter a reason.'
                      : null,
                ),
              if (hold) ...[
                TextButton(
                  onPressed: _chooseDate,
                  child: Text(
                    _deadline == null
                        ? 'Set optional deadline (PHT)'
                        : 'Deadline ${_deadline!.toIso8601String().substring(0, 10)} PHT',
                  ),
                ),
                if (_deadline != null)
                  TextButton(
                    onPressed: () => setState(() => _deadline = null),
                    child: const Text('Clear deadline'),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Back'),
        ),
        FilledButton(
          onPressed: () {
            if (!_form.currentState!.validate()) return;
            Navigator.pop(context, <String, dynamic>{
              'p_event': widget.id,
              'p_action': widget.action,
              'p_code': _code,
              'p_other': _other,
              'p_deadline': _deadline?.toIso8601String().substring(0, 10),
            });
          },
          child: Text(label),
        ),
      ],
    );
  }
}
