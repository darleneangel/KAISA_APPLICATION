import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../events/kaisa_events_repository.dart';

const _charter =
    'https://cavitecity.gov.ph/index.php/service-2/citizen-s-charter-new-website';
const _directory =
    'https://www.cavitecity.gov.ph/index.php/about-lgu-new-website/directory-new-website';

Future<void> _openCityPage(BuildContext context, String url) async {
  try {
    if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      return;
    }
  } catch (_) {
    // A missing or blocked browser is reported on the current page.
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Could not open the Cavite City website.')),
    );
  }
}

Future<void> openResidentDigitalId(
  BuildContext context, {
  String? eventId,
}) async {
  try {
    final verified = await KaisaEventsRepository.instance.isTier2();
    if (!context.mounted) return;
    if (!verified) {
      await context.push<void>('/resident/verification-status');
      return;
    }
    await context.push<void>(
      Uri(
        path: '/resident/my-qr',
        queryParameters: {
          'from': 'home',
          if (eventId != null) 'event': eventId,
        },
      ).toString(),
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not check QR pass access. Please try again.'),
        ),
      );
    }
  }
}

typedef ResidentCivicService = ({
  IconData icon,
  String title,
  String detail,
  VoidCallback open,
});

List<ResidentCivicService> residentCivicServices(BuildContext context) => [
  (
    icon: Icons.description_outlined,
    title: 'Request Barangay Clearance',
    detail: 'Find the office for clearance and residency requests',
    open: () => _openCityPage(context, _charter),
  ),
  (
    icon: Icons.report_problem_outlined,
    title: 'Report a Community Issue',
    detail: 'Contact the appropriate Cavite City office',
    open: () => _openCityPage(context, _directory),
  ),
  (
    icon: Icons.workspace_premium_outlined,
    title: 'My Certificates',
    detail: 'View and download your issued e-certificates',
    open: () => context.push('/resident/profile?tab=certificates'),
  ),
  (
    icon: Icons.groups_outlined,
    title: 'Organization Directory',
    detail: 'Explore Cavite City civic organizations',
    open: () => context.push('/resident/organizations'),
  ),
];
