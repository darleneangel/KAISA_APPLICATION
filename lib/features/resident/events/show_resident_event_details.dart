import 'package:flutter/material.dart';

import '../feed/feed_event_images.dart';
import 'event_details_page.dart';
import 'kaisa_events_repository.dart';

Future<void> showResidentEventDetails(
  BuildContext context,
  KaisaEvent event, {
  VoidCallback? onOpenOrganizer,
  VoidCallback? onRegistrationChanged,
}) => showDialog<void>(
  context: context,
  builder: (dialogContext) {
    final size = MediaQuery.sizeOf(dialogContext);
    final compact = size.width < 600;
    final cover = feedEventCoverAsset(event.id);

    return Dialog(
      insetPadding: EdgeInsets.all(compact ? 12 : 28),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 920,
        height: size.height * (compact ? .88 : .78),
        child: ScaffoldMessenger(
          child: EventDetailsPage(
            eventId: event.id,
            title: event.title,
            organization: event.organization,
            category: event.category,
            description: event.description,
            date: event.dateLabel,
            time: event.timeLabel,
            location: event.location,
            participants: event.registeredCount,
            capacity: event.capacity,
            inDialog: true,
            coverAsset:
                cover == 'assets/images/cavite/stitch-feed-mangroves.jpg'
                ? 'assets/images/cavite/stitch-event-details-mangroves.jpg'
                : cover,
            coverImageUrl: KaisaEventsRepository.instance.coverImageUrl(
              event.coverImagePath,
            ),
            openOrganizer: onOpenOrganizer == null
                ? null
                : () {
                    Navigator.of(dialogContext).pop();
                    onOpenOrganizer();
                  },
            onRegistrationChanged: onRegistrationChanged,
          ),
        ),
      ),
    );
  },
);
