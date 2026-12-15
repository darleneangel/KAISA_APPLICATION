import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LguReportsPage extends StatefulWidget {
  const LguReportsPage({super.key});

  @override
  State<LguReportsPage> createState() => _LguReportsPageState();
}

class _LguReportsPageState extends State<LguReportsPage> {
  void _openPrivateReports() {
    final reports = Supabase.instance.client
        .from('kaisa_event_private_reports')
        .select(
          'category, explanation, created_at, event_id, kaisa_events(title)',
        )
        .order('created_at', ascending: false)
        .limit(50);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Private event reports'),
        content: SizedBox(
          width: 620,
          height: 420,
          child: FutureBuilder(
            future: reports,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Text(
                  'Could not load reports. Close and reopen this window to retry.',
                );
              }
              final rows = snapshot.data;
              if (rows == null) {
                return const Center(child: CircularProgressIndicator());
              }
              if (rows.isEmpty) {
                return const Text('No private event reports yet.');
              }
              return ListView.separated(
                itemCount: rows.length,
                separatorBuilder: (context, index) => const Divider(),
                itemBuilder: (context, index) {
                  final row = rows[index];
                  final event = row['kaisa_events'] as Map<String, dynamic>?;
                  final when = DateTime.tryParse('${row['created_at']}');
                  return ListTile(
                    title: Text(
                      '${row['category']} · ${event?['title'] ?? row['event_id']}',
                    ),
                    subtitle: SelectableText(
                      [
                        if (when != null) _date(when.toLocal()),
                        '${row['explanation']}',
                      ].join('\n'),
                    ),
                  );
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        spacing: 12,
        children: [
          Text(
            'Operations Reports',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const Text('Review submitted reports about community events.'),
          OutlinedButton.icon(
            onPressed: () => context.go('/lgu-admin/operations/participation'),
            icon: const Icon(Icons.bar_chart_outlined),
            label: const Text('Participation and CSV export'),
          ),
          FilledButton.icon(
            onPressed: _openPrivateReports,
            icon: const Icon(Icons.flag_outlined),
            label: const Text('Private event reports'),
          ),
        ],
      ),
    ),
  );
}
