import 'package:flutter/material.dart';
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
  String filter = 'All';
  List<KaisaOrganization> organizations = [];
  final _repository = KaisaOrganizationsRepository.instance;
  Map<String, Map<String, dynamic>> _profiles = {};
  final _ratings = <String, Future<Map<String, dynamic>?>>{};
  bool loading = true;
  String? error;
  @override
  void initState() {
    super.initState();
    _load();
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
            .where(
              (organization) =>
                  organization.myStatus != null &&
                  organization.myStatus != 'withdrawn' &&
                  organization.myStatus != 'rejected',
            )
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
    final shown = organizations.where(
      (organization) =>
          filter == 'All' ||
          (filter == 'Pending'
              ? organization.isPending
              : organization.isMember && organization.myRole == filter),
    );

    return ResidentCollectionPage(
      title: 'My Organizations',
      description: 'Review your memberships, roles, and pending requests.',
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
            for (final option in const [
              'All',
              'Member',
              'Officer',
              'Admin',
              'Pending',
            ])
              ChoiceChip(
                label: Text(option),
                selected: filter == option,
                onSelected: (_) => setState(() => filter = option),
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
          const ResidentCollectionNotice(
            icon: Icons.groups_outlined,
            title: 'No matching organizations',
            message: 'Your memberships and pending requests will appear here.',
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
                  membership: organization.isPending
                      ? 'Pending request'
                      : organization.myRole ?? 'Member',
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
