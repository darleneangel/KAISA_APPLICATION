import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'features/lgu_admin/community_affairs/local_identity_review_page.dart';
import 'features/resident/verification/identity_verification_page.dart';
import 'features/resident/verification/local_identity_api.dart';
import 'features/resident/verification/local_identity_pages.dart';
import 'features/resident/verification/verification_status_page.dart';

const _reviewPath = '/lgu-admin/verification/applications';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (!localIdentityLabEnabled) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(child: Text('The local identity lab is disabled.')),
        ),
      ),
    );
    return;
  }

  final router = GoRouter(
    initialLocation: localSubmissionPath,
    routes: [
      ShellRoute(
        builder: (context, state, child) => Scaffold(
          body: child,
          bottomNavigationBar: NavigationBar(
            selectedIndex: state.uri.path == _reviewPath ? 1 : 0,
            onDestinationSelected: (index) =>
                context.go(index == 0 ? localSubmissionPath : _reviewPath),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.person_outline),
                label: 'Resident',
              ),
              NavigationDestination(
                icon: Icon(Icons.fact_check_outlined),
                label: 'Reviewer',
              ),
            ],
          ),
        ),
        routes: [
          GoRoute(
            path: localSubmissionPath,
            builder: (_, _) => const IdentityVerificationPage(),
          ),
          GoRoute(
            path: localStatusPath,
            builder: (_, _) => const VerificationStatusPage(),
          ),
          GoRoute(
            path: _reviewPath,
            builder: (_, _) => const LocalIdentityReviewPage(),
          ),
        ],
      ),
    ],
  );
  runApp(
    MaterialApp.router(
      title: 'KAISA Local Identity Screening',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00492C)),
        useMaterial3: true,
      ),
      routerConfig: router,
    ),
  );
}
