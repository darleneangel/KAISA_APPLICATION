import 'package:flutter/widgets.dart';
import 'official_announcements_page.dart';

/// Compatibility wrapper for existing routes. All UI and data logic live in
/// OfficialAnnouncementsPage.
class OperationsAnnouncementsPage extends StatelessWidget {
  const OperationsAnnouncementsPage({super.key, this.historyOnly = false});
  final bool historyOnly;

  @override
  Widget build(BuildContext context) =>
      OfficialAnnouncementsPage(historyOnly: historyOnly);
}
