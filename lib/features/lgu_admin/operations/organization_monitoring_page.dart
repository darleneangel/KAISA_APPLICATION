import 'package:flutter/material.dart';

import 'operations_dashboard_page.dart';

class OrganizationMonitoringPage extends StatelessWidget {
  const OrganizationMonitoringPage({super.key, this.load});

  final OperationsDashboardLoader? load;

  @override
  Widget build(BuildContext context) =>
      LguAdminDashboardPage(organizationMonitoring: true, load: load);
}
