import 'package:flutter/material.dart';

import 'kaisa_organization_widgets.dart';
import 'kaisa_organizations_repository.dart';
import 'organization_profile_widgets.dart';

class ResidentOrganizationDirectoryCard extends StatelessWidget {
  const ResidentOrganizationDirectoryCard({
    super.key,
    required this.organization,
    required this.profile,
    required this.rating,
    required this.onOpen,
    this.fillHeight = true,
    this.trailingAction,
    this.membership,
  });

  final KaisaOrganization organization;
  final Map<String, dynamic>? profile;
  final Future<Map<String, dynamic>?> rating;
  final VoidCallback onOpen;
  final bool fillHeight;
  final Widget? trailingAction;
  final String? membership;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final image = OrganizationImage(
      reference: profile?['cover_image'] as String?,
      icon: kaisaOrganizationIcon(organization.category),
    );
    final ratingBadge = FutureBuilder<Map<String, dynamic>?>(
      future: rating,
      builder: (context, snapshot) {
        final score = snapshot.data?['rating'] as num?;
        if (score == null) return const SizedBox.shrink();
        return Chip(
          visualDensity: VisualDensity.compact,
          avatar: Icon(
            Icons.star_rounded,
            size: 16,
            color: (Theme.of(context).brightness == Brightness.dark
                ? colors.secondary
                : const Color(0xFF946900)),
          ),
          label: Text(
            '${score.toStringAsFixed(1)} (${snapshot.data?['count']})',
          ),
          backgroundColor: Theme.of(context).colorScheme.surface,
        );
      },
    );
    final details = Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (membership case final label?)
            Chip(visualDensity: VisualDensity.compact, label: Text(label)),
          Text(
            organization.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.titleLarge?.copyWith(color: colors.onSurface),
          ),
          if (organization.location.isNotEmpty)
            Row(
              children: [
                Icon(Icons.place_outlined, size: 15, color: colors.onSurface),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    organization.location,
                    style: text.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          Text(
            organization.description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall,
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Icon(Icons.people_outline, size: 16, color: colors.onSurface),
              Text(
                '${organization.memberCount} members',
                style: text.labelMedium,
              ),
              for (final goal
                  in (profile?['sdg_goals'] as List? ?? const [])
                      .whereType<int>()
                      .take(3))
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('SDG $goal'),
                ),
            ],
          ),
          if (fillHeight) const Spacer(),
          const Divider(height: 1),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                onPressed: onOpen,
                child: const Text('View profile'),
              ),
              if (trailingAction != null) trailingAction!,
            ],
          ),
        ],
      ),
    );
    return Card(
      color: Theme.of(context).colorScheme.surface,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 144,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  image,
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xA000301B)],
                        stops: [.45, 1],
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    start: 10,
                    end: 10,
                    top: 8,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Chip(
                        avatar: Icon(
                          kaisaOrganizationIcon(organization.category),
                          size: 16,
                          color: colors.onSurface,
                        ),
                        label: Text(
                          organization.category,
                          overflow: TextOverflow.ellipsis,
                        ),
                        backgroundColor: Theme.of(context).colorScheme.surface,
                      ),
                    ),
                  ),
                  PositionedDirectional(end: 10, bottom: 8, child: ratingBadge),
                ],
              ),
            ),
            if (fillHeight) Expanded(child: details) else details,
          ],
        ),
      ),
    );
  }
}
