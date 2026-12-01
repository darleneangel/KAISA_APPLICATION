import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kaisa_application/features/auth/views/welcome_page.dart';

void main() {
  for (final size in [const Size(320, 520), const Size(1024, 720)]) {
    testWidgets('welcome shows branding and opens both routes at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final router = GoRouter(
        initialLocation: '/welcome',
        routes: [
          GoRoute(path: '/welcome', builder: (_, _) => const WelcomePage()),
          GoRoute(
            path: '/signup',
            builder: (_, _) => const Text('Sign-up route'),
          ),
          GoRoute(path: '/login', builder: (_, _) => const Text('Login route')),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.text('KAISA'), findsOneWidget);
      expect(find.text('\u1703\u1701\u1710'), findsOneWidget);
      final desktop = size.width >= 1024;
      Finder photo(String filename) => find.byWidgetPredicate((widget) {
        return widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName.endsWith(filename);
      });
      final firstPhoto = photo('unlad_pier.jpg');
      expect(firstPhoto, findsOneWidget);
      expect(tester.getSize(firstPhoto), size);
      expect(tester.takeException(), isNull);
      final navbarBlur = find.byType(BackdropFilter);
      expect(tester.widget<BackdropFilter>(navbarBlur).enabled, isFalse);

      if (desktop) {
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
        expect(photo('corregidor_2025.jpg'), findsOneWidget);
        await tester.tap(find.byTooltip('Pause background photos'));
        await tester.pump(const Duration(seconds: 7));
        expect(photo('corregidor_2025.jpg'), findsOneWidget);
      }

      for (final (link, title) in [
        ('Services', 'What KAISA offers'),
        ('Events', 'Upcoming events'),
        ('Organizations', 'Popular organizations'),
        ('About', 'About KAISA'),
      ]) {
        final shortcut = find.text(link).first;
        await tester.tap(shortcut);
        await tester.pumpAndSettle();
        expect(find.text(title).hitTestable(), findsOneWidget);
        expect(tester.widget<BackdropFilter>(navbarBlur).enabled, isTrue);
      }

      final signUp = find.text('Get Started');
      await tester.ensureVisible(signUp);
      await tester.tap(signUp);
      await tester.pumpAndSettle();
      expect(find.text('Sign-up route'), findsOneWidget);

      router.go('/welcome');
      await tester.pumpAndSettle();
      final login = find.text('Log in').last;
      await tester.ensureVisible(login);
      await tester.tap(login);
      await tester.pumpAndSettle();
      expect(find.text('Login route'), findsOneWidget);
    });
  }
}
