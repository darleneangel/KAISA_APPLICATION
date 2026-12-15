import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../resident/events/kaisa_events_repository.dart';
import '../community_affairs/verification_review_design.dart';
import 'operations_data_service.dart';
import 'operations_event_model.dart';

typedef OperationsEventDetail = ({OperationsEvent event, String? objectives});
typedef OperationsEventDetailLoader =
    Future<OperationsEventDetail?> Function(String);
typedef OperationsEventFeedbackLoader =
    Future<List<Map<String, dynamic>>?> Function(String);

Future<OperationsEventDetail?> _fetchDetails(String id) async {
  final event = await OperationsDataService.instance.fetchEvent(id);
  if (event == null || !event.isPublished) return null;
  String? objectives;
  try {
    final row = await Supabase.instance.client
        .from('kaisa_events')
        .select('objectives')
        .eq('id', id)
        .eq('status', 'published')
        .maybeSingle()
        .timeout(const Duration(seconds: 12));
    objectives = row?['objectives'] as String?;
  } catch (_) {
    // The Operations record still provides the event description.
  }
  return (event: event, objectives: objectives);
}

class OperationsEventDetailsDialog extends StatefulWidget {
  const OperationsEventDetailsDialog({
    super.key,
    required this.eventId,
    required this.title,
    this.loadDetails,
    this.loadFeedback,
  });

  final String eventId, title;
  final OperationsEventDetailLoader? loadDetails;
  final OperationsEventFeedbackLoader? loadFeedback;

  @override
  State<OperationsEventDetailsDialog> createState() =>
      _OperationsEventDetailsDialogState();
}

class _OperationsEventDetailsDialogState
    extends State<OperationsEventDetailsDialog> {
  late Future<OperationsEventDetail?> _details = _load();
  late Future<List<Map<String, dynamic>>?> _feedback = _loadFeedback();

  Future<OperationsEventDetail?> _load() =>
      (widget.loadDetails ?? _fetchDetails)(widget.eventId);

  Future<List<Map<String, dynamic>>?> _loadFeedback() =>
      (widget.loadFeedback ??
              KaisaEventsRepository.instance.getVerifiedFeedback)(
            widget.eventId,
          )
          .timeout(const Duration(seconds: 15));

  void _close() => Navigator.of(context).pop(true);

  @override
  Widget build(BuildContext context) => FutureBuilder<OperationsEventDetail?>(
    future: _details,
    builder: (context, state) {
      final detail = state.data;
      final event = detail?.event;
      return VerificationReviewDialog(
        width: 860,
        icon: Icons.event_outlined,
        title: event?.title ?? widget.title,
        subtitle: event == null
            ? 'Event details'
            : '${event.scheduleStatus} · ${event.category}\nOrganized by ${event.organizationName} · Event ID ${event.id}',
        onClose: _close,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Back to Organization'),
          ),
          FilledButton(onPressed: _close, child: const Text('Close')),
        ],
        body: state.connectionState != ConnectionState.done
            ? const Center(child: CircularProgressIndicator())
            : detail == null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.hasError
                        ? 'Unable to load this event. Check your connection and try again.'
                        : 'This event is no longer available.',
                  ),
                  TextButton(
                    onPressed: () => setState(() => _details = _load()),
                    child: const Text('Retry'),
                  ),
                ],
              )
            : _body(context, detail),
      );
    },
  );

  Widget _body(BuildContext context, OperationsEventDetail detail) {
    final event = detail.event;
    final theme = Theme.of(context);
    final objectives = detail.objectives?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _summary(context, event),
        Text('Event Overview & Objectives', style: theme.textTheme.titleLarge),
        VerificationPanel(
          tinted: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              SelectableText(event.description),
              if (objectives != null && objectives.isNotEmpty) ...[
                Text('Objectives', style: theme.textTheme.titleSmall),
                SelectableText(objectives),
              ],
            ],
          ),
        ),
        Text('Resident Feedback & Rating', style: theme.textTheme.titleLarge),
        FutureBuilder<List<Map<String, dynamic>>?>(
          future: _feedback,
          builder: (context, state) {
            if (state.connectionState != ConnectionState.done)
              return const LinearProgressIndicator();
            final reviews = state.data;
            if (reviews == null || state.hasError)
              return Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text('Unable to load resident feedback.'),
                  TextButton(
                    onPressed: () =>
                        setState(() => _feedback = _loadFeedback()),
                    child: const Text('Retry feedback'),
                  ),
                ],
              );
            if (reviews.isEmpty) return const Text('No verified feedback yet.');
            final average =
                reviews.fold<num>(
                  0,
                  (sum, row) => sum + (row['rating'] as num),
                ) /
                reviews.length;
            final comments = reviews.where(
              (row) => (row['feedback'] as String? ?? '').trim().isNotEmpty,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Chip(
                  label: Text(
                    '★ ${average.toStringAsFixed(2)} · ${reviews.length} reviews',
                  ),
                ),
                if (comments.isEmpty)
                  const Text('No written feedback yet.')
                else
                  _grid(
                    maxColumns: 2,
                    minimum: 240,
                    children: [
                      for (final review in comments)
                        VerificationPanel(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 6,
                            children: [
                              Text(
                                '★ ${review['rating']} / 5 · ${_reviewDate(context, review['created_at'])}',
                                style: theme.textTheme.labelMedium,
                              ),
                              SelectableText(review['feedback'] as String),
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _summary(BuildContext context, OperationsEvent event) {
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelSmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final valueStyle = theme.textTheme.bodyMedium!.copyWith(
      fontWeight: FontWeight.w600,
    );
    final detailStyle = theme.textTheme.bodySmall!.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final (date, time) = _schedule(context, event);
    final facts = <(String, String, String?)>[
      ('Date & Time', date, time),
      ('Venue', event.location, null),
      ('Registered', '${event.registrationCount} Residents', null),
      (
        'Attended',
        event.attendanceTracking == false && event.attendanceCount == 0
            ? 'Tracking disabled'
            : '${event.attendanceCount} Residents',
        null,
      ),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        const gap = 10.0;
        const padding = 14.0;
        final columns = bounds.maxWidth >= 610
            ? 4
            : bounds.maxWidth >= 300
            ? 2
            : 1;
        final width = (bounds.maxWidth - gap * (columns - 1)) / columns;
        double measure(String value, TextStyle style) {
          final painter = TextPainter(
            text: TextSpan(
              text: value,
              style: DefaultTextStyle.of(context).style.merge(style),
            ),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: width - 2 * padding);
          final height = painter.height;
          painter.dispose();
          return height;
        }

        // Use the tallest card at this width, including wrapped venue and time text.
        var height = 96.0;
        for (final (label, value, detail) in facts) {
          final contentHeight =
              measure(label, labelStyle) +
              5 +
              measure(value, valueStyle) +
              (detail == null ? 0 : measure(detail, detailStyle));
          final cardHeight = (2 * padding + contentHeight).ceilToDouble();
          if (cardHeight > height) height = cardHeight;
        }

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (label, value, detail) in facts)
              SizedBox(
                key: ValueKey('event-summary-$label'),
                width: width,
                height: height,
                child: VerificationPanel(
                  tinted: true,
                  padding: const EdgeInsets.all(padding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: labelStyle),
                      const Spacer(),
                      const SizedBox(height: 5),
                      Text(value, style: valueStyle),
                      if (detail != null) Text(detail, style: detailStyle),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  (String, String?) _schedule(BuildContext context, OperationsEvent event) {
    final start = event.startsAt;
    if (start == null) return ('Unavailable', null);
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    String date(DateTime value) =>
        '${months[value.month - 1]} ${value.day}, ${value.year}';
    final local = MaterialLocalizations.of(context);
    String time(DateTime value) => local.formatTimeOfDay(
      TimeOfDay.fromDateTime(value),
      alwaysUse24HourFormat: false,
    );
    final end = event.endsAt;
    if (end == null) return (date(start), time(start));
    final endTime = DateUtils.isSameDay(start, end)
        ? time(end)
        : '${date(end)} · ${time(end)}';
    return (date(start), '${time(start)} – $endTime');
  }

  String _reviewDate(BuildContext context, Object? value) {
    final date = DateTime.tryParse(
      '$value',
    )?.toUtc().add(const Duration(hours: 8));
    return date == null
        ? 'Date unavailable'
        : MaterialLocalizations.of(context).formatMediumDate(date);
  }

  Widget _grid({
    required int maxColumns,
    required double minimum,
    required List<Widget> children,
  }) => LayoutBuilder(
    builder: (context, bounds) {
      const gap = 10.0;
      final columns = ((bounds.maxWidth + gap) / (minimum + gap)).floor().clamp(
        1,
        maxColumns,
      );
      final width = (bounds.maxWidth - gap * (columns - 1)) / columns;
      return Column(
        spacing: gap,
        children: [
          for (var first = 0; first < children.length; first += columns)
            IntrinsicHeight(
              child: Row(
                spacing: gap,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final child in children.skip(first).take(columns))
                    SizedBox(width: width, child: child),
                ],
              ),
            ),
        ],
      );
    },
  );
}
