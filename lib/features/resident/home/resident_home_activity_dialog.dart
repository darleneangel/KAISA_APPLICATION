import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/kaisa_pdf_report.dart';
import '../events/kaisa_events_repository.dart';
import '../widgets/kaisa_resident_design.dart';
import 'resident_home_data.dart';

Future<String?> showHomeActivity(
  BuildContext context, {
  required String title,
  required HomeActivityFilter filter,
}) {
  final client = Supabase.instance.client;
  final uid = client.auth.currentUser?.id;
  return showDialog<String>(
    context: context,
    builder: (_) => HomeActivityResultsDialog(
      title: title,
      kind: filter.kind,
      load: () => loadHomeActivity(client, filter),
      canView: () => uid != null && uid == client.auth.currentUser?.id,
      coverUrl: KaisaEventsRepository.instance.coverImageUrl,
    ),
  );
}

class HomeActivityResultsDialog extends StatefulWidget {
  const HomeActivityResultsDialog({
    super.key,
    required this.title,
    required this.kind,
    required this.load,
    required this.canView,
    required this.coverUrl,
  });

  final String title;
  final HomeActivityKind kind;
  final Future<List<Map<String, dynamic>>> Function() load;
  final bool Function() canView;
  final String? Function(String?) coverUrl;

  @override
  State<HomeActivityResultsDialog> createState() =>
      _HomeActivityResultsDialogState();
}

class _HomeActivityResultsDialogState extends State<HomeActivityResultsDialog> {
  late var _future = widget.load();
  bool get _attendance => widget.kind == HomeActivityKind.attendance;

  @override
  Widget build(BuildContext context) {
    final theme = KaisaTypography.homeTheme(context);
    final colors = theme.colorScheme;
    return Theme(
      data: theme,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        backgroundColor: colors.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: colors.outlineVariant),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700, maxHeight: 720),
          child: SizedBox(
            width: 700,
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snapshot) {
                final allowed = widget.canView();
                final loading =
                    allowed && snapshot.connectionState != ConnectionState.done;
                final rows = allowed && !loading ? snapshot.data : null;
                final count = rows?.length;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ColoredBox(
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: colors.primaryContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                _attendance
                                    ? Icons.fact_check_outlined
                                    : Icons.event_note_outlined,
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.title,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _attendance
                                        ? 'Events with verified attendance in this selection.'
                                        : 'Your event registrations in this selection.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                  if (count != null) ...[
                                    const SizedBox(height: 8),
                                    _ActivityBadge(
                                      label:
                                          '$count ${count == 1 ? 'result' : 'results'}',
                                      icon: Icons.list_alt_outlined,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Close activity details',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(16),
                        itemCount: rows == null || rows.isEmpty
                            ? 1
                            : rows.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          if (loading) {
                            return const Padding(
                              padding: EdgeInsets.all(18),
                              child: Center(
                                child: CircularProgressIndicator(
                                  semanticsLabel: 'Loading activity',
                                ),
                              ),
                            );
                          }
                          if (rows == null) {
                            return Column(
                              children: [
                                const Text('Unable to load your activity.'),
                                if (allowed)
                                  TextButton(
                                    onPressed: () =>
                                        setState(() => _future = widget.load()),
                                    child: const Text('Retry'),
                                  ),
                              ],
                            );
                          }
                          if (rows.isEmpty) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Center(
                                child: Text('No events match this selection.'),
                              ),
                            );
                          }
                          final row = rows[index];
                          return _ActivityCard(
                            row: row,
                            attendance: _attendance,
                            coverUrl: widget.coverUrl,
                            onOpen: () {
                              if (widget.canView())
                                Navigator.pop(
                                  context,
                                  row['event_id'] as String,
                                );
                            },
                          );
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close'),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.row,
    required this.attendance,
    required this.coverUrl,
    required this.onOpen,
  });

  final Map<String, dynamic> row;
  final bool attendance;
  final String? Function(String?) coverUrl;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final event = row['event'] as Map<String, dynamic>?;
    final rawDate =
        event?['starts_at'] ??
        row[attendance ? 'checked_in_at' : 'registered_at'];
    final date = KaisaPdfReport.date(rawDate, withTime: true);
    final status = attendance
        ? 'Verified attendance'
        : switch (row['status']) {
            'registered' => 'Confirmed registration',
            'cancelled' => 'Cancelled registration',
            'attended' => 'Completed registration',
            _ => 'Status unavailable',
          };
    final cover = coverUrl(event?['cover_image_path'] as String?);
    final placeholder = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.event_outlined,
          size: 34,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: cover == null
          ? placeholder
          : Image.network(
              cover,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          event?['title'] as String? ?? 'Event details unavailable',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          event?['organization_name'] as String? ?? 'Organization unavailable',
          style: theme.textTheme.bodyMedium,
        ),
        Text(
          date == '—' ? 'Date unavailable' : '$date PHT',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            _ActivityBadge(
              label: status,
              icon: attendance
                  ? Icons.verified_outlined
                  : Icons.event_available_outlined,
              warning: row['status'] == 'cancelled',
            ),
            if (row['credited_hours'] case final num hours)
              _ActivityBadge(
                label: '$hours Bayanihan hours',
                icon: Icons.volunteer_activism_outlined,
              ),
          ],
        ),
        if (event != null) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(Icons.arrow_forward, size: 16),
            label: const Text('View Event Details'),
          ),
        ],
      ],
    );
    return DecoratedBox(
      decoration: KaisaResidentDesign.cardDecoration(context),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, bounds) => bounds.maxWidth < 460
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(height: 122, child: image),
                    const SizedBox(height: 10),
                    body,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 146, height: 106, child: image),
                    const SizedBox(width: 14),
                    Expanded(child: body),
                  ],
                ),
        ),
      ),
    );
  }
}

class _ActivityBadge extends StatelessWidget {
  const _ActivityBadge({
    required this.label,
    required this.icon,
    this.warning = false,
  });

  final String label;
  final IconData icon;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ink = warning ? colors.onErrorContainer : colors.onSecondaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: warning ? colors.errorContainer : colors.secondaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: ink),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
