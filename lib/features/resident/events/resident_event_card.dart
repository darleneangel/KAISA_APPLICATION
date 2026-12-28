import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../feed/feed_event_filters.dart';
import '../feed/feed_event_images.dart';
import '../organizations/kaisa_organizations_repository.dart';
import '../widgets/kaisa_resident_design.dart';
import 'kaisa_events_repository.dart';
import 'show_resident_event_details.dart';

class ResidentEventCard extends StatelessWidget {
  const ResidentEventCard({
    super.key,
    required this.event,
    this.saved = false,
    this.saving = false,
    this.onSave,
    this.onOpenMonitoring,
    required this.rating,
    this.organizer,
    this.featured = false,
    required this.compact,
    this.onRegistrationChanged,
    this.fillHeight = true,
    this.showRegistrationStatus = false,
  });

  final KaisaEvent event;
  final bool saved, saving;
  final VoidCallback? onSave, onOpenMonitoring;
  final Future<double?> rating;
  final KaisaOrganization? organizer;
  final bool featured;
  final bool compact;
  final VoidCallback? onRegistrationChanged;
  final bool fillHeight, showRegistrationStatus;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final start = feedManilaTime(event.startsAt);
    final localizations = MaterialLocalizations.of(context);
    final time = localizations.formatTimeOfDay(TimeOfDay.fromDateTime(start));
    final date = localizations.formatMediumDate(start);
    final monitoring = onOpenMonitoring != null;
    final status = event.eventStatus != 'published'
        ? event.statusLabel
        : monitoring
        ? (event.isPast
              ? 'Completed'
              : event.startsAt.isAfter(DateTime.now())
              ? 'Upcoming'
              : 'Ongoing')
        : event.registrationStatus == 'cancelled' && showRegistrationStatus
        ? 'Cancelled'
        : event.registrationStatus == 'attended'
        ? 'Attended'
        : event.isPast
        ? 'Completed'
        : event.isRegistered
        ? 'Already registered'
        : !event.startsAt.isAfter(DateTime.now())
        ? 'In progress'
        : event.isFull
        ? 'Fully booked'
        : '${event.capacity - event.registeredCount} slots remaining';
    final colors = Theme.of(context).colorScheme;
    final unavailable =
        status == 'Fully booked' || status == 'Cancelled' || event.isHeld;
    final badgeColor = unavailable
        ? colors.errorContainer
        : KaisaResidentDesign.forest;
    final badgeTextColor = unavailable ? colors.onErrorContainer : Colors.white;
    final coverAsset = feedEventCoverAsset(event.id);
    final coverImageUrl = event.coverImagePath == null
        ? null
        : KaisaEventsRepository.instance.coverImageUrl(event.coverImagePath);
    void openOrganizer() {
      final router = GoRouter.of(context);
      final organization = organizer;
      if (organization != null) {
        router.push(
          '/resident/organization-details',
          extra: organization.toRouteExtra(),
        );
      } else {
        router.push(
          Uri(
            path: '/resident/organizations',
            queryParameters: {'q': event.organization},
          ).toString(),
        );
      }
    }

    void openDetails() {
      if (onOpenMonitoring case final open?) {
        open();
        return;
      }
      showResidentEventDetails(
        context,
        event,
        onOpenOrganizer: openOrganizer,
        onRegistrationChanged: onRegistrationChanged,
      );
    }

    Widget neutralCover() => ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
        child: Icon(
          Icons.event_outlined,
          color: colors.onSurfaceVariant,
          size: 40,
        ),
      ),
    );
    final statusBadge = DecoratedBox(
      decoration: BoxDecoration(
        color: badgeColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          status,
          style: textTheme.labelSmall?.copyWith(color: badgeTextColor),
        ),
      ),
    );
    final cover = SizedBox(
      height: compact ? 142 : 176,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: KaisaResidentDesign.heroGradient,
            ),
          ),
          if (monitoring)
            if (coverImageUrl != null)
              Image.network(
                coverImageUrl,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => neutralCover(),
              )
            else
              neutralCover()
          else if (coverImageUrl != null)
            Image.network(
              coverImageUrl,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (context, error, stackTrace) => Image.asset(
                coverAsset,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (context, error, stackTrace) => const Center(
                  child: Icon(
                    Icons.event_available_outlined,
                    color: Colors.white,
                    size: 44,
                  ),
                ),
              ),
            )
          else
            Image.asset(
              coverAsset,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (context, error, stackTrace) => const Center(
                child: Icon(
                  Icons.event_available_outlined,
                  color: Colors.white,
                  size: 44,
                ),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Color(0xD900301B)],
                stops: [0.45, 1],
              ),
            ),
          ),
          PositionedDirectional(
            top: 10,
            start: 10,
            end: onSave == null ? 10 : 56,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: statusBadge,
            ),
          ),
          if (onSave != null)
            PositionedDirectional(
              top: 6,
              end: 6,
              child: IconButton.filledTonal(
                tooltip: saved ? 'Remove from Saved events' : 'Save event',
                isSelected: saved,
                onPressed: saving ? null : onSave,
                icon: Icon(saved ? Icons.bookmark : Icons.bookmark_border),
              ),
            ),
          PositionedDirectional(
            start: 12,
            end: 12,
            bottom: 34,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FutureBuilder(
                future: rating,
                builder: (context, snapshot) {
                  final score = snapshot.data;
                  if (score == null) return const SizedBox.shrink();
                  return Chip(
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(
                      Icons.star_rounded,
                      color: Color(0xFF946900),
                      size: 16,
                    ),
                    label: Text('${score.toStringAsFixed(1)} / 5'),
                  );
                },
              ),
            ),
          ),
          PositionedDirectional(
            start: 12,
            end: 12,
            bottom: 8,
            child: Text(
              '$date · $time PHT',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: KaisaTypography.data(
                const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
    final details = Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                event.category,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(color: colors.onSurface),
              ),
            ],
          ),
          TextButton.icon(
            onPressed: monitoring ? null : openOrganizer,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              foregroundColor: colors.onSurface,
            ),
            icon: const Icon(Icons.groups_outlined, size: 17),
            label: Text(
              event.organization,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            event.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: KaisaTypography.heading(
              TextStyle(
                fontSize: compact && !featured ? 18 : 20,
                height: 1.2,
                letterSpacing: -.25,
                color: colors.onSurface,
              ),
            ),
          ),
          if (event.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              event.description,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              children: [
                _metadata(
                  context,
                  Icons.place_outlined,
                  event.location.isEmpty
                      ? 'Venue to be announced'
                      : event.location,
                ),
              ],
            ),
          ),
          if (fillHeight) const Spacer() else const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: FilledButton(
              onPressed: openDetails,
              child: const Text('View details'),
            ),
          ),
        ],
      ),
    );
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: colors.surface,
      child: InkWell(
        excludeFromSemantics: true,
        onTap: openDetails,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cover,
            if (fillHeight) Expanded(child: details) else details,
          ],
        ),
      ),
    );
  }

  Widget _metadata(BuildContext context, IconData icon, String value) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: Theme.of(context).colorScheme.onSurface),
      const SizedBox(width: 7),
      Expanded(
        child: Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
    ],
  );
}
