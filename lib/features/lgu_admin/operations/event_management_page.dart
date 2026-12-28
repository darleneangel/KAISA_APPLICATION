import 'package:flutter/material.dart';
import 'event_monitoring_page.dart';
import 'event_moderation_page.dart';
import 'event_moderation_history.dart';
import 'event_decisions_page.dart';

class EventManagementPage extends StatelessWidget {
  final int initialTab;
  const EventManagementPage({super.key, this.initialTab = 0});
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 4,
    initialIndex: initialTab,
    child: Material(
      color: const Color(0xfff9f9ff),
      child: Column(
        children: [
          Container(
            color: const Color(0xfff9f9ff),
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'KAISA / COMMUNITY OPERATIONS',
                  style: TextStyle(
                    color: Color(0xff00492c),
                    fontSize: 11,
                    letterSpacing: 1.2,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Event Monitoring',
                  style: TextStyle(
                    color: Color(0xff151c27),
                    fontFamily: 'Outfit',
                  fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'Monitor events, review concerns and track administrative decisions.',
                  style: TextStyle(color: Color(0xff404942)),
                ),
              ],
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: const TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: Color(0xff00492c),
              indicatorColor: Color(0xff237a50),
              labelPadding: EdgeInsets.symmetric(horizontal: 14),
              dividerColor: Colors.transparent,
              tabs: [
                Tab(height: 42, text: 'Monitoring'),
                Tab(height: 42, text: 'Moderation'),
                Tab(height: 42, text: 'Active Holds'),
                Tab(height: 42, text: 'History'),
              ],
            ),
          ),
          const Expanded(
            child: TabBarView(
              children: [
                EventMonitoringPage(),
                EventModerationPage(),
                EventDecisionsPage(),
                EventModerationHistory(),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
