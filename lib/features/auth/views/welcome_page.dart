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
import '../widgets/kaisa_auth_brand.dart';

part 'welcome_web.part.dart';
part 'welcome_sections.part.dart';

const _forest = Color(0xFF00492C);
const _ink = Color(0xFF151C27);
const _muted = Color(0xFF66736C);
const _line = Color(0xFFD3DAEA);
const _gold = Color(0xFFFDBC19);
const _paper = Color(0xFFF9F9FF);
const _surfaceLow = Color(0xFFF0F3FF);
const _mint = Color(0xFFDCFCE7);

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
    if (_reduceMotion) return;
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
                                  minHeight: viewport.maxHeight,
                                  photo: photo,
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
                                                child: _AboutKaisa(
                                                  metrics:
                                                      snapshot.data?.metrics,
                                                ),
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
    required this.metrics,
  });

  final List<Map<String, dynamic>> events, topRated, mostFollowed;
  final Map<String, dynamic>? metrics;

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
      metrics: payload['metrics'] as Map<String, dynamic>?,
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
        Semantics(
          header: true,
          child: Text(
            title,
            style: _heading(MediaQuery.sizeOf(context).width < 600 ? 33 : 36),
          ),
        ),
        const SizedBox(height: 18),
        child,
      ],
    ),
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

TextStyle _heading(double size, {Color color = _forest}) => TextStyle(
  fontFamily: 'Plus Jakarta Sans',
  fontSize: size,
  fontWeight: FontWeight.w700,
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
