import 'package:flutter/widgets.dart' show SizedBox;
import 'dart:async';
import '../../features/account/account_settings_page.dart';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../features/lgu_admin/shared/lgu_admin_session_guard.dart';

import '../../features/lgu_admin/operations/operations_dashboard_page.dart';
import '../../features/lgu_admin/operations/operations_reports_page.dart';
import '../../features/lgu_admin/operations/operations_audit_logs_page.dart';
import '../../features/lgu_admin/operations/operations_settings_page.dart';
import '../../features/lgu_admin/operations/organization_monitoring_page.dart';
import '../../features/lgu_admin/operations/event_management_page.dart';
import '../../features/lgu_admin/operations/participation_monitoring_page.dart';
import '../../features/lgu_admin/operations/official_announcements_page.dart';

import '../../features/lgu_admin/systems/systems_settings_page.dart';
import '../../features/lgu_admin/systems/system_health_page.dart';
import '../../features/lgu_admin/systems/account_management_page.dart';
import '../../features/lgu_admin/systems/lgu_admin_assignments_page.dart';
import '../../features/lgu_admin/systems/roles_permissions_page.dart';
import '../../features/lgu_admin/systems/security_logs_page.dart';
import '../../features/lgu_admin/systems/security_management_page.dart';

import '../../features/lgu_admin/community_affairs/community_dashboard_page.dart';
import '../../features/lgu_admin/community_affairs/live_verification_records_page.dart';
import '../../features/lgu_admin/community_affairs/community_reports_page.dart';
import '../../features/lgu_admin/community_affairs/community_settings_page.dart';
import '../../features/lgu_admin/community_affairs/community_audit_logs_page.dart';
import '../../features/lgu_admin/community_affairs/resident_directory_page.dart';
import '../../features/lgu_admin/community_affairs/admin_assignments_page.dart'
    show CommunityAdminAssignmentsPage;
import '../../features/lgu_admin/community_affairs/organization_registry_page.dart'
    show CommunityOrganizationRegistryPage;

import '../../features/resident/widgets/kaisa_responsive_shell.dart';
import '../../features/lgu_admin/shared/lgu_admin_shell.dart';
import '../services/social_otp_service.dart';
import '../../features/resident/about/about_kaisa_page.dart';
import '../../features/organization_admin/dashboard/organization_admin_dashboard_page.dart';
import '../../features/organization_admin/reports/kaisa_org_reports_page.dart';
import '../../features/organization_admin/attendance/kaisa_attendance_scanner_page.dart';
import '../../features/organization_admin/widgets/kaisa_org_admin_shell.dart'
    show KaisaOrgAdminShell;
import '../../features/organization_admin/shell/organization_admin_shell.dart'
    show OrganizationModulePlaceholder;
import '../../features/organization_admin/invitations/kaisa_org_admin_gate.dart';
import '../../features/organization_admin/invitations/kaisa_invite_staff_page.dart';
import '../../features/organization_admin/invitations/kaisa_officer_workspace_page.dart';
import '../../shared/organization/kaisa_my_staff_invitations_page.dart';
import '../../shared/organization/kaisa_organization_access.dart';
import '../../features/organization_admin/certificates/ecertificate_studio_page.dart';
import '../../features/organization_admin/audit/kaisa_org_audit_page.dart';
import '../../features/organization_admin/profile/kaisa_org_profile_page.dart';
import '../../features/organization_admin/events/kaisa_org_events_management_page.dart';
import '../../features/organization_admin/members/organization_members_page.dart';

import '../../features/auth/views/welcome_page.dart';
import '../../features/auth/views/login_page.dart';
import '../services/kaisa_resident_profile_gate.dart';
import '../../features/auth/views/signup_page.dart';
import '../../features/auth/views/forgot_password_page.dart';
import '../../features/auth/views/profile_setup_page.dart';
import '../../features/auth/views/verification_page.dart';
import '../../features/resident/home/resident_home_page.dart';

import '../../features/resident/organizations/organizations_page.dart';
import '../../features/resident/organizations/organization_details_page.dart';
import '../../features/resident/organizations/my_organizations_page.dart';
import '../../features/resident/events/events_page.dart';
import '../../features/resident/events/event_details_page.dart';
import '../../features/resident/events/my_events_page.dart';
import '../../features/resident/profile/profile_page.dart';
import '../../features/resident/verification/identity_verification_page.dart';
import '../../features/resident/verification/local_identity_api.dart';
import '../../features/resident/verification/integrated_identity_api.dart';
import '../../features/lgu_admin/community_affairs/integrated_identity_review_page.dart';
import '../../features/lgu_admin/community_affairs/local_identity_review_page.dart';
import '../../features/resident/verification/verification_status_page.dart';
import '../../features/resident/notifications/notifications_page.dart';
import '../../features/resident/messaging/messages_page.dart';
import '../../features/resident/my-qr/kaisa_my_qr_page.dart';
import '../../features/resident/profile/resident_user_profile_page.dart';
import '../../features/resident/feed/feed_page.dart';

import '../../features/auth/views/reset_password_page.dart';

final _authRefresh = _AuthRouterRefresh();

class _AuthRouterRefresh extends ChangeNotifier {
  late final StreamSubscription<AuthState> _subscription;

  _AuthRouterRefresh() {
    _subscription = Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

String? getLguRole(User user) {
  if (user.appMetadata['is_super_admin'] != true) return null;
  final role = user.appMetadata['kaisa_lgu_role'];

  if (role == 'lgu_it_admin' ||
      role == 'lgu_verification_admin' ||
      role == 'lgu_operations_admin') {
    return role as String;
  }

  return null;
}

String getHomeRoute(User user) {
  final role = getLguRole(user);

  if (role == 'lgu_verification_admin') {
    return '/lgu-admin/verification/dashboard';
  }

  if (role == 'lgu_it_admin' || role == 'lgu_operations_admin') {
    return '/lgu-admin/dashboard';
  }

  return '/resident/home';
}

Uri? _residentLink(Uri? uri) {
  if (uri == null || uri.hasAuthority || uri.hasScheme) return null;
  if (uri.path == '/resident/settings' ||
      uri.path == '/resident/organizations') {
    return Uri(path: uri.path);
  }
  if (uri.path == '/resident/profile' &&
      uri.queryParameters['tab'] == 'certificates') {
    return Uri(path: uri.path, queryParameters: {'tab': 'certificates'});
  }
  if (uri.path == KaisaStaffInvitationLink.path) {
    final id = KaisaStaffInvitationLink.invitationId(uri);
    return id == null
        ? null
        : Uri(path: uri.path, queryParameters: {'invitation': id});
  }
  final key = switch (uri.path) {
    '/resident/event-details' => 'event',
    '/resident/organization-details' => 'organization',
    _ => null,
  };
  final id = key == null ? null : uri.queryParameters[key];
  if (id != null && RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)) {
    return Uri(path: uri.path, queryParameters: {key!: id});
  }
  return null;
}

final appRouter = GoRouter(
  initialLocation: '/welcome',
  refreshListenable: _authRefresh,
  redirect: (context, state) async {
    final user = Supabase.instance.client.auth.currentUser;
    final path = state.matchedLocation;

    if (user == null) {
      if (_residentLink(state.uri) != null) {
        return Uri(
          path: '/login',
          queryParameters: {'next': state.uri.toString()},
        ).toString();
      }
      if (path.startsWith('/resident/') ||
          path.startsWith('/lgu-admin/') ||
          path == '/lgu-admin-preview' ||
          path.startsWith('/organization-admin/') ||
          path.startsWith('/organization_admin/') ||
          path == '/profile-setup') {
        return '/login';
      }
      return null;
    }

    // Only a backend-verified record can satisfy this gate.
    // Apply equivalent RLS policies to every sensitive resident table.
    if (SocialOtpService.instance.isSocial(user)) {
      try {
        final verified = await SocialOtpService.instance.hasCompleted(user);
        if (!verified &&
            (path != '/verification' ||
                state.uri.queryParameters['mode'] != 'social')) {
          return '/verification?mode=social';
        }
        if (verified &&
            path == '/verification' &&
            state.uri.queryParameters['mode'] == 'social') {
          return '/profile-setup';
        }
      } catch (error) {
        debugPrint('KAISA social OTP status unavailable: $error');
        // Fail closed: never grant access because the database lookup failed.
        if (path != '/verification' ||
            state.uri.queryParameters['mode'] != 'social') {
          return '/verification?mode=social';
        }
      }
    }

    if (user.appMetadata['is_super_admin'] != true &&
        const {'/login', '/welcome', '/resident/home', '/'}.contains(path)) {
      final explicit = path == '/login'
          ? _residentLink(Uri.tryParse(state.uri.queryParameters['next'] ?? ''))
          : null;
      final next =
          explicit ??
          await KaisaStaffInvitationLink.pendingSignInDestination().onError(
            (_, _) => null,
          );
      if (next != null) {
        try {
          final destination = await KaisaResidentProfileGate.destinationFor(
            user,
          );
          if (destination == '/resident/home' &&
              next.path == KaisaStaffInvitationLink.path) {
            await KaisaStaffInvitationLink.rememberForSignIn(
              null,
            ).catchError((_) {});
          }
          return destination == '/resident/home'
              ? next.toString()
              : destination;
        } catch (_) {
          return '/profile-setup';
        }
      }
    }
    if (path == '/login' || path == '/signup' || path == '/welcome') {
      return getHomeRoute(user);
    }

    if (path == '/lgu-admin-preview') {
      return getHomeRoute(user);
    }

    // Require a recognized LGU role for every LGU route.
    if (path.startsWith('/lgu-admin/')) {
      final role = getLguRole(user);

      if (role == null) {
        return '/resident/home';
      }

      if (path == '/lgu-admin/account-settings' ||
          path == '/lgu-admin/settings') {
        return null;
      }

      if (role == 'lgu_verification_admin') {
        if (!path.startsWith('/lgu-admin/verification/')) {
          return '/lgu-admin/verification/dashboard';
        }
      } else if (role == 'lgu_it_admin') {
        if (path != '/lgu-admin/dashboard' &&
            !path.startsWith('/lgu-admin/it/')) {
          return '/lgu-admin/dashboard';
        }
      } else if (role == 'lgu_operations_admin') {
        const operationsRoutes = {
          '/lgu-admin/dashboard',
          '/lgu-admin/organizations',
          '/lgu-admin/assignments',
          '/lgu-admin/events',
          '/lgu-admin/reports',
          '/lgu-admin/audit-logs',
          '/lgu-admin/operations/organization-monitoring',
          '/lgu-admin/operations/moderation',
          '/lgu-admin/operations/participation',
          '/lgu-admin/operations/announcements',
          '/lgu-admin/settings',
        };

        if (!operationsRoutes.contains(path)) {
          return '/lgu-admin/dashboard';
        }
      }
    }

    return null;
  },
  routes: [
    GoRoute(path: '/welcome', builder: (context, state) => const WelcomePage()),
    GoRoute(
      path: '/login',
      builder: (context, state) => LoginPage(
        residentDestination: _residentLink(
          Uri.tryParse(state.uri.queryParameters['next'] ?? ''),
        )?.toString(),
      ),
    ),
    GoRoute(path: '/signup', builder: (context, state) => const SignUpPage()),
    GoRoute(
      path: '/forgot-password',
      builder: (context, state) => const ForgotPasswordPage(),
    ),
    GoRoute(
      path: '/profile-setup',
      builder: (context, state) => const ProfileSetupPage(),
    ),
    GoRoute(
      path: '/verification',
      builder: (context, state) => const VerificationPage(),
    ),
    GoRoute(
      path: '/reset-password',
      builder: (context, state) =>
          ResetPasswordPage(email: state.uri.queryParameters['email'] ?? ''),
    ),

    ShellRoute(
      builder: (context, state, child) => KaisaResponsiveShell(child: child),
      routes: [
        GoRoute(
          path: '/resident/home',
          builder: (context, state) => const ResidentHomePage(),
        ),
        GoRoute(
          path: '/resident/organizations',
          builder: (context, state) => OrganizationsPage(
            initialSearch: state.uri.queryParameters['q'] ?? '',
          ),
        ),
        GoRoute(
          path: '/resident/organization-details',
          builder: (context, state) {
            final data = state.extra is Map<String, dynamic>
                ? state.extra! as Map<String, dynamic>
                : <String, dynamic>{};
            return OrganizationDetailsPage(
              organizationId:
                  data['organization_id'] as String? ??
                  state.uri.queryParameters['organization'],
              name: data['name'] as String? ?? 'Organization',
              category: data['category'] as String? ?? '',
              description: data['description'] as String? ?? '',
              members: data['members'] as int? ?? 0,
            );
          },
        ),
        GoRoute(
          path: '/resident/my-organizations',
          builder: (context, state) => const MyOrganizationsPage(),
        ),
        GoRoute(
          path: '/resident/feed',
          builder: (context, state) => const FeedPage(),
        ),
        GoRoute(
          path: '/resident/events',
          builder: (context, state) => const EventsPage(),
        ),
        GoRoute(
          path: '/resident/user/:userId',
          builder: (context, state) {
            final info = state.extra is Map ? state.extra as Map : const {};

            return ResidentUserProfilePage(
              userId: state.pathParameters['userId']!,
              initialName: info['name']?.toString(),
              initialAvatarPath: info['avatar_path']?.toString(),
            );
          },
        ),
        GoRoute(
          path: '/resident/event-details',
          builder: (context, state) {
            final data = state.extra is Map<String, dynamic>
                ? state.extra! as Map<String, dynamic>
                : <String, dynamic>{};
            return EventDetailsPage(
              eventId:
                  data['event_id'] as String? ??
                  state.uri.queryParameters['event'],
              title: data['title'] as String? ?? '',
              organization: data['organization'] as String? ?? '',
              category: data['category'] as String? ?? '',
              description: data['description'] as String? ?? '',
              date: data['date'] as String? ?? '',
              time: data['time'] as String? ?? '',
              location: data['location'] as String? ?? '',
              participants: data['participants'] as int? ?? 0,
              capacity: data['capacity'] as int? ?? 0,
            );
          },
        ),
        GoRoute(
          path: '/resident/my-events',
          builder: (context, state) => const MyEventsPage(),
        ),
        GoRoute(
          path: '/resident/settings',
          builder: (_, _) =>
              const AccountSettingsPage(residentNotifications: true),
        ),
        GoRoute(
          path: '/resident/profile',
          builder: (context, state) => ProfilePage(
            key: ValueKey(state.uri.queryParameters['tab']),
            showCertificates:
                state.uri.queryParameters['tab'] == 'certificates',
          ),
        ),
        GoRoute(
          path: '/resident/identity-verification',
          builder: (context, state) => const IdentityVerificationPage(),
        ),
        GoRoute(
          path: '/resident/verification-status',
          builder: (context, state) => const VerificationStatusPage(),
        ),
        GoRoute(
          path: '/resident/messaging',
          builder: (context, state) => const MessagesPage(),
        ),
        GoRoute(
          path: '/resident/my-qr',
          builder: (context, state) => KaisaMyQrPage(
            key: ValueKey(state.uri),
            initialEventId: state.uri.queryParameters['event'],
            fromHome: state.uri.queryParameters['from'] == 'home',
          ),
        ),
        GoRoute(
          path: KaisaStaffInvitationLink.path,
          builder: (context, state) => KaisaMyStaffInvitationsPage(
            invitationId: KaisaStaffInvitationLink.invitationId(state.uri),
          ),
        ),
        GoRoute(
          path: '/resident/notifications',
          builder: (context, state) => const NotificationsPage(),
        ),
        GoRoute(
          path: '/resident/about',
          builder: (context, state) => const AboutKaisaPage(),
        ),
      ],
    ),

    // LGU routes require server-assigned metadata; backend authorization
    // must independently enforce all sensitive operations.

    // =========================================
    // LGU ADMIN WORKSPACE
    // =========================================
    ShellRoute(
      builder: (context, state, child) =>
          LguAdminSessionGuard(child: LguAdminShell(child: child)),
      routes: [
        // 1. LGU Dashboard
        GoRoute(
          path: '/lgu-admin/dashboard',
          builder: (context, state) => const LguAdminDashboardPage(),
        ),

        GoRoute(
          path: '/lgu-admin/it/accounts',
          builder: (context, state) => AccountManagementPage(
            initialStatus: state.uri.queryParameters['status'],
          ),
        ),

        GoRoute(
          path: '/lgu-admin/it/admin-assignments',
          builder: (context, state) => const LguAdminAssignmentsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/it/roles',
          builder: (context, state) => const RolesPermissionsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/it/security-logs',
          builder: (context, state) => const SecurityLogsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/it/system-health',
          builder: (context, state) => const SystemHealthPage(),
        ),

        GoRoute(
          path: '/lgu-admin/it/system-settings',
          builder: (context, state) => SystemSettingsPage(
            key: ValueKey(Supabase.instance.client.auth.currentUser?.id),
            unified: true,
          ),
        ),

        // Community Affairs workspace
        GoRoute(
          path: '/lgu-admin/verification/dashboard',
          builder: (context, state) => const VerificationDashboardPage(),
        ),

        GoRoute(
          path: '/lgu-admin/verification/applications',
          builder: (context, state) => localIdentityLabEnabled
              ? const LocalIdentityReviewPage()
              : integratedIdentityEnabled
              ? const IntegratedIdentityReviewPage()
              : const LiveVerificationRecordsPage(pending: true),
        ),

        GoRoute(
          path: '/lgu-admin/verification/review/:applicationId',
          builder: (context, state) {
            final applicationId = state.pathParameters['applicationId'] ?? '';

            return LiveVerificationRecordsPage(
              pending: true,
              requestId: applicationId,
            );
          },
        ),

        GoRoute(
          path: '/lgu-admin/verification/history',
          builder: (context, state) => const LiveVerificationRecordsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/verification/audit-logs',
          builder: (context, state) => const VerificationAuditLogsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/verification/reports',
          builder: (context, state) => const VerificationReportsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/verification/settings',
          redirect: (_, _) => '/lgu-admin/settings',
        ),

        GoRoute(
          path: '/lgu-admin/verification/residents',
          builder: (context, state) => const ResidentDirectoryPage(),
        ),

        GoRoute(
          path: '/lgu-admin/verification/organizations',
          builder: (context, state) =>
              const CommunityOrganizationRegistryPage(),
        ),

        GoRoute(
          path: '/lgu-admin/verification/assignments',
          builder: (context, state) => const CommunityAdminAssignmentsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/operations/organization-monitoring',
          builder: (context, state) => const OrganizationMonitoringPage(),
        ),

        GoRoute(
          path: '/lgu-admin/operations/moderation',
          builder: (context, state) => const EventManagementPage(initialTab: 1),
        ),

        GoRoute(
          path: '/lgu-admin/operations/participation',
          builder: (context, state) => const ParticipationMonitoringPage(),
        ),

        GoRoute(
          path: '/lgu-admin/operations/announcements',
          builder: (context, state) => const OfficialAnnouncementsPage(),
        ),

        GoRoute(
          path: '/lgu-admin/it/security',
          builder: (context, state) => const SecurityManagementPage(),
        ),

        // Retired Operations URLs: preserve old bookmarks without exposing
        // registry or assignment management to Operations administrators.
        GoRoute(
          path: '/lgu-admin/organizations',
          redirect: (_, _) => '/lgu-admin/operations/organization-monitoring',
        ),
        GoRoute(
          path: '/lgu-admin/assignments',
          redirect: (_, _) => '/lgu-admin/dashboard',
        ),

        // 4. Event Management
        GoRoute(
          path: '/lgu-admin/events',
          builder: (context, state) => const EventManagementPage(),
        ),

        // 5. LGU Reports
        GoRoute(
          path: '/lgu-admin/reports',
          builder: (context, state) => const LguReportsPage(),
        ),

        // 6. Audit Logs
        GoRoute(
          path: '/lgu-admin/audit-logs',
          builder: (context, state) => const LguAuditLogsPage(),
        ),

        // 7. LGU Settings
        GoRoute(
          path: '/lgu-admin/account-settings',
          redirect: (_, _) => '/lgu-admin/settings',
        ),
        GoRoute(
          path: '/lgu-admin/settings',
          builder: (context, state) {
            final user = Supabase.instance.client.auth.currentUser;
            return switch (user == null ? null : getLguRole(user)) {
              'lgu_operations_admin' => LguSettingsPage(
                key: ValueKey(user!.id),
                unified: true,
              ),
              'lgu_verification_admin' => VerificationSettingsPage(
                key: ValueKey(user!.id),
                unified: true,
              ),
              'lgu_it_admin' => SystemSettingsPage(
                key: ValueKey(user!.id),
                unified: true,
              ),
              _ => const SizedBox.shrink(),
            };
          },
        ),
      ],
    ),

    // Legacy links: redirect to canonical, protected Organization Admin routes.
    // Query parameters (including organizationId) are preserved.
    GoRoute(
      path: '/organization_admin/announcements',
      redirect: (context, state) => Uri(
        path: '/organization-admin/announcements',
        queryParameters: state.uri.queryParameters,
      ).toString(),
    ),
    GoRoute(
      path: '/organization_admin/attendance',
      redirect: (context, state) => Uri(
        path: '/organization-admin/attendance',
        queryParameters: state.uri.queryParameters,
      ).toString(),
    ),

    GoRoute(
      path: '/organization_admin/dashboard',
      redirect: (context, state) => Uri(
        path: '/organization-admin/dashboard',
        queryParameters: state.uri.queryParameters,
      ).toString(),
    ),
    // Organization Admin workspace uses its own shell and access guard.
    // The guard checks authorization for the selected organizationId.
    ShellRoute(
      builder: (context, state, child) {
        final path = state.uri.path;
        final studio =
            path == '/organization-admin/ecertificate-studio' ||
            path == '/organization-admin/certificates';
        return KaisaOrgAdminGate(
          uri: state.uri,
          child: studio ? child : KaisaOrgAdminShell(child: child),
        );
      },
      routes: [
        GoRoute(
          path: '/organization-admin/members',
          builder: (context, state) => OrganizationMembersPage(
            organizationId: state.uri.queryParameters['organizationId'] ?? '',
          ),
        ),
        GoRoute(
          path: KaisaOrgStaffRoutes.officer,
          builder: (_, _) => const KaisaOfficerWorkspacePage(),
        ),
        GoRoute(
          path: '/organization-admin/reports',
          builder: (context, state) => const KaisaOrgReportsPage(),
        ),
        GoRoute(
          path: '/organization-admin/dashboard',
          builder: (context, state) => const KaisaOrgAdminDashboardPage(),
        ),
        GoRoute(
          path: '/organization-admin/attendance',
          builder: (context, state) => KaisaAttendanceScannerPage(
            initialEventId: state.uri.queryParameters['eventId'],
          ),
        ),
        // Preserve existing E-Certificate Studio URL used by your project.
        GoRoute(
          path: '/organization-admin/ecertificate-studio',
          builder: (context, state) => ECertificateStudioPage(
            organizationId: state.uri.queryParameters['organizationId'],
          ),
        ),
        // Also support the shorter path used by earlier sidebar packages.
        GoRoute(
          path: '/organization-admin/certificates',
          builder: (context, state) => ECertificateStudioPage(
            organizationId: state.uri.queryParameters['organizationId'],
          ),
        ),
        // Staff invitations: both menu URLs share the same protected page.
        GoRoute(
          path: '/organization-admin/invitations',
          builder: (context, state) => KaisaInviteStaffPage(
            organizationId: state.uri.queryParameters['organizationId'] ?? '',
          ),
        ),
        GoRoute(
          path: '/organization-admin/events',
          builder: (context, state) => const KaisaOrgEventsManagementPage(),
        ),
        GoRoute(
          path: '/organization-admin/invitations/staff',
          redirect: (context, state) => Uri(
            path: '/organization-admin/invitations',
            queryParameters: state.uri.queryParameters,
          ).toString(),
        ),
        // Legacy certificate navigation path.
        GoRoute(
          path: '/organization-admin/certificates/ecertificate_studio_page',
          redirect: (context, state) => Uri(
            path: '/organization-admin/certificates',
            queryParameters: state.uri.queryParameters,
          ).toString(),
        ),
        // Retired organization announcement links open Events Management.
        GoRoute(
          path: '/organization-admin/announcements',
          redirect: (_, state) =>
              state.uri.replace(path: '/organization-admin/events').toString(),
        ),
        GoRoute(
          path: '/organization-admin/settings',
          redirect: (_, state) =>
              state.uri.replace(path: '/organization-admin/profile').toString(),
        ),
        GoRoute(
          path: '/organization-admin/account-settings',
          builder: (_, _) => const AccountSettingsPage(),
        ),
        GoRoute(
          path: '/organization-admin/profile',
          builder: (context, state) => const KaisaOrgProfilePage(),
        ),
        GoRoute(
          path: '/organization-admin/audit-logs',
          builder: (context, state) => const KaisaOrgAuditPage(),
        ),
        GoRoute(
          path: '/organization-admin/workspace-settings',
          builder: (context, state) => const OrganizationModulePlaceholder(
            title: 'Settings',
            description:
                'Organization workspace preferences will be implemented separately from the public organization profile.',
          ),
        ),
      ],
    ),
  ],
);
