import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:kaisa_application/features/auth/views/welcome_page.dart';

void main() {
  for (final size in [const Size(320, 520), const Size(1024, 720)]) {
    testWidgets(
      'welcome opens service guides and routes to login and signup at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final router = GoRouter(
          initialLocation: '/welcome',
          routes: [
            GoRoute(path: '/welcome', builder: (_, _) => const WelcomePage()),
            GoRoute(
              path: '/login',
              builder: (_, _) => const Text('Login route'),
            ),
            GoRoute(
              path: '/signup',
              builder: (_, _) => const Text('Signup route'),
            ),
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
        expect(find.byTooltip('Pause background photos'), findsNothing);

        if (desktop) {
          await tester.pump(const Duration(seconds: 7));
          await tester.pumpAndSettle();
          expect(photo('corregidor_2025.jpg'), findsOneWidget);
          expect(
            tester.getTopRight(find.text('About')).dx,
            greaterThan(size.width - 65),
          );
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

        await tester.tap(find.text('Services'));
        await tester.pumpAndSettle();
        final guide = find.text('Event discovery & RSVP');
        await tester.ensureVisible(guide);
        await tester.tap(guide);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.text('Sign in and open Events or the Civic Feed.'),
          findsOneWidget,
        );
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        expect(find.byType(TextFormField), findsNothing);
        final signUp = find.text('Create Account');
        await tester.ensureVisible(signUp);
        await tester.tap(signUp);
        await tester.pumpAndSettle();
        expect(find.text('Signup route'), findsOneWidget);

        router.go('/welcome');
        await tester.pumpAndSettle();
        final login = find.text('Login');
        await tester.ensureVisible(login);
        await tester.tap(login);
        await tester.pumpAndSettle();
        expect(find.text('Login route'), findsOneWidget);
      },
    );
  }
}
