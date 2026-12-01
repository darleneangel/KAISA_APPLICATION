part of 'welcome_page.dart';

class _WelcomeHeader extends StatelessWidget {
  const _WelcomeHeader({
    required this.desktop,
    required this.onHome,
    required this.onSection,
  });

  final bool desktop;
  final VoidCallback onHome;
  final ValueChanged<_Section> onSection;

  @override
  Widget build(BuildContext context) {
    final links = Wrap(
      alignment: WrapAlignment.center,
      children: [
        for (final section in _Section.values)
          TextButton(
            onPressed: () => onSection(section),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              textStyle: _body(13, weight: FontWeight.w600),
            ),
            child: Text(section.label),
          ),
      ],
    );
    return KaisaAdaptiveContent(
      verticalPadding: desktop ? 10 : 3,
      child: desktop
          ? Row(
              spacing: 16,
              children: [
                TextButton(
                  onPressed: onHome,
                  child: Row(
                    spacing: 9,
                    children: [
                      const _WelcomeMark(size: 36),
                      Text('KAISA', style: _heading(21, color: Colors.white)),
                    ],
                  ),
                ),
                Expanded(child: links),
                TextButton(
                  onPressed: () => context.go('/login'),
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  child: const Text('Log in'),
                ),
                TextButton(
                  onPressed: () => context.go('/signup'),
                  style: TextButton.styleFrom(foregroundColor: _gold),
                  child: const Text('Create Account'),
                ),
              ],
            )
          : links,
    );
  }
}

class _WelcomeHero extends StatelessWidget {
  const _WelcomeHero({
    required this.desktop,
    required this.minHeight,
    required this.photo,
    required this.paused,
    required this.onTogglePhotos,
  });

  final bool desktop, paused;
  final double minHeight;
  final AuthBackdropPhoto photo;
  final VoidCallback? onTogglePhotos;

  static const _shadow = [Shadow(color: Color(0xD9002115), blurRadius: 12)];

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: minHeight),
    child: Center(
      child: KaisaAdaptiveContent(
        verticalPadding: 20,
        child: Align(
          alignment: desktop
              ? AlignmentDirectional.centerStart
              : Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 650),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: desktop
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.center,
              children: [
                if (!desktop) ...[
                  const _WelcomeMark(size: 86),
                  const SizedBox(height: 12),
                  Text(
                    'KAISA',
                    style: _heading(
                      35,
                      color: Colors.white,
                    ).copyWith(shadows: _shadow),
                  ),
                ] else
                  Text(
                    'Welcome to KAISA',
                    style: _body(
                      16,
                      color: Colors.white,
                      weight: FontWeight.w600,
                    ).copyWith(shadows: _shadow),
                  ),
                const ExcludeSemantics(
                  child: Text(
                    'ᜃᜁᜐ',
                    style: TextStyle(
                      fontFamily: 'Noto Sans Tagalog',
                      color: _gold,
                      fontSize: 23,
                      letterSpacing: 2,
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                Semantics(
                  header: true,
                  child: Text(
                    'Connect with your community',
                    textAlign: desktop ? TextAlign.start : TextAlign.center,
                    style: _heading(
                      desktop ? 54 : 33,
                      color: Colors.white,
                    ).copyWith(shadows: _shadow),
                  ),
                ),
                const SizedBox(height: 13),
                Text(
                  'Discover organizations, events, and civic services in Cavite City.',
                  textAlign: desktop ? TextAlign.start : TextAlign.center,
                  style: _body(
                    desktop ? 17 : 15,
                    color: Colors.white,
                  ).copyWith(shadows: _shadow),
                ),
                const SizedBox(height: 23),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: desktop
                      ? WrapAlignment.start
                      : WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: () => context.go('/signup'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _gold,
                        foregroundColor: const Color(0xFF002818),
                        minimumSize: const Size(0, 46),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.arrow_forward, size: 18),
                      label: const Text('Get Started'),
                    ),
                    OutlinedButton(
                      onPressed: () => context.go('/login'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 46),
                        side: const BorderSide(color: Colors.white70),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('Log in'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: desktop
                      ? WrapAlignment.start
                      : WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      photo.credit,
                      style: _body(
                        11,
                        color: Colors.white,
                      ).copyWith(shadows: _shadow),
                    ),
                    if (onTogglePhotos != null)
                      IconButton(
                        tooltip: paused
                            ? 'Resume background photos'
                            : 'Pause background photos',
                        color: Colors.white,
                        iconSize: 17,
                        onPressed: onTogglePhotos,
                        icon: Icon(
                          paused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _WelcomeMark extends StatelessWidget {
  const _WelcomeMark({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Image.asset(
      'assets/images/kaisa_logo.png',
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    ),
  );
}
