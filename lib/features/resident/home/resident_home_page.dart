import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../events/kaisa_events_repository.dart';
import '../feed/feed_event_images.dart';
import '../widgets/kaisa_account_refresh.dart';
import '../widgets/kaisa_resident_design.dart';
import '../widgets/kaisa_responsive_shell.dart';

/// KAISA Resident Home — minimalist Civic Dignity design.
///
/// Keeps the existing KAISA shell, routing, font setup, account refresh,
/// profile progress, and feature finder. New dashboard sections read the real
/// KAISA Supabase tables with the signed-in user's RLS-protected session.
/// Nothing on this page simulates verification, participation or notifications.
const _forest = Color(0xFF00492C);
const _deep = Color(0xFF00301B);
const _gold = Color(0xFFFBBA16);
const _ink = Color(0xFF1F2937);
const _muted = Color(0xFF6B7280);
const _line = Color(0xFFE5E7EB);
const _mint = Color(0xFFE7F2EC);
const _goldWash = Color(0xFFFFF8E5);

// Civic Dignity typography: Outfit for headings, Plus Jakarta Sans for
// resident-facing UI, and Inter for analytical numbers and chart labels.
// Only font-family strings cross the Google Fonts boundary. All theme and
// style objects are native Flutter objects (avoids the TextTheme conflict).
String? _outfitFamily(FontWeight weight) =>
    GoogleFonts.outfit(fontWeight: weight).fontFamily;
String? _interFamily(FontWeight weight) =>
    GoogleFonts.inter(fontWeight: weight).fontFamily;

TextStyle _display(
  double size, {
  Color color = _ink,
  FontWeight weight = FontWeight.w600,
  double height = 1.2,
}) => TextStyle(
  fontFamily: 'Plus Jakarta Sans',
  fontSize: size,
  fontWeight: weight,
  letterSpacing: -.25,
  height: height,
  color: color,
);

TextStyle _metric(double size, {Color color = _deep}) => TextStyle(
  fontFamily: _outfitFamily(FontWeight.w700),
  fontSize: size,
  fontWeight: FontWeight.w700,
  height: 1.2,
  color: color,
  fontFeatures: const [FontFeature.tabularFigures()],
);

TextStyle _dataStyle(
  double size, {
  Color color = _muted,
  FontWeight weight = FontWeight.w400,
}) => TextStyle(
  fontFamily: _interFamily(weight),
  fontSize: size,
  fontWeight: weight,
  color: color,
  height: 1.4,
  fontFeatures: const [FontFeature.tabularFigures()],
);

String _field(Map<String, dynamic>? data, String key, [String fallback = '']) {
  final value = data?[key];
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

DateTime? _date(Object? raw) => raw == null
    ? null
    : DateTime.tryParse(raw.toString())?.toUtc().add(const Duration(hours: 8));

String _friendlyDate(Object? raw, {bool withTime = true}) {
  final date = _date(raw);
  if (date == null) return 'Date to be announced';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final day = '${months[date.month - 1]} ${date.day}, ${date.year}';
  if (!withTime) return day;
  final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
  final minutes = date.minute.toString().padLeft(2, '0');
  final meridiem = date.hour < 12 ? 'AM' : 'PM';
  return '$day  •  $hour:$minutes $meridiem';
}

class ResidentHomePage extends StatefulWidget {
  const ResidentHomePage({super.key});

  @override
  State<ResidentHomePage> createState() => _ResidentHomePageState();
}

class _ResidentHomePageState extends State<ResidentHomePage> {
  Map<String, dynamic>? _profile;
  List<Map<String, dynamic>> _events = const [];
  Map<String, dynamic>? _community;

  List<int> _monthlyRegistrations = List.filled(6, 0);
  List<int> _monthlyAttendance = List.filled(6, 0);
  List<int> _monthlyPosts = List.filled(6, 0);
  List<String> _months = const [];
  Map<String, int> _eventCategories = const {};
  Map<String, int> _registrationStatuses = const {};

  bool _loading = true;
  bool _refreshing = false;
  bool _signedOut = false;
  bool _tier2 = false;
  Set<String> _errors = const {};
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    kaisaAccountRefresh.addListener(_onAccountChanged);
    _loadDashboard();
  }

  @override
  void dispose() {
    _requestId++;
    kaisaAccountRefresh.removeListener(_onAccountChanged);
    super.dispose();
  }

  void _onAccountChanged() => _loadDashboard();

  String get _firstName {
    final metadata =
        Supabase.instance.client.auth.currentUser?.userMetadata ?? {};
    final raw =
        (_profile?['first_name'] ??
                metadata['first_name'] ??
                metadata['firstName'] ??
                _profile?['full_name'] ??
                metadata['full_name'] ??
                '')
            .toString()
            .trim();
    return raw.isEmpty ? 'Resident' : raw.split(RegExp(r'\s+')).first;
  }

  String get _location {
    final fields = [
      _field(_profile, 'barangay'),
      _field(_profile, 'city_municipality'),
    ].where((entry) => entry.isNotEmpty);
    return fields.isEmpty ? 'Set your community location' : fields.join(', ');
  }

  Future<void> _attempt(
    String label,
    Set<String> errors,
    Future<void> Function() fetch,
  ) async {
    try {
      await fetch();
    } catch (error) {
      errors.add(label);
      debugPrint('KAISA home [$label] failed: $error');
    }
  }

  /// Loads only verified KAISA tables and columns. Individual section errors
  /// are isolated, so an unavailable feed never blocks profile or events.
  Future<void> _loadDashboard() async {
    final requestId = ++_requestId;
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _signedOut = true;
        _loading = false;
        _refreshing = false;
        _profile = null;
        _events = const [];
        _errors = const {};
      });
      return;
    }

    if (mounted) {
      setState(() {
        _signedOut = false;
        _loading = true;
      });
    }

    final errors = <String>{};
    Map<String, dynamic>? profile;
    List<Map<String, dynamic>> events = [];
    Map<String, dynamic>? community;
    var tier2 = false;
    final uid = user.id;
    final now = DateTime.now();
    final start = DateTime(now.year, now.month - 5);
    const monthNames = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final months = List.generate(
      6,
      (i) => monthNames[DateTime(start.year, start.month + i).month - 1],
    );
    final monthlyRegistrations = List<int>.filled(6, 0);
    final monthlyAttendance = List<int>.filled(6, 0);
    final monthlyPosts = List<int>.filled(6, 0);
    final eventCategories = <String, int>{};
    final registrationStatuses = <String, int>{};
    // Count each month on the server so API row limits cannot truncate trends.
    Future<void> monthly(
      String table,
      String dateColumn,
      String ownerColumn,
      String owner,
      List<int> values,
    ) async {
      await Future.wait<void>(
        List.generate(6, (i) async {
          final a = DateTime(start.year, start.month + i);
          final b = DateTime(start.year, start.month + i + 1);
          final result = await client
              .from(table)
              .select('id')
              .eq(ownerColumn, owner)
              .gte(dateColumn, a.toUtc().toIso8601String())
              .lt(dateColumn, b.toUtc().toIso8601String())
              .count(CountOption.exact);
          values[i] = result.count;
        }),
      );
    }

    await Future.wait<void>([
      _attempt(
        'registrationTrend',
        errors,
        () => monthly(
          'kaisa_event_registrations',
          'registered_at',
          'user_id',
          uid,
          monthlyRegistrations,
        ),
      ),
      _attempt(
        'attendanceTrend',
        errors,
        () => monthly(
          'kaisa_event_attendance',
          'checked_in_at',
          'user_id',
          uid,
          monthlyAttendance,
        ),
      ),
      _attempt(
        'postTrend',
        errors,
        () => monthly(
          'kaisa_feed_posts',
          'created_at',
          'visibility',
          'public',
          monthlyPosts,
        ),
      ),
      _attempt('eventCategories', errors, () async {
        final rows = await client
            .from('kaisa_events')
            .select('category')
            .eq('status', 'published')
            .gte('starts_at', now.toUtc().toIso8601String())
            .order('starts_at')
            .limit(100);
        for (final row in rows) {
          final name = _field(row, 'category', 'Uncategorized');
          eventCategories[name] = (eventCategories[name] ?? 0) + 1;
        }
      }),
      _attempt('registrationStatuses', errors, () async {
        final total = await client
            .from('kaisa_event_registrations')
            .select('id')
            .eq('user_id', uid)
            .count(CountOption.exact);
        for (final status in [
          'registered',
          'confirmed',
          'attended',
          'cancelled',
        ]) {
          final result = await client
              .from('kaisa_event_registrations')
              .select('id')
              .eq('user_id', uid)
              .eq('status', status)
              .count(CountOption.exact);
          if (result.count > 0) registrationStatuses[status] = result.count;
        }
        final other =
            total.count -
            registrationStatuses.values.fold<int>(0, (a, b) => a + b);
        if (other > 0) registrationStatuses['Other'] = other;
      }),
      _attempt('profile', errors, () async {
        profile = await client
            .from('resident_profiles')
            .select(
              'first_name,last_name,middle_name,full_name,birth_date,'
              'mobile_number,province,city_municipality,barangay,street_address',
            )
            .eq('user_id', uid)
            .maybeSingle();
      }),
      _attempt('events', errors, () async {
        final now = DateTime.now();
        final catalog = await KaisaEventsRepository.instance.listEvents();
        events =
            (catalog
                    .where(
                      (event) =>
                          event.isRegistered && event.startsAt.isAfter(now),
                    )
                    .toList()
                  ..sort((a, b) => a.startsAt.compareTo(b.startsAt)))
                .take(6)
                .map(
                  (event) => {
                    ...event.toRouteExtra(),
                    'id': event.id,
                    'starts_at': event.startsAt.toIso8601String(),
                    'organization_name': event.organization,
                    'registration_status': event.registrationStatus,
                  },
                )
                .toList();
      }),
      _attempt('tier2', errors, () async {
        tier2 = await KaisaEventsRepository.instance.isTier2();
      }),
      _attempt('community', errors, () async {
        final catalog = await client.rpc('kaisa_public_welcome_catalog') as Map;
        community = (catalog['metrics'] as Map?)?.cast<String, dynamic>();
      }),
    ]);

    if (!mounted || requestId != _requestId) return;
    setState(() {
      _monthlyRegistrations = monthlyRegistrations;
      _monthlyAttendance = monthlyAttendance;
      _monthlyPosts = monthlyPosts;
      _months = months;
      _eventCategories = eventCategories;
      _registrationStatuses = registrationStatuses;
      _profile = profile;
      _events = events;
      _community = community;
      _tier2 = tier2;
      _errors = errors;
      _loading = false;
      _refreshing = false;
    });
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    await _loadDashboard();
  }

  void _go(String path) => context.go(path);

  Widget _buildDashboard(double width) {
    final compact = width < 600;
    final pagePadding = KaisaResidentDesign.pagePadding(width);
    return RefreshIndicator(
      color: _forest,
      onRefresh: _refresh,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          pagePadding,
          compact ? 20 : 34,
          pagePadding,
          compact ? 46 : 64,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _TopGreeting(
                  name: _firstName,
                  location: _location,
                  compact: compact,
                ),
                if (_signedOut) ...[
                  const SizedBox(height: 18),
                  _StateNotice(
                    icon: Icons.lock_outline,
                    message: 'Sign in to see your resident dashboard.',
                    actionLabel: 'Log in',
                    onAction: () => _go('/login'),
                  ),
                ] else ...[
                  const SizedBox(height: 22),
                  const _SectionHeading(
                    title: 'Your community at a glance',
                    subtitle:
                        'See how your community is participating and making an impact.',
                  ),
                  const SizedBox(height: 14),
                  if (_community case final data?)
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final (key, title, detail) in const [
                          (
                            'published_organizations',
                            'Published organizations',
                            'Organizations listed in the civic directory.',
                          ),
                          (
                            'published_events',
                            'Published events',
                            'Community events published in KAISA.',
                          ),
                          (
                            'confirmed_check_ins',
                            'Confirmed check-ins',
                            'Attendance records across published events.',
                          ),
                        ])
                          if (data[key] case final num count)
                            ActionChip(
                              tooltip: detail,
                              label: Text('$count · $title'),
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (dialog) => AlertDialog(
                                  title: Text(title),
                                  content: Text('$count · $detail'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(dialog),
                                      child: const Text('Close'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                      ],
                    )
                  else if (_loading)
                    const _LoadingPanel()
                  else
                    const Text('Community totals are currently unavailable.'),
                  const SizedBox(height: 12),
                  _AnalyticsGrid(
                    community: true,
                    loading: _loading,
                    errors: _errors,
                    months: _months,
                    registrations: _monthlyRegistrations,
                    attendance: _monthlyAttendance,
                    posts: _monthlyPosts,
                    categories: _eventCategories,
                    statuses: _registrationStatuses,
                  ),
                  const SizedBox(height: 28),
                  const _SectionHeading(
                    title: 'Your participation',
                    subtitle:
                        'Your own KAISA activity over the last six calendar months.',
                  ),
                  const SizedBox(height: 12),
                  _AnalyticsGrid(
                    community: false,
                    loading: _loading,
                    errors: _errors,
                    months: _months,
                    registrations: _monthlyRegistrations,
                    attendance: _monthlyAttendance,
                    posts: _monthlyPosts,
                    categories: _eventCategories,
                    statuses: _registrationStatuses,
                  ),
                  const SizedBox(height: 30),
                  _SectionHeading(
                    title: 'Upcoming in your activity',
                    subtitle: 'Events you are registered to join.',
                    action: 'View All',
                    onAction: () => _go('/resident/my-events'),
                  ),
                  const SizedBox(height: 12),
                  _UpcomingEvents(
                    events: _events,
                    loading: _loading,
                    failed: _errors.contains('events'),
                    onOpenEvents: () => _go('/resident/feed'),
                  ),
                  if (_tier2 && _events.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    OutlinedButton.icon(
                      onPressed: () => _go('/resident/my-qr'),
                      icon: const Icon(Icons.qr_code_2),
                      label: const Text('My QR Pass'),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: LayoutBuilder(
        builder: (context, constraints) =>
            _buildDashboard(constraints.maxWidth),
      ),
    );
    // Preserve the existing mobile/desktop shell and its navigation.
    final insideShell =
        context.findAncestorWidgetOfExactType<KaisaResponsiveShell>() != null;
    return Theme(
      data: KaisaTypography.homeTheme(context),
      child: insideShell ? page : KaisaResponsiveShell(child: page),
    );
  }
}

class _TopGreeting extends StatelessWidget {
  const _TopGreeting({
    required this.name,
    required this.location,
    required this.compact,
  });
  final String name, location;
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      Text(
        'Magandang araw, $name.',
        style: _display(
          compact ? 27 : 34,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      Text(location, style: Theme.of(context).textTheme.bodyMedium),
    ],
  );
}

class _OutlinePanel extends StatelessWidget {
  const _OutlinePanel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: child,
  );
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.title,
    required this.subtitle,
    this.action,
    this.onAction,
  });
  final String title;
  final String subtitle;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: _display(
                23,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
      if (action != null && onAction != null) ...[
        const SizedBox(width: 4),
        TextButton(
          onPressed: onAction,
          style: TextButton.styleFrom(
            foregroundColor: _forest,
            padding: const EdgeInsets.symmetric(horizontal: 5),
          ),
          child: Text(action!, style: const TextStyle(fontSize: 12)),
        ),
      ],
    ],
  );
}

class _UpcomingEvents extends StatelessWidget {
  const _UpcomingEvents({
    required this.events,
    required this.loading,
    required this.failed,
    required this.onOpenEvents,
  });
  final List<Map<String, dynamic>> events;
  final bool loading;
  final bool failed;
  final VoidCallback onOpenEvents;

  @override
  Widget build(BuildContext context) {
    if (loading) return const _LoadingPanel();
    if (failed) {
      return const _EmptyPanel(
        icon: Icons.wifi_off_outlined,
        message: 'Upcoming events could not be loaded.',
      );
    }
    if (events.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('You are not registered for an upcoming event.'),
          TextButton(
            onPressed: onOpenEvents,
            child: const Text('Explore the Feed'),
          ),
        ],
      );
    }
    return LayoutBuilder(
      builder: (_, constraints) {
        final columns = constraints.maxWidth >= 800 ? 3 : 1;
        const gap = 12.0;
        final cell = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final event in events)
              SizedBox(
                width: cell,
                child: _OutlinePanel(
                  child: InkWell(
                    onTap: () =>
                        context.push('/resident/event-details', extra: event),
                    child: Padding(
                      padding: const EdgeInsets.all(17),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: AspectRatio(
                              aspectRatio: 2.7,
                              child: Image.asset(
                                feedEventCoverAsset(event['id'] as String),
                                fit: BoxFit.cover,
                                excludeFromSemantics: true,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: _mint,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  _field(event, 'category', 'Community'),
                                  style: const TextStyle(
                                    color: _forest,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              const Icon(
                                Icons.arrow_outward_rounded,
                                color: _forest,
                                size: 17,
                              ),
                            ],
                          ),
                          const SizedBox(height: 13),
                          Text(
                            _field(event, 'title', 'Community event'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: _display(
                              15,
                              height: 1.3,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _field(
                              event,
                              'organization_name',
                              'Community organizer',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            event['registration_status'] == 'attended'
                                ? 'Attendance recorded'
                                : 'Registered',
                          ),
                          TextButton(
                            onPressed: () => context.push(
                              '/resident/event-details',
                              extra: event,
                            ),
                            child: const Text('View Event'),
                          ),
                          const SizedBox(height: 16),
                          _SmallMetadata(
                            Icons.calendar_today_outlined,
                            _friendlyDate(event['starts_at']),
                          ),
                          const SizedBox(height: 8),
                          _SmallMetadata(
                            Icons.place_outlined,
                            _field(
                              event,
                              'location',
                              'Location to be announced',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SmallMetadata extends StatelessWidget {
  const _SmallMetadata(this.icon, this.content);
  final IconData icon;
  final String content;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 15, color: _forest),
      const SizedBox(width: 7),
      Expanded(
        child: Text(
          content,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    ],
  );
}

class _EmptyPanel extends StatelessWidget {
  const _EmptyPanel({required this.icon, required this.message});
  final IconData icon;
  final String message;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 27),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: _forest, size: 25),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
        ],
      ),
    ),
  );
}

class _LoadingPanel extends StatelessWidget {
  const _LoadingPanel();
  @override
  Widget build(BuildContext context) {
    final content = const SizedBox(
      height: 88,
      child: Center(
        child: CircularProgressIndicator(strokeWidth: 2, color: _forest),
      ),
    );
    return _OutlinePanel(child: content);
  }
}

class _StateNotice extends StatelessWidget {
  const _StateNotice({
    required this.icon,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });
  final IconData icon;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _goldWash,
      border: const Border(left: BorderSide(color: _gold, width: 4)),
    ),
    child: Row(
      children: [
        Icon(icon, color: _deep, size: 20),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: _ink, fontSize: 12),
          ),
        ),
        TextButton(
          onPressed: onAction,
          style: TextButton.styleFrom(foregroundColor: _forest),
          child: Text(actionLabel),
        ),
      ],
    ),
  );
}

/// Native Flutter charts: no extra chart dependency or font override.
class _AnalyticsGrid extends StatelessWidget {
  const _AnalyticsGrid({
    required this.community,
    required this.loading,
    required this.errors,
    required this.months,
    required this.registrations,
    required this.attendance,
    required this.posts,
    required this.categories,
    required this.statuses,
  });
  final bool community;
  final bool loading;
  final Set<String> errors;
  final List<String> months;
  final List<int> registrations, attendance, posts;
  final Map<String, int> categories, statuses;

  Widget panel(
    BuildContext context,
    String title,
    String subtitle,
    List<String> keys,
    Widget content,
  ) => _OutlinePanel(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: _display(20, color: Theme.of(context).colorScheme.onSurface),
          ),
          const SizedBox(height: 5),
          Text(
            subtitle,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 18),
          if (loading)
            const LinearProgressIndicator(color: _forest)
          else if (keys.any(errors.contains))
            Text(
              'Data unavailable. Refresh to retry.',
              style: TextStyle(color: _muted),
            )
          else
            content,
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth >= 760
          ? (constraints.maxWidth - 14) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [
          if (!community)
            SizedBox(
              width: width,
              child: panel(
                context,
                'Participation over time',
                'Registration records and event check-ins',
                ['registrationTrend', 'attendanceTrend'],
                _MonthlyBars(
                  months: months,
                  first: registrations,
                  second: attendance,
                  firstLabel: 'Registrations',
                  secondLabel: 'Check-ins',
                ),
              ),
            ),
          if (community)
            SizedBox(
              width: width,
              child: panel(
                context,
                'Community activity',
                'Public feed posts visible to your account',
                ['postTrend'],
                _MonthlyBars(
                  months: months,
                  first: posts,
                  firstLabel: 'Public posts',
                ),
              ),
            ),
          if (community)
            SizedBox(
              width: width,
              child: panel(
                context,
                'Upcoming event categories',
                'Breakdown of the next 100 published events',
                ['eventCategories'],
                _Breakdown(values: categories),
              ),
            ),
          if (!community)
            SizedBox(
              width: width,
              child: panel(
                context,
                'My registration status',
                'All your event registration records',
                ['registrationStatuses'],
                _Breakdown(values: statuses),
              ),
            ),
        ],
      );
    },
  );
}

class _MonthlyBars extends StatelessWidget {
  const _MonthlyBars({
    required this.months,
    required this.first,
    required this.firstLabel,
    this.second,
    this.secondLabel,
  });
  final List<String> months;
  final List<int> first;
  final List<int>? second;
  final String firstLabel;
  final String? secondLabel;
  @override
  Widget build(BuildContext context) {
    final peak = [...first, ...?second].fold<int>(1, (a, b) => a > b ? a : b);
    Widget bar(int value, Color color, String label, String month) => Expanded(
      child: Tooltip(
        message: '$month · $label: $value',
        triggerMode: TooltipTriggerMode.tap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              '$value',
              style: _dataStyle(
                11,
                color: Theme.of(context).colorScheme.onSurface,
                weight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 3),
            Container(
              height: 82 * value / peak + (value == 0 ? 1 : 0),
              width: double.infinity,
              decoration: BoxDecoration(
                color: color,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(4),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _ChartKey(
              label: firstLabel,
              color: Theme.of(context).colorScheme.primary,
            ),
            if (secondLabel != null)
              _ChartKey(label: secondLabel!, color: _gold),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 136,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < months.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              bar(
                                first[i],
                                Theme.of(context).colorScheme.primary,
                                firstLabel,
                                months[i],
                              ),
                              if (second != null) ...[
                                const SizedBox(width: 3),
                                bar(second![i], _gold, secondLabel!, months[i]),
                              ],
                            ],
                          ),
                        ),
                        const Divider(height: 7, color: _line),
                        Text(
                          months[i],
                          style: _dataStyle(
                            11,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (first.every((v) => v == 0) &&
            (second?.every((v) => v == 0) ?? true))
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'No activity during this period.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ),
      ],
    );
  }
}

class _ChartKey extends StatelessWidget {
  const _ChartKey({required this.label, required this.color});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 6),
      Flexible(
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: _dataStyle(
            11,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    ],
  );
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.values});
  final Map<String, int> values;
  @override
  Widget build(BuildContext context) {
    final total = values.values.fold<int>(0, (a, b) => a + b);
    if (total == 0)
      return const Text(
        'No records yet.',
        style: TextStyle(color: _muted, fontSize: 13),
      );
    final entries = values.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$total',
          style: _metric(30, color: Theme.of(context).colorScheme.onSurface),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                for (var i = 0; i < entries.length; i++)
                  if (entries[i].value > 0)
                    Expanded(
                      flex: entries[i].value,
                      child: Tooltip(
                        message: '${entries[i].key}: ${entries[i].value}',
                        triggerMode: TooltipTriggerMode.tap,
                        child: ColoredBox(
                          color: [
                            Theme.of(context).colorScheme.primary,
                            _gold,
                            const Color(0xFF719B85),
                            const Color(0xFF8B9CB0),
                          ][i % 4],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < entries.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: _ChartKey(
                    label: entries[i].key,
                    color: [
                      Theme.of(context).colorScheme.primary,
                      _gold,
                      const Color(0xFF719B85),
                      const Color(0xFF8B9CB0),
                    ][i % 4],
                  ),
                ),
                Text(
                  '${entries[i].value}  ·  ${(entries[i].value * 100 / total).round()}%',
                  style: _dataStyle(
                    12,
                    color: Theme.of(context).colorScheme.onSurface,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
