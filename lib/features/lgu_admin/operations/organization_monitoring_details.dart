part of 'operations_dashboard_page.dart';

class _MonitoringDetails extends StatefulWidget {
  const _MonitoringDetails({
    super.key,
    required this.organization,
    required this.load,
    required this.loadExtras,
    required this.onBack,
    this.loadEventDetails,
    this.loadEventFeedback,
  });

  final _Record organization;
  final OperationsDashboardLoader load;
  final bool loadExtras;
  final VoidCallback onBack;
  final OperationsEventDetailLoader? loadEventDetails;
  final OperationsEventFeedbackLoader? loadEventFeedback;

  @override
  State<_MonitoringDetails> createState() => _MonitoringDetailsState();
}

class _MonitoringDetailsState extends State<_MonitoringDetails> {
  String get _id => widget.organization['id'] as String;
  late Future<_Record> _details = widget.load(_id);
  late Future<_Record?> _profile = _loadProfile();
  late Future<(List<KaisaEvent>, Map<String, String>)?> _catalog =
      _loadCatalog();
  Future<List<ModerationReport>>? _reports;
  int _section = 0;

  DatabaseReconciler? _reconciler;

  @override
  void initState() {
    super.initState();
    if (!widget.loadExtras) return;
    _reconciler = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: const {
        'kaisa_organizations': null,
        'kaisa_organization_profiles': null,
        'kaisa_organization_memberships': null,
        'kaisa_organization_follows': null,
        'kaisa_events': null,
        'kaisa_event_registrations': null,
        'kaisa_event_attendance': null,
        'kaisa_event_feedback': null,
        'kaisa_event_private_reports': null,
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      refresh: () async {
        _refresh();
        try {
          await _details;
        } catch (_) {
          // FutureBuilder renders the error and retry action.
        }
      },
    );
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    super.dispose();
  }

  Future<_Record?> _loadProfile() async {
    if (!widget.loadExtras) return null;
    try {
      return (await KaisaOrganizationsRepository.instance
          .profiles(_id)
          .timeout(const Duration(seconds: 15)))[_id];
    } catch (_) {
      return null;
    }
  }

  Future<(List<KaisaEvent>, Map<String, String>)?> _loadCatalog() async {
    if (!widget.loadExtras) return null;
    try {
      return await (
        KaisaEventsRepository.instance.listEvents().timeout(
          const Duration(seconds: 15),
        ),
        KaisaOrganizationsRepository.instance.eventOrganizations().timeout(
          const Duration(seconds: 15),
        ),
      ).wait;
    } catch (_) {
      return null;
    }
  }

  void _refresh() => setState(() {
    _details = widget.load(_id);
    _profile = _loadProfile();
    _catalog = _loadCatalog();
    _reports = null;
  });

  Future<void> _openEvent(String id, String title) async {
    final back = await showDialog<bool>(
      context: context,
      builder: (_) => OperationsEventDetailsDialog(
        eventId: id,
        title: title,
        loadDetails: widget.loadEventDetails,
        loadFeedback: widget.loadEventFeedback,
      ),
    );
    if (mounted && back == true) widget.onBack();
  }

  void _preview(_Record row) => showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: OrganizationDetailsPage(
          organizationId: _id,
          name: _name(row),
          category: moderationText(row['category'], 'Uncategorized'),
          description: moderationText(row['description'], ''),
          members: (row['memberships'] as num?)?.toInt() ?? 0,
          inDialog: true,
          readOnly: true,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: FutureBuilder<_Record>(
      future: _details,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final row = result?['organization'];
        final loaded = !snapshot.hasError && row is Map;
        return ListView(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width < 650 ? 14 : 24,
          ),
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              children: [
                TextButton.icon(
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Back to Organization Monitoring'),
                ),
                if (loaded)
                  Wrap(
                    spacing: 8,
                    children: [
                      IconButton(
                        tooltip: 'Refresh organization details',
                        onPressed: _refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                      if (row['status'] == 'published' && widget.loadExtras)
                        OutlinedButton.icon(
                          onPressed: () => _preview(_Record.from(row)),
                          icon: const Icon(Icons.visibility_outlined),
                          label: const Text('Preview Resident View'),
                        ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 18),
            if (!loaded && snapshot.connectionState != ConnectionState.done)
              const LinearProgressIndicator()
            else if (!loaded)
              Column(
                children: [
                  const Text('Unable to load organization details.'),
                  TextButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              )
            else
              FutureBuilder<_Record?>(
                future: _profile,
                builder: (context, profile) => FutureBuilder(
                  future: _catalog,
                  builder: (context, catalog) => _content(
                    {
                      ..._Record.from(row),
                      'ratings_pending': result!['ratings_pending'],
                    },
                    result,
                    profile.data,
                    catalog.data,
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _content(
    _Record row,
    _Record result,
    _Record? profile,
    (List<KaisaEvent>, Map<String, String>)? catalog,
  ) {
    final recent = _records(result['events']);
    final eventRows = {for (final event in recent) event['id']: event};
    final linked = [
      for (final event in catalog?.$1 ?? const <KaisaEvent>[])
        if (eventRows.containsKey(event.id) || catalog?.$2[event.id] == _id)
          event,
    ]..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    final cards = {for (final event in linked) event.id: event};
    final status = _status(row['status'] as String?);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 18,
      children: [
        Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: MediaQuery.sizeOf(context).width < 650 ? 132 : 200,
                child: OrganizationImage(
                  reference: profile?['cover_image'] as String?,
                  icon: Icons.landscape_outlined,
                  neutralFallback: true,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    Row(
                      spacing: 14,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox.square(
                            dimension: 66,
                            child: OrganizationImage(
                              reference: profile?['logo_image'] is String
                                  ? profile!['logo_image'] as String
                                  : null,
                              icon: Icons.apartment_outlined,
                              neutralFallback: true,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _name(row),
                                style: theme.textTheme.headlineSmall,
                              ),
                              Wrap(
                                spacing: 10,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _StatusChip(status),
                                  Text(
                                    moderationText(
                                      row['category'],
                                      'Uncategorized',
                                    ),
                                  ),
                                  Text(
                                    moderationText(
                                      row['location'],
                                      'Location unavailable',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Text(
                      moderationText(
                        row['description'],
                        'No description provided.',
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              DefaultTabController(
                length: 4,
                initialIndex: _section,
                child: TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  onTap: (index) => setState(() => _section = index),
                  tabs: const [
                    Tab(text: 'Overview'),
                    Tab(text: 'Events'),
                    Tab(text: 'Engagement'),
                    Tab(text: 'Moderation'),
                  ],
                ),
              ),
            ],
          ),
        ),
        switch (_section) {
          1 => _eventCards(recent, linked),
          2 => _engagement(row, result),
          3 => _moderation({
            ...cards.keys,
            ...recent.map((e) => e['id']).whereType<String>(),
          }),
          _ => _overview(row, profile, recent, cards, status),
        },
      ],
    );
  }

  Widget _overview(
    _Record row,
    _Record? profile,
    List<_Record> events,
    Map<String, KaisaEvent> cards,
    String status,
  ) {
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _Panel(
          title: 'Organization Information & Public Profile',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              _field('Public description', row['description']),
              _ResponsiveGrid(
                columns: 2,
                minimum: 175,
                children: [
                  for (final (label, value) in [
                    ('Mission statement', row['mission']),
                    ('Vision', profile?['vision'] ?? row['vision']),
                  ])
                    if (value != null && value.toString().trim().isNotEmpty)
                      VerificationPanel(
                        tinted: true,
                        child: _field(label, value),
                      ),
                ],
              ),
              const Divider(),
              _field('Official contact email', row['contact_email']),
              _field('Office location', row['location']),
              if ((profile?['website'] ?? row['website']) case final website?)
                _field('Website', website),
            ],
          ),
        ),
        _Panel(
          title: 'Recent Events Preview',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (events.isEmpty) const Text('No linked published events yet.'),
              for (final event in events.take(3))
                _eventRow(event, cards[event['id']]),
              if (events.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    onPressed: () => setState(() => _section = 1),
                    child: const Text('View events'),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _Panel(
          title: 'Governance & Publication Status',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              _field('Publication status', status),
              _field('Accreditation status', row['accreditation_status']),
              if (row['accreditation_reference'] case final reference?)
                _field('Accreditation reference', reference),
              _field('Organization ID', row['id']),
              for (final (key, label) in [
                ('pending_requests', 'Pending membership requests'),
                ('administrators', 'Approved admin roles'),
                ('staff_designations', 'Staff designations'),
                ('upcoming_events', 'Upcoming published events'),
              ])
                _field(label, row[key]),
            ],
          ),
        ),
        _snapshot(row),
      ],
    );
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 820) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [main, side],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Expanded(flex: 2, child: main),
            Expanded(child: side),
          ],
        );
      },
    );
  }

  Widget _field(String label, Object? value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      SelectableText(moderationText(value, 'Unavailable')),
    ],
  );

  Widget _snapshot(_Record row) => _Panel(
    title: 'Engagement Snapshot',
    child: Column(
      children: [
        for (final (label, value) in [
          ('Approved memberships', row['memberships']),
          ('Followers', row['followers']),
          ('Event registrations', row['registrations']),
          ('Recorded attendance', row['check_ins']),
          (
            'Average event rating',
            _rating(row) == null
                ? (row['rating_count'] == 0 && row['ratings_pending'] != true
                      ? 'Unrated'
                      : null)
                : '${_ratingLabel(row)} / 5 · ${row['rating_count']} reviews',
          ),
        ])
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(label),
            subtitle: Text(moderationText(value, 'Unavailable')),
          ),
      ],
    ),
  );

  Widget _eventRow(_Record row, KaisaEvent? event) => VerificationPanel(
    padding: const EdgeInsets.all(10),
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 58,
          height: 48,
          child: OrganizationImage(
            reference: event?.coverImagePath == null
                ? null
                : KaisaEventsRepository.instance.coverImageUrl(
                    event!.coverImagePath,
                  ),
            icon: Icons.event_outlined,
            neutralFallback: true,
          ),
        ),
      ),
      title: Text('${row['title']}'),
      subtitle: Text(
        '${_date(context, row['starts_at'], time: true)} · ${row['status']}\n'
        'Registrations: ${moderationText(row['registrations'], 'Unavailable')} · '
        'Recorded attendance: ${moderationText(row['check_ins'], 'Unavailable')}',
      ),
      onTap: () => _openEvent(row['id'] as String, '${row['title']}'),
    ),
  );

  Widget _eventCards(List<_Record> recent, List<KaisaEvent> events) {
    final ids = events.map((event) => event.id).toSet();
    return _Panel(
      title: 'Published events',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          if (recent.isEmpty && events.isEmpty)
            const Text('No linked published events available.'),
          if (events.isNotEmpty)
            _ResponsiveGrid(
              columns: 3,
              minimum: 255,
              children: [
                for (final event in events)
                  ResidentEventCard(
                    event: event,
                    rating: Future<double?>.value(),
                    compact: true,
                    fillHeight: false,
                    onOpenMonitoring: () => _openEvent(event.id, event.title),
                  ),
              ],
            ),
          for (final row in recent)
            if (!ids.contains(row['id'])) _eventRow(row, null),
        ],
      ),
    );
  }

  Widget _engagement(_Record row, _Record result) {
    final distribution = result['distribution'] as Map?;
    final ratingCount = (row['rating_count'] as num?) ?? 0;
    final total = math.max(
      (row['registrations'] as num?) ?? 0,
      (row['check_ins'] as num?) ?? 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        _snapshot(row),
        _Panel(
          title: 'Event participation',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              for (final (label, value) in [
                ('Registrations', row['registrations']),
                ('Recorded attendance', row['check_ins']),
              ]) ...[
                _field(label, value),
                if (value is num)
                  LinearProgressIndicator(
                    value: total == 0 ? 0 : value / total,
                    semanticsLabel: label,
                  ),
              ],
              _field('Linked published events', row['event_count']),
            ],
          ),
        ),
        _Panel(
          title: 'Ratings & Feedback',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (result['ratings_pending'] == true)
                const Text('Verified event ratings are unavailable.')
              else if (ratingCount == 0 || distribution == null)
                const Text('No verified event ratings yet.')
              else ...[
                for (var stars = 5; stars >= 1; stars--)
                  Row(
                    spacing: 8,
                    children: [
                      Text('$stars ★'),
                      Expanded(
                        child: LinearProgressIndicator(
                          value:
                              ((distribution['$stars'] as num?) ?? 0) /
                              ratingCount,
                          semanticsLabel: '$stars-star reviews',
                        ),
                      ),
                      Text('${distribution['$stars'] ?? 0}'),
                    ],
                  ),
                if (_records(result['feedback']).isEmpty)
                  const Text('No written feedback yet.'),
                for (final review in _records(result['feedback']))
                  VerificationPanel(
                    child: _field(
                      '${review['event_title']} · ${review['rating']} / 5 · ${_date(context, review['created_at'])}',
                      review['feedback'],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _moderation(Set<String> eventIds) => _Panel(
    title: 'Event reports & moderation status',
    child: !widget.loadExtras
        ? const Text('Moderation data is unavailable.')
        : FutureBuilder<List<ModerationReport>>(
            future: _reports ??= OperationsModerationService.instance
                .fetchReports(),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Column(
                  children: [
                    const Text('Unable to load authorized reports.'),
                    TextButton(
                      onPressed: () => setState(() => _reports = null),
                      child: const Text('Retry'),
                    ),
                  ],
                );
              }
              if (!snapshot.hasData) return const LinearProgressIndicator();
              final reports = snapshot.data!
                  .where((report) => eventIds.contains(report.data['event_id']))
                  .toList();
              if (reports.isEmpty) {
                return const Text(
                  'No authorized reports found for the available linked events.',
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final report in reports)
                    ExpansionTile(
                      title: Text(report.title),
                      subtitle: Text(
                        '${report.category} · ${moderationLabel(report.status)}',
                      ),
                      children: [
                        ListTile(
                          title: Text(report.explanation),
                          subtitle: Text(
                            report.historicalDuplicate
                                ? '${report.reportedAt} · Historical duplicate'
                                : report.reportedAt,
                          ),
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
  );
}
