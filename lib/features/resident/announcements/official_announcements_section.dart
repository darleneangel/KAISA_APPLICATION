import 'package:flutter/material.dart';
import 'resident_announcements_service.dart';
import 'resident_official_announcements_page.dart';

class OfficialAnnouncementsSection extends StatefulWidget {
  const OfficialAnnouncementsSection({super.key, required this.refreshRevision});
  final int refreshRevision;
  @override
  State<OfficialAnnouncementsSection> createState() => _OfficialAnnouncementsSectionState();
}

class _OfficialAnnouncementsSectionState extends State<OfficialAnnouncementsSection> {
  late Future<List<ResidentOfficialAnnouncement>> _future;
  @override
  void initState() { super.initState(); _future = const ResidentAnnouncementsService().fetch(); }
  @override
  void didUpdateWidget(covariant OfficialAnnouncementsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshRevision != widget.refreshRevision) {
      _future = const ResidentAnnouncementsService().fetch();
    }
  }
  void _refresh() => setState(() => _future = const ResidentAnnouncementsService().fetch());
  Future<void> _viewAll() async {
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(builder: (_) => const ResidentOfficialAnnouncementsPage()));
    if (mounted) _refresh();
  }
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 12, children: [
      Row(children: [Icon(Icons.campaign_outlined, color: theme.colorScheme.primary), const SizedBox(width: 8), Expanded(child: Text('Official LGU Announcements', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800))), IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh official announcements')]),
      Text('Official notices from Cavite City LGU', style: theme.textTheme.bodySmall),
      FutureBuilder<List<ResidentOfficialAnnouncement>>(future: _future, builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (snapshot.hasError) return Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _refresh, icon: const Icon(Icons.refresh), label: const Text('Official announcements unavailable · Retry')));
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return const Text('No published official announcements at this time.');
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
          for (final a in rows.take(3)) OfficialAnnouncementCard(announcement: a),
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: _viewAll, child: const Text('View all official announcements'))),
        ]);
      }),
    ]);
  }
}
