import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import 'operations_moderation_model.dart';
import 'operations_moderation_service.dart';

class EventModerationHistory extends StatefulWidget {
  const EventModerationHistory({super.key});
  @override
  State<EventModerationHistory> createState() => _EventModerationHistoryState();
}

class _EventModerationHistoryState extends State<EventModerationHistory> {
  late Future<List<ModerationAction>> _future;
  String _query = '';
  DatabaseReconciler? _reconciler;
  @override
  void initState() {
    super.initState();
    _future = OperationsModerationService.instance.fetchHistory();
    _reconciler = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: const {'kaisa_event_private_reports': null},
      refresh: () async {
        _refresh();
        try {
          await _future;
        } catch (_) {
          /* The view displays the load error. */
        }
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  void _refresh() => setState(
    () => _future = OperationsModerationService.instance.fetchHistory(),
  );
  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xfff6f8f5),
    child: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Moderation history',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
            OutlinedButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('Refresh'),
            ),
          ],
        ),
        const Text('Recorded decisions • Read only • Philippine time'),
        const SizedBox(height: 16),
        TextField(
          onChanged: (value) =>
              setState(() => _query = value.trim().toLowerCase()),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            labelText: 'Search event, case ID or decision',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        FutureBuilder<List<ModerationAction>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done)
              return const Center(child: CircularProgressIndicator());
            if (snapshot.hasError || !snapshot.hasData)
              return const Text(
                'Unable to load history. Check access and refresh.',
              );
            final rows = snapshot.data!
                .where(
                  (r) => SearchQuery(
                    _query,
                  ).matches(['${r.title} ${r.reportId} ${r.next} ${r.actor}']),
                )
                .toList();
            if (rows.isEmpty)
              return const Card(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No matching moderation actions recorded.'),
                ),
              );
            return Column(
              children: [
                for (final r in rows)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            r.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 18,
                            ),
                          ),
                          Text('${r.previous} → ${r.next}'),
                          const Divider(),
                          Text(r.reason),
                          const SizedBox(height: 8),
                          Text('${r.actor} • ${r.date}'),
                          SelectableText(
                            'Actor reference: ${r.actorId}\nCase: ${r.reportId}',
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
