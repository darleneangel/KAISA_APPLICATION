import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../../core/theme/kaisa_responsive_layout.dart';
import '../events/kaisa_events_repository.dart';
import 'package:kaisa_application/features/resident/announcements/official_announcements_section.dart';
import '../widgets/kaisa_account_refresh.dart';
import '../widgets/kaisa_resident_design.dart';
import '../widgets/kaisa_responsive_shell.dart';
import 'resident_home_data.dart';
import 'resident_home_activity_dialog.dart';
import 'resident_home_navigation.dart';

const _gold = Color(0xFFFDBC19);
const _surface = Color(0xFFF9F9FF);
const _lowSurface = Color(0xFFF0F3FF);

Color _secondarySurface(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Theme.of(context).colorScheme.surfaceContainerHigh
    : _lowSurface;

class ResidentHomePage extends StatefulWidget {
  const ResidentHomePage({super.key});

  @override
  State<ResidentHomePage> createState() => _ResidentHomePageState();
}

class _ResidentHomePageState extends State<ResidentHomePage> {
  late Future<ResidentHomeData?> _dashboard;
  DatabaseReconciler? _reconciler;
  int _announcementRefreshRevision = 0;

  @override
  void initState() {
    super.initState();
    _dashboard = _load();
    kaisaAccountRefresh.addListener(_refresh);
    final client = Supabase.instance.client;
    final user = client.auth.currentUser?.id;
    if (user != null) {
      PostgresChangeFilter own(String column) => PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: column,
        value: user,
      );
      _reconciler = DatabaseReconciler(
        client: client,
        tables: {
          'kaisa_events': null,
          'kaisa_notifications': own('recipient_id'),
          'kaisa_event_registrations': own('user_id'),
          'kaisa_event_attendance': own('user_id'),
          'kaisa_entitlements': own('user_id'),
          'kaisa_organization_memberships': own('user_id'),
          'kaisa_resident_certificates': own('resident_id'),
        },
        refresh: _refresh,
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    kaisaAccountRefresh.removeListener(_refresh);
    super.dispose();
  }

  Future<ResidentHomeData?> _load() =>
      ResidentHomeData.load(Supabase.instance.client);

  Future<void> _refresh() async {
    final next = _load();
    setState(() {
      _dashboard = next;
      _announcementRefreshRevision++;
    });
    try {
      await next;
    } catch (_) {
      // The dashboard's FutureBuilder exposes a retry action.
    }
  }

  Future<void> _openActivity(String route, {Object? extra}) async {
    await context.push<void>(route, extra: extra);
    if (mounted) await _refresh();
  }

  Future<void> _openPass({String? eventId}) async {
    await openResidentDigitalId(context, eventId: eventId);
    if (mounted) await _refresh();
  }

  Future<void> _eventDetails(KaisaEvent event) => _openActivity(
    Uri(
      path: '/resident/event-details',
      queryParameters: {'event': event.id},
    ).toString(),
    extra: event.toRouteExtra(),
  );

  Future<void> _chartActivity(
    String title,
    HomeActivityKind kind, {
    DateTime? month,
    String? status,
    String? category,
    Set<String>? excludedCategories,
  }) async {
    final eventId = await showHomeActivity(
      context,
      title: title,
      filter: (
        kind: kind,
        month: month,
        status: status,
        category: category,
        excludedCategories: excludedCategories,
      ),
    );
    if (!mounted || eventId == null) return;
    await _openActivity(
      Uri(
        path: '/resident/event-details',
        queryParameters: {'event': eventId},
      ).toString(),
    );
  }

  void _monthlyActivity(DateTime month, HomeActivityKind kind) {
    final label = MaterialLocalizations.of(context).formatMonthYear(month);
    _chartActivity(
      '${kind == HomeActivityKind.attendance ? 'Attendance' : 'Registrations'} · $label',
      kind,
      month: month,
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = Scaffold(
      backgroundColor: Theme.of(context).brightness == Brightness.light
          ? _surface
          : null,
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            KaisaAdaptiveContent(
              maxWidth: 1240,
              verticalPadding: 30,
              child: FutureBuilder<ResidentHomeData?>(
                future: _dashboard,
                builder: (context, snapshot) {
                  final resident =
                      Supabase.instance.client.auth.currentUser?.id;
                  final data = snapshot.data?.residentId == resident
                      ? snapshot.data
                      : null;
                  if (data == null) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const LinearProgressIndicator(
                        semanticsLabel: 'Loading Resident Home',
                      );
                    }
                    return _DashboardPanel(
                      title: snapshot.hasError
                          ? 'Home is temporarily unavailable'
                          : 'Sign in to KAISA',
                      content: FilledButton.tonal(
                        onPressed: snapshot.hasError
                            ? _refresh
                            : () => context.go('/login'),
                        child: Text(snapshot.hasError ? 'Retry' : 'Sign in'),
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 30,
                    children: [
                      _Greeting(
                        data: data,
                        onExplore: () => _openActivity('/resident/events'),
                        onPass: _openPass,
                      ),
                      if (snapshot.connectionState != ConnectionState.done)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Refreshing Resident Home',
                        )
                      else if (snapshot.hasError)
                        TextButton.icon(
                          onPressed: _refresh,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry dashboard refresh'),
                        ),
                      OfficialAnnouncementsSection(
                        key: ValueKey(
                          Supabase.instance.client.auth.currentUser?.id,
                        ),
                        refreshRevision: _announcementRefreshRevision,
                      ),
                      _Section(
                        title: 'My Achievements at a Glance',
                        subtitle:
                            'Your registrations and verified participation.',
                        first: _DashboardPanel(
                          title: 'My Events Joined',
                          subtitle:
                              'Confirmed and attended registrations by month',
                          content: _whenAvailable(
                            data.registrations,
                            (series) => _BarChart(
                              months: data.months,
                              first: series,
                              firstLabel: 'My registrations',
                              onFirst: (month) => _monthlyActivity(
                                month,
                                HomeActivityKind.registrations,
                              ),
                              showValues: true,
                            ),
                          ),
                        ),
                        second: _DashboardPanel(
                          title: 'My Participation by Category',
                          subtitle:
                              'Events with verified attendance, by category',
                          content: _whenAvailable(
                            data.categories,
                            (categories) => _Categories(
                              values: categories,
                              onSelect: (category) => _chartActivity(
                                'Attendance · $category',
                                HomeActivityKind.attendance,
                                category: category,
                                excludedCategories:
                                    category == 'Other' &&
                                        data.groupedCategories
                                    ? categories.keys
                                          .where((name) => name != 'Other')
                                          .toSet()
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _Section(
                        title: 'Your Participation',
                        subtitle:
                            'Your own KAISA activity over the last six calendar months.',
                        first: _DashboardPanel(
                          title: 'My Attendance Over Time',
                          subtitle:
                              'Your registrations and verified attendance',
                          headerAction: data.attendance == null
                              ? null
                              : _Badge(
                                  '${_hours(data.attendance!)} hrs Bayanihan',
                                  gold: true,
                                  icon: Icons.schedule,
                                ),
                          content:
                              data.registrations == null ||
                                  data.checkIns == null
                              ? _unavailable()
                              : _BarChart(
                                  months: data.months,
                                  first: data.registrations!,
                                  firstLabel: 'Registrations',
                                  second: data.checkIns,
                                  secondLabel: 'Attendance',
                                  onFirst: (month) => _monthlyActivity(
                                    month,
                                    HomeActivityKind.registrations,
                                  ),
                                  onSecond: (month) => _monthlyActivity(
                                    month,
                                    HomeActivityKind.attendance,
                                  ),
                                ),
                        ),
                        second: _DashboardPanel(
                          title: 'My Registration Status',
                          subtitle: 'All your event registration records',
                          content: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 14,
                            children: [
                              _whenAvailable(
                                data.statusCounts,
                                (statuses) => _RegistrationSummary(
                                  values: statuses,
                                  onSelect: (status) => _chartActivity(
                                    '$status registrations',
                                    HomeActivityKind.registrations,
                                    status: homeRegistrationStatuses[status],
                                  ),
                                ),
                              ),
                              const Divider(height: 1),
                              _whenAvailable(data.upcomingRegistrations, (
                                events,
                              ) {
                                if (events.isEmpty) {
                                  return const Text(
                                    'You have no upcoming registered events.',
                                  );
                                }
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final (index, event)
                                        in events.indexed) ...[
                                      if (index > 0) const Divider(height: 1),
                                      _RegistrationRow(
                                        event: event,
                                        onOpenEvent: () => _eventDetails(event),
                                        onOpenPass:
                                            data.verified == true &&
                                                event.registrationStatus ==
                                                    'registered'
                                            ? () => _openPass(eventId: event.id)
                                            : null,
                                      ),
                                    ],
                                  ],
                                );
                              }),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton(
                                  onPressed: () =>
                                      _openActivity('/resident/my-events'),
                                  child: const Text('View My Events'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      _Section(
                        title: 'Resident Services & Impact',
                        subtitle:
                            'Quick access to civic services and your Bayanihan progress.',
                        first: _DashboardPanel(
                          title: 'Quick Civic Services',
                          subtitle: 'Barangay and city resources for residents',
                          minHeight: 310,
                          content: _TileGrid(
                            children: [
                              for (final service in residentCivicServices(
                                context,
                              ))
                                _ServiceTile(service: service),
                            ],
                          ),
                        ),
                        second: _DashboardPanel(
                          title: 'Bayanihan Milestone',
                          subtitle:
                              'Credited service hours and recent achievements',
                          minHeight: 310,
                          content: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 16,
                            children: [
                              _whenAvailable(
                                data.attendance,
                                (attendance) =>
                                    _Bayanihan(attendance: attendance),
                              ),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _Badge(
                                    data.memberships == null
                                        ? 'Memberships unavailable'
                                        : '${data.memberships} approved memberships',
                                    icon: Icons.groups_outlined,
                                  ),
                                  _Badge(
                                    data.certificates == null
                                        ? 'Certificates unavailable'
                                        : '${data.certificates} earned certificates',
                                    icon: Icons.workspace_premium_outlined,
                                  ),
                                ],
                              ),
                              Text(
                                'Recent achievements',
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                              _whenAvailable(data.recentCertificates, (
                                certificates,
                              ) {
                                if (certificates.isEmpty)
                                  return const Text(
                                    'No certificates earned yet.',
                                  );
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final certificate in certificates)
                                      ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        dense: true,
                                        leading: const Icon(
                                          Icons.workspace_premium_outlined,
                                        ),
                                        title: Text(
                                          certificate['title']?.toString() ??
                                              'Certificate earned',
                                        ),
                                      ),
                                  ],
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    final insideShell =
        context.findAncestorWidgetOfExactType<KaisaResponsiveShell>() != null;
    return Theme(
      data: KaisaTypography.homeTheme(context),
      child: insideShell
          ? page
          : KaisaResponsiveShell(location: '/resident/home', child: page),
    );
  }

  Widget _whenAvailable<T>(T? data, Widget Function(T) render) =>
      data == null ? _unavailable() : render(data);

  Widget _unavailable() => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: _refresh,
      icon: const Icon(Icons.refresh, size: 17),
      label: const Text('Data unavailable · Retry'),
    ),
  );
}

class _Greeting extends StatelessWidget {
  const _Greeting({
    required this.data,
    required this.onExplore,
    required this.onPass,
  });
  final ResidentHomeData data;
  final VoidCallback onExplore, onPass;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final metadata = Supabase.instance.client.auth.currentUser?.userMetadata;
    final name =
        (data.profile?['first_name'] ??
                data.profile?['full_name'] ??
                metadata?['first_name'] ??
                'Resident')
            .toString()
            .trim()
            .split(RegExp(r'\s+'))
            .first;
    final location =
        [data.profile?['barangay'], data.profile?['city_municipality']]
            .whereType<String>()
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .join(', ');
    final intro = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(
          'Magandang araw, ${name.isEmpty ? 'Resident' : name}.',
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontFamily: 'Outfit',
            fontWeight: FontWeight.w700,
          ),
        ),
        if (location.isNotEmpty)
          Text(location, style: TextStyle(color: colors.onSurfaceVariant)),
        if (data.verified == true)
          const _Badge(
            'Tier 2 · Identity verified',
            icon: Icons.verified_outlined,
          )
        else if (data.verified == false)
          TextButton.icon(
            onPressed: () => context.push('/resident/verification-status'),
            icon: const Icon(Icons.badge_outlined, size: 17),
            label: const Text('Tier 1 · Verification status'),
          ),
      ],
    );
    final actions = Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: onPass,
          icon: const Icon(Icons.qr_code_2, size: 18),
          label: const Text('My QR Pass'),
        ),
        FilledButton.icon(
          onPressed: onExplore,
          icon: const Icon(Icons.explore_outlined, size: 18),
          label: const Text('Explore Events'),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 700
          ? Row(
              spacing: 18,
              children: [
                Expanded(child: intro),
                actions,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 14,
              children: [intro, actions],
            ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.subtitle,
    required this.first,
    required this.second,
  });
  final String title, subtitle;
  final Widget first, second;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 14,
    children: [
      _Heading(title: title, subtitle: subtitle, section: true),
      LayoutBuilder(
        builder: (context, constraints) => constraints.maxWidth >= 720
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 24,
                children: [
                  Expanded(child: first),
                  Expanded(child: second),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [first, second],
              ),
      ),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, this.subtitle, this.section = false});
  final String title;
  final String? subtitle;
  final bool section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        Text(
          title,
          style:
              (section
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.titleLarge)
                  ?.copyWith(fontFamily: 'Outfit', fontWeight: FontWeight.w700),
        ),
        if (subtitle case final value?)
          Text(
            value,
            style: TextStyle(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 13,
            ),
          ),
      ],
    );
  }
}

class _DashboardPanel extends StatelessWidget {
  const _DashboardPanel({
    required this.title,
    this.subtitle,
    this.headerAction,
    required this.content,
    this.minHeight = 310,
  });
  final String title;
  final String? subtitle;
  final Widget? headerAction;
  final Widget content;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.brightness == Brightness.light
          ? Colors.white
          : theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: 20,
            children: [
              if (headerAction case final action?)
                LayoutBuilder(
                  builder: (context, constraints) => constraints.maxWidth >= 320
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 12,
                          children: [
                            Expanded(
                              child: _Heading(title: title, subtitle: subtitle),
                            ),
                            action,
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 8,
                          children: [
                            _Heading(title: title, subtitle: subtitle),
                            action,
                          ],
                        ),
                )
              else
                _Heading(title: title, subtitle: subtitle),
              content,
            ],
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, {this.gold = false, this.icon});
  final String label;
  final bool gold;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = gold
        ? dark
              ? const Color(0xFF5E430A)
              : const Color(0xFFFFE7BA)
        : dark
        ? colors.primaryContainer
        : const Color(0xFFDCFCE7);
    final foreground = gold
        ? dark
              ? const Color(0xFFFFDF90)
              : const Color(0xFF654800)
        : dark
        ? colors.onPrimaryContainer
        : const Color(0xFF00492C);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Wrap(
          spacing: 5,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (icon case final value?)
              Icon(value, color: foreground, size: 14),
            Text(
              label,
              style: TextStyle(
                color: foreground,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _hours(Duration duration) => (duration.inMinutes / 60).toStringAsFixed(
  duration.inMinutes % 60 == 0 ? 0 : 1,
);

class _BarChart extends StatelessWidget {
  const _BarChart({
    required this.months,
    required this.first,
    required this.firstLabel,
    this.second,
    this.secondLabel,
    this.showValues = false,
    required this.onFirst,
    this.onSecond,
  });
  final List<DateTime> months;
  final List<int> first;
  final String firstLabel;
  final List<int>? second;
  final String? secondLabel;
  final bool showValues;
  final ValueChanged<DateTime> onFirst;
  final ValueChanged<DateTime>? onSecond;

  @override
  Widget build(BuildContext context) {
    if (first.every((value) => value == 0) &&
        (second?.every((value) => value == 0) ?? true)) {
      return const Text('No participation recorded in this period.');
    }
    final colors = Theme.of(context).colorScheme;
    final date = MaterialLocalizations.of(context);
    final peak = [
      ...first,
      ...?second,
    ].fold<int>(1, (maximum, value) => value > maximum ? value : maximum);
    Widget bar(int count, Color color, String label, VoidCallback? onTap) =>
        Flexible(
          child: Tooltip(
            message: '$label: $count',
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                width: 30,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    if (showValues)
                      Text(
                        '$count',
                        style: const TextStyle(fontSize: 11),
                        overflow: TextOverflow.clip,
                      ),
                    Container(
                      height: count == 0 ? 2 : 112 * count / peak,
                      decoration: BoxDecoration(
                        color: count == 0 ? colors.outlineVariant : color,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            _Legend(color: colors.primary, label: firstLabel),
            if (secondLabel case final label?)
              _Legend(color: _gold, label: label),
          ],
        ),
        SizedBox(
          height: 168,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (index, month) in months.indexed)
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        spacing: 3,
                        children: [
                          bar(
                            first[index],
                            colors.primary,
                            '${date.formatMonthYear(month)} · $firstLabel',
                            () => onFirst(month),
                          ),
                          if (second case final values?)
                            bar(
                              values[index],
                              _gold,
                              '${date.formatMonthYear(month)} · $secondLabel',
                              onSecond == null ? null : () => onSecond!(month),
                            ),
                        ],
                      ),
                      Divider(height: 8, color: colors.outlineVariant),
                      Text(
                        date.formatShortMonthDay(month).split(' ').first,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.onSurfaceVariant,
                        ),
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

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 7,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      Flexible(child: Text(label, style: const TextStyle(fontSize: 12))),
    ],
  );
}

class _Categories extends StatelessWidget {
  const _Categories({required this.values, required this.onSelect});
  final Map<String, int> values;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return const Text('No verified participation yet.');
    final theme = Theme.of(context);
    final colors = [
      theme.colorScheme.primary,
      _gold,
      const Color(0xFF599475),
      const Color(0xFF52627A),
    ];
    final entries = values.entries.toList();
    final total = values.values.fold(0, (sum, value) => sum + value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            height: 14,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, entry) in entries.indexed)
                  Expanded(
                    flex: entry.value,
                    child: Tooltip(
                      message: '${entry.key}: ${entry.value} of $total events',
                      child: InkWell(
                        onTap: () => onSelect(entry.key),
                        child: ColoredBox(color: colors[index]),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        _TileGrid(
          children: [
            for (final (index, entry) in entries.indexed)
              _Inset(
                onTap: () => onSelect(entry.key),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: _Legend(color: colors[index], label: entry.key),
                    ),
                    Text(
                      '${(entry.value * 100 / total).round()}%',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 11.0;
      final width = constraints.maxWidth >= 328
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _Inset extends StatelessWidget {
  const _Inset({required this.child, this.color, this.onTap});
  final Widget child;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: color ?? _secondarySurface(context),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(7),
    ),
    child: InkWell(
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.all(12), child: child),
    ),
  );
}

class _RegistrationSummary extends StatelessWidget {
  const _RegistrationSummary({required this.values, required this.onSelect});
  final Map<String, int> values;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final width = constraints.maxWidth < 285
          ? constraints.maxWidth
          : (constraints.maxWidth - 20) / 3;
      return Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          for (final (index, entry) in values.entries.indexed)
            SizedBox(
              width: width,
              child: _Inset(
                onTap: () => onSelect(entry.key),
                color: dark
                    ? null
                    : [
                        const Color(0xFFDCFCE7),
                        const Color(0xFFFFEFD5),
                        _lowSurface,
                      ][index],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${entry.value}',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontFamily: 'Outfit',
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      entry.key,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _RegistrationRow extends StatelessWidget {
  const _RegistrationRow({
    required this.event,
    required this.onOpenEvent,
    this.onOpenPass,
  });
  final KaisaEvent event;
  final VoidCallback onOpenEvent;
  final VoidCallback? onOpenPass;

  @override
  Widget build(BuildContext context) {
    final date = MaterialLocalizations.of(
      context,
    ).formatShortMonthDay(caviteTime(event.startsAt));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(
            event.title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                [
                  date,
                  event.location,
                ].where((part) => part.isNotEmpty).join(' · '),
                style: const TextStyle(fontSize: 12),
              ),
              _Badge(
                event.registrationStatus == 'attended'
                    ? 'Completed'
                    : 'Confirmed',
              ),
              TextButton(
                onPressed: onOpenPass ?? onOpenEvent,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(onOpenPass == null ? 'Details' : 'View Pass'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({required this.service});
  final ResidentCivicService service;

  @override
  Widget build(BuildContext context) => _Inset(
    onTap: service.open,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 9,
      children: [
        Icon(
          service.icon,
          size: 20,
          color: Theme.of(context).colorScheme.primary,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              Text(
                service.title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                service.detail,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Bayanihan extends StatelessWidget {
  const _Bayanihan({required this.attendance});
  final Duration attendance;

  @override
  Widget build(BuildContext context) {
    const benchmark = Duration(hours: 60);
    final remaining = benchmark - attendance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 9,
      children: [
        Text(
          '${_hours(attendance)} / 60 hrs',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        LinearProgressIndicator(
          value: (attendance.inMinutes / benchmark.inMinutes).clamp(0.0, 1.0),
          minHeight: 10,
          borderRadius: BorderRadius.circular(10),
          backgroundColor: _secondarySurface(context),
          semanticsLabel: 'Progress toward the dashboard’s 60-hour benchmark',
        ),
        Text(
          remaining > Duration.zero
              ? '${_hours(remaining)} hours to the 60-hour benchmark'
              : '60-hour benchmark reached',
        ),
      ],
    );
  }
}
