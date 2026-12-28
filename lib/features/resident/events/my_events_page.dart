import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/database_reconciler.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../widgets/resident_collection_page.dart';
import 'resident_event_card.dart';
import 'kaisa_events_repository.dart';

class MyEventsPage extends StatefulWidget {
  const MyEventsPage({super.key});
  @override
  State<MyEventsPage> createState() => _MyEventsPageState();
}

class _MyEventsPageState extends State<MyEventsPage> {
  String _filter = 'Upcoming';
  bool _loading = true;
  String? _error;
  List<KaisaEvent> _events = [];
  final _ratings = <String, Future<double?>>{};
  DatabaseReconciler? _sync;

  @override
  void initState() {
    super.initState();
    _reload();
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user != null) {
      _sync = DatabaseReconciler(
        client: client,
        tables: {
          'kaisa_events': null,
          'kaisa_event_registrations': PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: user.id,
          ),
        },
        refresh: () async {
          await _reload();
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
  }

  @override
  void dispose() {
    _sync?.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final all = await KaisaEventsRepository.instance.listEvents(
        registrationsOnly: true,
      );
      if (mounted) {
        setState(() {
          _events = all
              .where((event) => event.registrationStatus != null)
              .toList();
          _ratings.clear();
        });
      }
    } catch (e) {
      debugPrint('KAISA my events: $e');
      if (mounted) {
        setState(
          () => _error = 'Unable to load your registrations. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<KaisaEvent> _filtered(String filter) =>
      _events.where((e) => e.statusLabel == filter).toList();
  @override
  Widget build(BuildContext context) {
    final shown = _filtered(_filter)
      ..sort(
        (a, b) => _filter == 'Upcoming'
            ? a.startsAt.compareTo(b.startsAt)
            : b.startsAt.compareTo(a.startsAt),
      );

    return ResidentCollectionPage(
      title: 'My Events',
      description: 'Track your upcoming events and past registrations.',
      onRefresh: _reload,
      actions: [
        FilledButton.tonalIcon(
          onPressed: () => context.go('/resident/feed'),
          icon: const Icon(Icons.explore_outlined),
          label: const Text('Explore events'),
        ),
        IconButton(
          onPressed: _loading ? null : _reload,
          tooltip: 'Refresh registrations',
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in const [
              'Upcoming',
              'On Hold',
              'Completed',
              'Cancelled',
            ])
              ChoiceChip(
                selected: option == _filter,
                label: Text('$option (${_filtered(option).length})'),
                onSelected: (_) => setState(() => _filter = option),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (_loading)
          const LinearProgressIndicator(semanticsLabel: 'Loading registrations')
        else if (_error != null)
          ResidentCollectionNotice(
            icon: Icons.error_outline,
            title: _error!,
            action: TextButton(
              onPressed: _reload,
              child: const Text('Try again'),
            ),
          )
        else if (shown.isEmpty)
          ResidentCollectionNotice(
            icon: Icons.event_note_outlined,
            title: 'No ${_filter.toLowerCase()} events',
            message: _filter == 'Upcoming'
                ? 'Events you register for will appear here.'
                : null,
          )
        else
          KaisaAdaptiveCardGrid(
            children: [
              for (final event in shown)
                ResidentEventCard(
                  event: event,
                  compact: true,
                  fillHeight: false,
                  showRegistrationStatus: true,
                  rating: _ratings.putIfAbsent(
                    event.id,
                    () =>
                        KaisaEventsRepository.instance.getRatingSummary(event),
                  ),
                  onRegistrationChanged: _reload,
                ),
            ],
          ),
      ],
    );
  }
}
