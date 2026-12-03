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
    final brand = TextButton(onPressed: onHome, child: const KaisaAuthBrand());
    final links = Wrap(
      alignment: WrapAlignment.end,
      children: [
        for (final section in _Section.values)
          TextButton(
            onPressed: () => onSection(section),
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: _body(13, weight: FontWeight.w600),
            ),
            child: Text(section.label),
          ),
      ],
    );
    return KaisaAdaptiveContent(
      verticalPadding: desktop ? 10 : 4,
      child: desktop
          ? Row(
              children: [
                brand,
                Expanded(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: links,
                  ),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: brand,
                ),
                Align(alignment: AlignmentDirectional.centerEnd, child: links),
              ],
            ),
    );
  }
}

class _WelcomeHero extends StatelessWidget {
  const _WelcomeHero({
    required this.desktop,
    required this.minHeight,
    required this.photo,
  });

  final bool desktop;
  final double minHeight;
  final AuthBackdropPhoto photo;

  static const _shadow = [Shadow(color: Color(0xD9002115), blurRadius: 12)];

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: minHeight),
    child: Center(
      child: KaisaAdaptiveContent(
        verticalPadding: desktop ? 32 : 24,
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
                Container(width: 42, height: 4, color: _gold),
                const SizedBox(height: 20),
                Semantics(
                  header: true,
                  child: Text(
                    'Connect with your community.',
                    textAlign: desktop ? TextAlign.start : TextAlign.center,
                    style: _heading(
                      desktop ? 66 : 38,
                      color: Colors.white,
                    ).copyWith(shadows: _shadow),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Find local events, meet civic organizations, and take part in Cavite City.',
                  textAlign: desktop ? TextAlign.start : TextAlign.center,
                  style: _body(
                    desktop ? 19 : 16,
                    color: Colors.white,
                  ).copyWith(shadows: _shadow),
                ),
                const SizedBox(height: 23),
                Wrap(
                  alignment: desktop
                      ? WrapAlignment.start
                      : WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => context.go('/login'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: const Color(0x80002818),
                        minimumSize: const Size(0, 46),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 10,
                        ),
                        side: const BorderSide(color: Colors.white70),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('Login'),
                    ),
                    FilledButton(
                      onPressed: () => context.go('/signup'),
                      style: FilledButton.styleFrom(
                        backgroundColor: _gold,
                        foregroundColor: _forest,
                        minimumSize: const Size(0, 46),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 10,
                        ),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text('Create Account'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const ExcludeSemantics(
                  child: Text(
                    '\u1703\u1701\u1710',
                    style: TextStyle(
                      fontFamily: 'Noto Sans Tagalog',
                      color: _gold,
                      fontSize: 23,
                      letterSpacing: 2,
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  photo.credit,
                  style: _body(
                    11,
                    color: Colors.white,
                  ).copyWith(shadows: _shadow),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
