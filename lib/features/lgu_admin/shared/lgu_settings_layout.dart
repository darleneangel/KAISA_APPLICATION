import 'package:flutter/material.dart';

import '../../../core/theme/kaisa_responsive_layout.dart';
import '../../account/account_settings_page.dart';

class LguSettingsLayout extends StatelessWidget {
  const LguSettingsLayout({
    super.key,
    required this.general,
    required this.security,
    required this.notifications,
    this.maintenance,
  });

  final Widget general;
  final Widget security;
  final Widget notifications;
  final Widget? maintenance;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: maintenance == null ? 4 : 5,
    child: KaisaAdaptiveContent(
      maxWidth: 1000,
      verticalPadding: 22,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 16),
          TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'General'),
              const Tab(text: 'Account & Security'),
              const Tab(text: 'Notifications'),
              const Tab(text: 'Appearance'),
              if (maintenance != null) const Tab(text: 'Maintenance'),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: TabBarView(
              children: [
                for (final section in [
                  general,
                  security,
                  notifications,
                  const AccountAppearanceSettings(),
                  if (maintenance case final section?) section,
                ])
                  SingleChildScrollView(child: section),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
