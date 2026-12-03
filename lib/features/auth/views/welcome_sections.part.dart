part of 'welcome_page.dart';

class _ResidentServices extends StatelessWidget {
  const _ResidentServices();

  static const _services = [
    (
      Icons.event_available_outlined,
      'Event discovery & RSVP',
      'Find activities and reserve your place.',
      [
        'Sign in and open Events or the Civic Feed.',
        'Select an upcoming event and review its schedule, venue, and participation requirements.',
        'Choose Register while registration is available. Complete resident verification if KAISA prompts you.',
        'Open My Events to review your registration or cancel if you can no longer attend.',
      ],
    ),
    (
      Icons.qr_code_2,
      'Offline-ready attendance pass',
      'Carry your event QR pass to the venue.',
      [
        'Register for an eligible event using your verified resident account.',
        'While online, open My QR and download your attendance pass.',
        'Present the pass to the authorized event scanner at the venue. Keep the pass private.',
        'Check your attendance record after the organizer confirms your check-in.',
      ],
    ),
    (
      Icons.fact_check_outlined,
      'Confirmed attendance',
      'Review the activities you attended.',
      [
        'Register for an event and follow its check-in instructions.',
        'Present your QR pass to the event staff and check out if the event requires it.',
        'Open your resident profile and review Attendance after the check-in is recorded.',
        'Contact the event organizer if a confirmed visit is missing from your record.',
      ],
    ),
    (
      Icons.flag_outlined,
      'Event concern reporting',
      'Flag a concern about a listed event.',
      [
        'Sign in and open the relevant event from the Civic Feed.',
        'Find the report option in the event details. If the form is unavailable, check its participation requirements.',
        'Choose the reason and describe the concern. Include only information needed to review the issue.',
        'Submit the form and check for confirmation.',
      ],
    ),
    (
      Icons.verified_user_outlined,
      'Tiered resident verification',
      'Unlock eligible resident services.',
      [
        'Create an account and confirm your email.',
        'Complete your resident profile and open Identity Verification.',
        'Follow the requirements shown for your account and submit the requested information.',
        'Check Verification Status and follow any instructions if your application needs changes.',
      ],
    ),
    (
      Icons.groups_outlined,
      'Organization participation',
      'Connect with local civic groups.',
      [
        'Sign in and open Organizations.',
        'Filter the directory or search for a group by name, sector, or location.',
        'Open its profile to review its work, events, and resident feedback.',
        'Follow the group or request membership if it accepts applications. Check My Organizations for updates.',
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) => KaisaAdaptiveCardGrid(
    spacing: 16,
    runSpacing: 16,
    children: [
      for (final (icon, title, description, steps) in _services)
        _CivicCard(
          onTap: () => _showSteps(context, title, steps),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF1BC),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, color: _forest),
                ),
                Text(title, style: _heading(19)),
                Text(description, style: _body(14)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Text(
                      'How to use it',
                      style: _body(13, color: _forest, weight: FontWeight.w600),
                    ),
                    const Icon(Icons.arrow_forward, size: 16, color: _forest),
                  ],
                ),
              ],
            ),
          ),
        ),
    ],
  );

  void _showSteps(BuildContext context, String title, List<String> steps) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _line),
        ),
        title: Text(title, style: _heading(23)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 490),
          child: Column(
            spacing: 15,
            children: [
              for (final (index, step) in steps.indexed)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    _CivicBadge('${index + 1}', color: _mint),
                    Expanded(
                      child: Text(step, style: _body(15, color: _ink)),
                    ),
                  ],
                ),
            ],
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
}

class _UpcomingEvents extends StatelessWidget {
  const _UpcomingEvents({required this.events});
  final List<Map<String, dynamic>> events;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) {
      return Text(
        'There are no upcoming published events right now.',
        style: _body(15),
      );
    }
    final locale = MaterialLocalizations.of(context);
    return KaisaAdaptiveCardGrid(
      spacing: 16,
      runSpacing: 16,
      children: [
        for (final event in events)
          _CivicCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AspectRatio(
                  aspectRatio: 1.9,
                  child: Image.asset(
                    feedEventCoverAsset(event['id'] as String?),
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 9,
                    children: [
                      if (event['category'] case final String category)
                        _CivicBadge(category, color: const Color(0xFFFFEDAB)),
                      Text(event['title'] as String, style: _heading(20)),
                      if (DateTime.tryParse(event['starts_at'] as String)
                          case final start?)
                        Text(
                          '${locale.formatMediumDate(feedManilaTime(start))} · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(feedManilaTime(start)))} PHT',
                          style: _body(14, color: _ink),
                        ),
                      Text(
                        [event['location'], event['organization_name']]
                            .whereType<String>()
                            .where((value) => value.trim().isNotEmpty)
                            .join(' • '),
                        style: _body(14),
                      ),
                      if (event['remaining_slots'] case final int slots)
                        _CivicBadge(
                          slots == 0
                              ? 'Fully booked'
                              : '$slots ${slots == 1 ? 'slot' : 'slots'} remaining',
                          color: _mint,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PopularOrganizations extends StatelessWidget {
  const _PopularOrganizations({required this.data});
  final _WelcomeCatalog data;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 16,
    children: [
      for (final (label, entries, empty) in [
        ('Highest rated', data.topRated, 'There are no published ratings yet.'),
        (
          'Most followed',
          data.mostFollowed,
          'There are no followed organizations yet.',
        ),
      ]) ...[
        Text(label, style: _heading(20)),
        if (entries.isEmpty)
          Text(empty, style: _body(15))
        else
          KaisaAdaptiveCardGrid(
            spacing: 16,
            runSpacing: 16,
            children: [
              for (final entry in entries) _OrganizationCard(entry: entry),
            ],
          ),
      ],
    ],
  );
}

class _OrganizationCard extends StatelessWidget {
  const _OrganizationCard({required this.entry});

  final Map<String, dynamic> entry;

  @override
  Widget build(BuildContext context) => _CivicCard(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              SizedBox.square(
                dimension: 60,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: OrganizationImage(
                    reference:
                        (entry['logo_image'] ?? entry['cover_image'])
                            as String?,
                    icon: Icons.groups_outlined,
                  ),
                ),
              ),
              Expanded(
                child: Text(entry['name'] as String, style: _heading(19)),
              ),
            ],
          ),
          const _CivicBadge('Published organization', color: _mint),
          Text(entry['category'] as String, style: _body(14)),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (entry['member_count'] case final int members)
                _CivicBadge('$members ${members == 1 ? 'member' : 'members'}'),
              if (entry['initiative_count'] case final int initiatives)
                _CivicBadge(
                  '$initiatives ${initiatives == 1 ? 'initiative' : 'initiatives'}',
                ),
              if (entry['rating'] case final num rating)
                _CivicBadge(
                  '${rating.toStringAsFixed(1)} / 5 (${entry['rating_count']})',
                ),
              _CivicBadge("${entry['follower_count']} followers"),
            ],
          ),
        ],
      ),
    ),
  );
}

class _AboutKaisa extends StatelessWidget {
  const _AboutKaisa({required this.metrics});

  final Map<String, dynamic>? metrics;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 22,
    children: [
      Text(
        'Kabitenyong Aktibo sa Inisyatiba, Serbisyo, at Adhikain',
        style: _heading(24),
      ),
      Text(
        'KAISA connects Cavite City residents, barangays, and civic organizations through a shared space for local events, public participation, and resident services.',
        style: _body(16, color: _ink),
      ),
      if (metrics case final values?)
        KaisaAdaptiveCardGrid(
          spacing: 16,
          runSpacing: 16,
          children: [
            for (final (key, label) in [
              ('published_events', 'Published events'),
              ('published_organizations', 'Published organizations'),
              ('confirmed_check_ins', 'Confirmed event check-ins'),
            ])
              if (values[key] case final num count)
                _EditorialPanel(
                  leading: Text(
                    '$count',
                    style: const TextStyle(
                      fontFamily: 'Outfit',
                      fontWeight: FontWeight.w700,
                      color: _forest,
                      fontSize: 43,
                    ),
                  ),
                  title: label,
                ),
          ],
        ),
      KaisaAdaptiveCardGrid(
        spacing: 16,
        runSpacing: 16,
        children: const [
          _EditorialPanel(
            title: 'Offline-ready QR check-in',
            description:
                'Residents can download an eligible attendance pass before leaving home and present it to authorized event staff.',
          ),
          _EditorialPanel(
            title: 'Verified digital certificates',
            description:
                'Participating organizers can issue certificates. Residents can find issued certificates through their KAISA account.',
          ),
          _EditorialPanel(
            title: 'Community participation data',
            description:
                'Public figures summarize published activity. Signed-in dashboards show participation and attendance information for the account.',
          ),
        ],
      ),
      Text(
        'Pamahalaang Lungsod ng Kabite · KAISA Civic Portal',
        style: _body(12),
      ),
    ],
  );
}

class _EditorialPanel extends StatelessWidget {
  const _EditorialPanel({required this.title, this.description, this.leading});

  final String title;
  final String? description;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => _CivicCard(
    color: _surfaceLow,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (leading != null) leading!,
          Text(title, style: _heading(18)),
          if (description != null) Text(description!, style: _body(14)),
        ],
      ),
    ),
  );
}

class _CivicCard extends StatelessWidget {
  const _CivicCard({
    required this.child,
    this.onTap,
    this.color = Colors.white,
  });

  final Widget child;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    color: color,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: _line),
    ),
    child: onTap == null ? child : InkWell(onTap: onTap, child: child),
  );
}

class _CivicBadge extends StatelessWidget {
  const _CivicBadge(this.label, {this.color = _surfaceLow});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(9999),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
      child: Text(
        label,
        style: _body(12, color: _forest, weight: FontWeight.w600),
      ),
    ),
  );
}
