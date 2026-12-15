import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/database_reconciler.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../widgets/resident_collection_page.dart';
import 'kaisa_organizations_repository.dart';
import 'resident_organization_directory_card.dart';

class MyOrganizationsPage extends StatefulWidget {
  const MyOrganizationsPage({super.key});
  @override
  State<MyOrganizationsPage> createState() => _MyOrganizationsPageState();
}

class _MyOrganizationsPageState extends State<MyOrganizationsPage> {
  bool _showRequests = false;
  String? _filter;
  List<KaisaOrganization> organizations = [];
  final _repository = KaisaOrganizationsRepository.instance;
  Map<String, Map<String, dynamic>> _profiles = {};
  final _ratings = <String, Future<Map<String, dynamic>?>>{};
  bool loading = true;
  String? error;
  DatabaseReconciler? _sync;

  @override
  void initState() {
    super.initState();
    _load();
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user != null) {
      _sync = DatabaseReconciler(
        client: client,
        tables: {
          'kaisa_organizations': null,
          'kaisa_organization_memberships': PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: user.id,
          ),
        },
        refresh: () async {
          await _load();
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

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final (items, profiles) = await (
        _repository.getOrganizations(),
        _repository.profiles().onError((_, _) => {}),
      ).wait;
      if (!mounted) return;
      setState(() {
        organizations = items
            .where((organization) => organization.myStatus != null)
            .toList();
        _profiles = profiles;
        _ratings.clear();
      });
    } catch (e) {
      debugPrint('KAISA memberships: $e');
      if (mounted) setState(() => error = 'Unable to load your memberships.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = organizations.where((organization) {
      final filter = _filter;
      if (_showRequests) {
        return const {
              'pending',
              'rejected',
              'withdrawn',
            }.contains(organization.myStatus) &&
            (filter == null || organization.myStatus == filter.toLowerCase());
      }
      return organization.isMember &&
          (filter == null || organization.myRole == filter);
    });

    return ResidentCollectionPage(
      title: 'My Organizations',
      description:
          'View your organization memberships and track join requests.',
      onRefresh: _load,
      actions: [
        FilledButton.tonalIcon(
          onPressed: () => context.go('/resident/organizations'),
          icon: const Icon(Icons.explore_outlined),
          label: const Text('Browse organizations'),
        ),
        IconButton(
          onPressed: loading ? null : _load,
          tooltip: 'Refresh memberships',
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (label, icon, requests) in const [
              ('Memberships', Icons.groups_outlined, false),
              ('Join Requests', Icons.assignment_outlined, true),
            ])
              ChoiceChip(
                avatar: Icon(icon, size: 18),
                label: Text(label),
                selected: _showRequests == requests,
                onSelected: (selected) {
                  if (!selected) return;
                  setState(() {
                    _showRequests = requests;
                    _filter = null;
                  });
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: Text(_showRequests ? 'All requests' : 'All roles'),
              selected: _filter == null,
              onSelected: (_) => setState(() => _filter = null),
            ),
            for (final option
                in _showRequests
                    ? const ['Pending', 'Rejected', 'Withdrawn']
                    : const ['Member', 'Officer', 'Admin'])
              ChoiceChip(
                label: Text(option),
                selected: _filter == option,
                onSelected: (selected) =>
                    setState(() => _filter = selected ? option : null),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (loading)
          const LinearProgressIndicator(semanticsLabel: 'Loading memberships')
        else if (error != null)
          ResidentCollectionNotice(
            icon: Icons.error_outline,
            title: error!,
            action: TextButton(
              onPressed: _load,
              child: const Text('Try again'),
            ),
          )
        else if (shown.isEmpty)
          ResidentCollectionNotice(
            icon: _showRequests
                ? Icons.assignment_outlined
                : Icons.groups_outlined,
            title: _showRequests
                ? 'No matching join requests'
                : 'No matching memberships',
          )
        else
          KaisaAdaptiveCardGrid(
            children: [
              for (final organization in shown)
                ResidentOrganizationDirectoryCard(
                  key: ValueKey(organization.id),
                  organization: organization,
                  profile: _profiles[organization.id],
                  rating: _ratings.putIfAbsent(
                    organization.id,
                    () => _repository.feedback(organization.id),
                  ),
                  fillHeight: false,
                  membership: switch (organization.myStatus) {
                    'pending' => 'Pending request',
                    'rejected' => 'Declined',
                    'withdrawn' => 'Withdrawn',
                    _ => organization.myRole ?? 'Member',
                  },
                  onOpen: () async {
                    await context.push(
                      '/resident/organization-details',
                      extra: organization.toRouteExtra(),
                    );
                    if (mounted) await _load();
                  },
                ),
            ],
          ),
      ],
    );
  }
}
