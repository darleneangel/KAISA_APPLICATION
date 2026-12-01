import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/theme/kaisa_responsive_layout.dart';
import '../../resident/feed/feed_event_filters.dart';
import '../../resident/feed/feed_event_images.dart';
import '../../resident/organizations/organization_profile_widgets.dart';
import '../widgets/auth_photo_backdrop.dart';

part 'welcome_web.part.dart';

const _forest = Color(0xFF0E4D34);
const _ink = Color(0xFF1E293B);
const _muted = Color(0xFF475569);
const _line = Color(0xFFDCE7E0);
const _gold = Color(0xFFFDBC19);
const _paper = Color(0xFFF8FCFA);

enum _Section {
  services('Services'),
  events('Events'),
  organizations('Organizations'),
  about('About');

  const _Section(this.label);
  final String label;
}

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _scroll = ScrollController();
  final _anchors = {
    for (final section in _Section.values) section: GlobalKey(),
  };
  late Future<_WelcomeCatalog> _catalog;
  Timer? _timer;
  int _index = 0;
  bool _paused = false;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _catalog = _WelcomeCatalog.load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _scheduleSlides();
  }

  void _scheduleSlides() {
    _timer?.cancel();
    if (_paused || _reduceMotion) return;
    _timer = Timer.periodic(AuthPhotoBackdrop.slideInterval, (_) {
      setState(() => _index = (_index + 1) % AuthBackdropPhoto.values.length);
    });
  }

  Duration get _scrollDuration =>
      _reduceMotion ? Duration.zero : const Duration(milliseconds: 350);

  void _goHome() {
    if (_reduceMotion) {
      _scroll.jumpTo(0);
    } else {
      _scroll.animateTo(0, duration: _scrollDuration, curve: Curves.easeInOut);
    }
  }

  void _openSection(_Section section) {
    final anchor = _anchors[section]?.currentContext;
    if (anchor == null) return;
    Scrollable.ensureVisible(
      anchor,
      duration: _scrollDuration,
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final photo = AuthBackdropPhoto.values[_index];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AuthPhotoBackdrop.baseColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            AuthPhotoBackdrop(photo: photo),
            SafeArea(
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final desktop = KaisaBreakpoints.isDesktop(bounds.maxWidth);
                  return Column(
                    children: [
                      AnimatedBuilder(
                        animation: _scroll,
                        child: _WelcomeHeader(
                          desktop: desktop,
                          onHome: _goHome,
                          onSection: _openSection,
                        ),
                        builder: (context, child) {
                          final scrolled =
                              _scroll.hasClients && _scroll.offset > 2;
                          return ClipRect(
                            child: BackdropFilter(
                              enabled: scrolled,
                              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                              child: ColoredBox(
                                color: scrolled
                                    ? const Color(0xA6002818)
                                    : Colors.transparent,
                                child: child,
                              ),
                            ),
                          );
                        },
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, viewport) => SingleChildScrollView(
                            controller: _scroll,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _WelcomeHero(
                                  desktop: desktop,
                                  minHeight: viewport.maxHeight
                                      .clamp(440.0, 820.0)
                                      .toDouble(),
                                  photo: photo,
                                  paused: _paused,
                                  onTogglePhotos: _reduceMotion
                                      ? null
                                      : () {
                                          setState(() => _paused = !_paused);
                                          _scheduleSlides();
                                        },
                                ),
                                ColoredBox(
                                  color: _paper,
                                  child: FutureBuilder<_WelcomeCatalog>(
                                    future: _catalog,
                                    builder: (context, snapshot) =>
                                        KaisaAdaptiveContent(
                                          verticalPadding: 16,
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              _WelcomeSection(
                                                key:
                                                    _anchors[_Section.services],
                                                title: 'What KAISA offers',
                                                child:
                                                    const _ResidentServices(),
                                              ),
                                              _WelcomeSection(
                                                key: _anchors[_Section.events],
                                                title: 'Upcoming events',
                                                child: _CatalogContent(
                                                  snapshot: snapshot,
                                                  onRetry: () => setState(
                                                    () => _catalog =
                                                        _WelcomeCatalog.load(),
                                                  ),
                                                  builder: (data) =>
                                                      _UpcomingEvents(
                                                        events: data.events,
                                                      ),
                                                ),
                                              ),
                                              _WelcomeSection(
                                                key:
                                                    _anchors[_Section
                                                        .organizations],
                                                title: 'Popular organizations',
                                                child: _CatalogContent(
                                                  snapshot: snapshot,
                                                  onRetry: () => setState(
                                                    () => _catalog =
                                                        _WelcomeCatalog.load(),
                                                  ),
                                                  builder: (data) =>
                                                      _PopularOrganizations(
                                                        data: data,
                                                      ),
                                                ),
                                              ),
                                              _WelcomeSection(
                                                key: _anchors[_Section.about],
                                                title: 'About KAISA',
                                                child: const _AboutKaisa(),
                                              ),
                                            ],
                                          ),
                                        ),
                                  ),
                                ),
                              ],
                            ),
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
  }
}

class _WelcomeCatalog {
  const _WelcomeCatalog({
    required this.events,
    required this.topRated,
    required this.mostFollowed,
  });

  final List<Map<String, dynamic>> events, topRated, mostFollowed;

  static Future<_WelcomeCatalog> load() async {
    final payload =
        await Supabase.instance.client
                .rpc('kaisa_public_welcome_catalog')
                .timeout(const Duration(seconds: 12))
            as Map<String, dynamic>;
    List<Map<String, dynamic>> rows(String key) =>
        (payload[key] as List).cast<Map<String, dynamic>>();
    return _WelcomeCatalog(
      events: rows('events'),
      topRated: rows('top_rated'),
      mostFollowed: rows('most_followed'),
    );
  }
}

class _WelcomeSection extends StatelessWidget {
  const _WelcomeSection({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 30),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 1, color: _line),
        const SizedBox(height: 28),
        Semantics(header: true, child: Text(title, style: _heading(30))),
        const SizedBox(height: 18),
        child,
      ],
    ),
  );
}

class _ResidentServices extends StatelessWidget {
  const _ResidentServices();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 20,
    children: [
      for (final (icon, title, description) in const [
        (
          Icons.verified_user_outlined,
          'Resident verification',
          'Submit the required information for verification and track the status of your application.',
        ),
        (
          Icons.event_available_outlined,
          'Event registration',
          'Find upcoming activities, review event requirements, and manage your registrations.',
        ),
        (
          Icons.qr_code_2,
          'Digital event passes',
          'Open My QR to view or download your pass for an eligible registered event.',
        ),
        (
          Icons.groups_outlined,
          'Organization participation',
          'Explore local organizations, follow their updates, and request membership where available.',
        ),
        (
          Icons.notifications_none,
          'Community updates',
          'Read announcements and check notifications from your resident account.',
        ),
      ])
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 14,
          children: [
            Icon(icon, color: _forest),
            Expanded(
              child: _WelcomeListEntry(title: title, details: description),
            ),
          ],
        ),
    ],
  );
}

class _CatalogContent extends StatelessWidget {
  const _CatalogContent({
    required this.snapshot,
    required this.onRetry,
    required this.builder,
  });

  final AsyncSnapshot<_WelcomeCatalog> snapshot;
  final VoidCallback onRetry;
  final Widget Function(_WelcomeCatalog) builder;

  @override
  Widget build(BuildContext context) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const LinearProgressIndicator(
        semanticsLabel: 'Loading public listings',
      );
    }
    if (snapshot.hasError || !snapshot.hasData) {
      return Wrap(
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Listings are temporarily unavailable.', style: _body(14)),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      );
    }
    return builder(snapshot.requireData);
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
    final localizations = MaterialLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 16,
      children: [
        for (final event in events)
          _WelcomeListEntry(
            title: event['title'] as String,
            image: Image.asset(
              feedEventCoverAsset(event['id'] as String?),
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            ),
            details: [
              if (DateTime.tryParse(event['starts_at'] as String)
                  case final date?)
                _formatDate(localizations, date),
              if ((event['location'] as String).trim().isNotEmpty)
                event['location'] as String,
              event['organization_name'] as String,
            ].join(' • '),
          ),
        Text('Log in to view event details and register.', style: _body(14)),
      ],
    );
  }

  String _formatDate(MaterialLocalizations localizations, DateTime value) {
    final time = feedManilaTime(value);
    return '${localizations.formatFullDate(time)} · '
        '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time))} PHT';
  }
}

class _PopularOrganizations extends StatelessWidget {
  const _PopularOrganizations({required this.data});
  final _WelcomeCatalog data;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 700;
      final width = wide
          ? (constraints.maxWidth - 32) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: 32,
        runSpacing: 22,
        children: [
          for (final (label, rows, empty) in [
            (
              'Highest rated',
              data.topRated,
              'There are no published ratings yet.',
            ),
            (
              'Most followed',
              data.mostFollowed,
              'There are no followed organizations yet.',
            ),
          ])
            SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 12,
                children: [
                  Text(label, style: _heading(20)),
                  if (rows.isEmpty) Text(empty, style: _body(15)),
                  for (final row in rows)
                    _WelcomeListEntry(
                      title: row['name'] as String,
                      image: _OrganizationThumbnail(row: row),
                      details: [
                        row['category'] as String,
                        if (row['rating'] case final num rating)
                          '${rating.toStringAsFixed(1)} / 5 (${row['rating_count']} ratings)',
                        "${row['follower_count']} followers",
                      ].join(' • '),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _WelcomeListEntry extends StatelessWidget {
  const _WelcomeListEntry({
    required this.title,
    required this.details,
    this.image,
  });
  final String title, details;
  final Widget? image;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(title, style: _heading(17, color: _ink)),
        Text(details, style: _body(14)),
      ],
    );
    final thumbnail = image;
    if (thumbnail == null) return text;
    return Row(
      spacing: 14,
      children: [
        SizedBox(
          width: 104,
          height: 72,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: thumbnail,
          ),
        ),
        Expanded(child: text),
      ],
    );
  }
}

class _OrganizationThumbnail extends StatelessWidget {
  const _OrganizationThumbnail({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final cover = row['cover_image'] as String?;
    final logo = row['logo_image'] as String?;
    return Stack(
      fit: StackFit.expand,
      children: [
        OrganizationImage(
          reference: cover ?? logo,
          icon: Icons.groups_outlined,
        ),
        if (cover != null && logo != null)
          PositionedDirectional(
            end: 5,
            bottom: 5,
            child: SizedBox.square(
              dimension: 27,
              child: ClipOval(
                child: OrganizationImage(
                  reference: logo,
                  icon: Icons.groups_outlined,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AboutKaisa extends StatelessWidget {
  const _AboutKaisa();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 14,
    children: [
      Text(
        'KAISA is Cavite City’s civic portal. It brings local organizations, community events, and resident services together so Caviteños can find ways to participate.',
        style: _body(16),
      ),
      Text(
        'Visitors can browse published events and see which organizations residents rate and follow. A resident account lets you register for events, request organization membership, and use verification and event pass tools.',
        style: _body(16),
      ),
      Text(
        'Pamahalaang Lungsod ng Kabite • KAISA Civic Portal',
        style: _body(12),
      ),
    ],
  );
}

TextStyle _heading(double size, {Color color = _forest}) => TextStyle(
  fontFamily: 'Plus Jakarta Sans',
  fontSize: size,
  fontWeight: FontWeight.w800,
  height: 1.12,
  color: color,
);

TextStyle _body(
  double size, {
  Color color = _muted,
  FontWeight weight = FontWeight.w400,
}) => TextStyle(
  fontFamily: 'Inter',
  fontSize: size,
  fontWeight: weight,
  height: 1.45,
  color: color,
);
