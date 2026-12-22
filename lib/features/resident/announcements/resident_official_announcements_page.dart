import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';
import 'resident_announcements_service.dart';

class ResidentOfficialAnnouncementsPage extends StatefulWidget {
  const ResidentOfficialAnnouncementsPage({super.key});
  @override
  State<ResidentOfficialAnnouncementsPage> createState() =>
      _ResidentOfficialAnnouncementsPageState();
}

class _ResidentOfficialAnnouncementsPageState
    extends State<ResidentOfficialAnnouncementsPage> {
  late Future<List<ResidentOfficialAnnouncement>> _future;
  String _query = '';
  @override
  void initState() {
    super.initState();
    _future = const ResidentAnnouncementsService().fetch();
  }

  Future<void> _refresh() async {
    final next = const ResidentAnnouncementsService().fetch();
    setState(() => _future = next);
    try {
      await next;
    } catch (_) {
      /* FutureBuilder displays retry. */
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Official LGU Announcements'),
      actions: [
        IconButton(
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
          tooltip: 'Refresh',
        ),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 850),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 16,
                children: [
                  const Text('Cavite City LGU • Published official notices'),
                  TextField(
                    onChanged: (value) =>
                        setState(() => _query = value.trim().toLowerCase()),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: 'Search announcements',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  FutureBuilder<List<ResidentOfficialAnnouncement>>(
                    future: _future,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done)
                        return const LinearProgressIndicator();
                      if (snapshot.hasError)
                        return TextButton.icon(
                          onPressed: _refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text(
                            'Announcements unavailable · Retry',
                          ),
                        );
                      final rows = (snapshot.data ?? [])
                          .where(
                            (a) => SearchQuery(
                              _query,
                            ).matches(['${a.title} ${a.body} ${a.category}']),
                          )
                          .toList();
                      if (rows.isEmpty)
                        return const Text(
                          'No matching published announcements.',
                        );
                      return Column(
                        spacing: 12,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final a in rows)
                            OfficialAnnouncementCard(announcement: a),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

String officialAnnouncementDate(BuildContext context, DateTime timestamp) {
  final ph = timestamp.toUtc().add(const Duration(hours: 8));
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatMediumDate(ph)} · ${localizations.formatTimeOfDay(TimeOfDay(hour: ph.hour, minute: ph.minute))} PHT';
}

class OfficialAnnouncementCard extends StatelessWidget {
  const OfficialAnnouncementCard({super.key, required this.announcement});
  final ResidentOfficialAnnouncement announcement;
  @override
  Widget build(BuildContext context) {
    final a = announcement;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => _OfficialAnnouncementDetails(announcement: a),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 9,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    Icons.verified_outlined,
                    color: colors.primary,
                    size: 18,
                  ),
                  const Text(
                    'Cavite City LGU',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (a.priority != 'general')
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: a.priority == 'urgent'
                            ? colors.errorContainer
                            : colors.tertiaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        a.priority.toUpperCase(),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: a.priority == 'urgent'
                              ? colors.onErrorContainer
                              : colors.onTertiaryContainer,
                        ),
                      ),
                    ),
                ],
              ),
              Text(
                a.title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${a.category} · ${officialAnnouncementDate(context, a.publishedAt)}',
                style: theme.textTheme.bodySmall,
              ),
              Text(a.body, maxLines: 3, overflow: TextOverflow.ellipsis),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Read full announcement →',
                  style: TextStyle(
                    color: colors.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OfficialAnnouncementDetails extends StatelessWidget {
  const _OfficialAnnouncementDetails({required this.announcement});
  final ResidentOfficialAnnouncement announcement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final a = announcement;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final padding = compact ? 16.0 : 28.0;
    final urgent = a.priority == 'urgent';
    return Dialog(
      backgroundColor: colors.surface,
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? 12 : 30,
        vertical: 20,
      ),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 740),
        child: SizedBox(
          width: 820,
          key: const ValueKey('announcement-details-content'),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: colors.primaryContainer,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(padding, 12, 8, 12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.campaign_outlined,
                        color: colors.onPrimaryContainer,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Cavite City LGU',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              'Official announcement',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onPrimaryContainer,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close announcement',
                        color: colors.onPrimaryContainer,
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(padding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 16,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Chip(label: Text(a.category)),
                          Chip(
                            backgroundColor: urgent
                                ? colors.errorContainer
                                : colors.secondaryContainer,
                            label: Text(
                              a.priority.toUpperCase(),
                              style: TextStyle(
                                color: urgent
                                    ? colors.onErrorContainer
                                    : colors.onSecondaryContainer,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Semantics(
                        header: true,
                        child: Text(
                          a.title,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          border: Border.all(color: colors.outlineVariant),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 6,
                            children: [
                              Text(
                                'Published ${officialAnnouncementDate(context, a.publishedAt)}',
                              ),
                              if (a.updatedAt.isAfter(a.publishedAt))
                                Text(
                                  'Updated ${officialAnnouncementDate(context, a.updatedAt)}',
                                ),
                            ],
                          ),
                        ),
                      ),
                      SelectableText(
                        a.body,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: padding,
                  vertical: 10,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
