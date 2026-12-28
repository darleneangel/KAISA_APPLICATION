import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/organization/kaisa_organization_access.dart';
import '../invitations/kaisa_org_admin_gate.dart';
import '../../resident/widgets/kaisa_resident_design.dart';

/// Organization navigation only. Authorization remains in KaisaOrgAdminGate
/// and in the server-side operations. This shell does not grant staff access.
class KaisaOrgAdminShell extends StatefulWidget {
  const KaisaOrgAdminShell({
    super.key,
    required this.child,
    this.onBeforeNavigate,
  });
  final Widget child;
  final Future<bool> Function()? onBeforeNavigate;

  @override
  State<KaisaOrgAdminShell> createState() => KaisaOrgAdminShellState();
}

class KaisaOrgAdminShellState extends State<KaisaOrgAdminShell> {
  static const _forest = KaisaResidentDesign.forest;
  static const _selected = Color(0xFF176044);
  static const _gold = KaisaResidentDesign.yellow;
  static const _muted = Color(0xFFD6E4DD);
  static const _base = '/organization-admin';
  static final _expandedGroupsByOrganization = <String, Set<String>>{};
  bool _sidebarCollapsed = false;
  late Set<String> _expandedGroups;
  String? _organizationId;
  bool _organizationInitialized = false;
  String? _lastActivePath;
  int _eventAttentionCount = 0;

  static const _groups = <(String, List<(String, IconData, String)>)>[
    (
      'OVERVIEW',
      [('Dashboard & Analytics', Icons.dashboard_outlined, 'dashboard')],
    ),
    (
      'PEOPLE MANAGEMENT',
      [
        ('Members & Requests', Icons.groups_outlined, 'members'),
        ('Staff & Permissions', Icons.manage_accounts_outlined, 'invitations'),
      ],
    ),
    (
      'COMMUNITY OPERATIONS',
      [
        ('Events Management', Icons.event_outlined, 'events'),
        ('Attendance', Icons.qr_code_scanner, 'attendance'),
        (
          'E-Certificate Studio',
          Icons.workspace_premium_outlined,
          'ecertificate-studio',
        ),
      ],
    ),
    (
      'INSIGHTS & GOVERNANCE',
      [
        ('Reports & Exports', Icons.bar_chart_rounded, 'reports'),
        ('Audit Logs', Icons.history_rounded, 'audit-logs'),
      ],
    ),
    (
      'ORGANIZATION',
      [
        ('Organization Profile', Icons.storefront_outlined, 'profile'),
        ('Account Settings', Icons.settings_outlined, 'account-settings'),
      ],
    ),
  ];

  List<(String, List<(String, IconData, String)>)> get _visibleGroups {
    final access = KaisaOrgAdminAccessScope.maybeOf(context);
    if (access == null || access.isAdmin) return _groups;
    return [
      for (final group in _groups)
        if (group.$2
            .where((item) => _canOpen(item.$3, access.permissions))
            .isNotEmpty)
          (
            group.$1,
            group.$2
                .where((item) => _canOpen(item.$3, access.permissions))
                .toList(),
          ),
    ];
  }

  bool _canOpen(String path, Set<String> permissions) =>
      permissions.contains(KaisaOrgStaffRoutes.modules[path]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final uri = GoRouterState.of(context).uri;
    final organizationId = uri.queryParameters['organizationId'];
    if (!_organizationInitialized || organizationId != _organizationId) {
      _organizationInitialized = true;
      _organizationId = organizationId;
      _eventAttentionCount = 0;
      _expandedGroups = _expandedGroupsByOrganization.putIfAbsent(
        organizationId ?? '',
        () => {'OVERVIEW'},
      );
      _lastActivePath = null;
    }
    final path = _activePath(uri.pathSegments.last);
    if (path == _lastActivePath) return;
    _lastActivePath = path;
    for (final group in _visibleGroups) {
      if (group.$2.any((item) => item.$3 == path)) {
        _expandedGroups.add(group.$1);
        break;
      }
    }
  }

  void reportEventAttention(String organizationId, int count) {
    if (_organizationId != organizationId || _eventAttentionCount == count) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _organizationId == organizationId && _eventAttentionCount != count) {
        setState(() => _eventAttentionCount = count);
      }
    });
  }

  String _activePath(String path) {
    if (path == 'settings') return 'profile';
    if (path == 'certificates') return 'ecertificate-studio';
    return path;
  }

  String _destination(Uri current, String path) {
    final id = current.queryParameters['organizationId'];
    return Uri(
      path: '$_base/$path',
      queryParameters: id == null ? null : {'organizationId': id},
    ).toString();
  }

  Future<bool> _canNavigate() async =>
      await widget.onBeforeNavigate?.call() ?? true;

  Future<void> _navigateTo(
    BuildContext context,
    Uri current,
    String path, {
    bool drawer = false,
  }) async {
    final router = GoRouter.of(context);
    if (!await _canNavigate() || !context.mounted) return;
    if (drawer) Navigator.of(context).pop();
    router.go(_destination(current, path));
  }

  IconData _groupIcon(String name) => switch (name) {
    'OVERVIEW' => Icons.dashboard_outlined,
    'PEOPLE MANAGEMENT' => Icons.groups_outlined,
    'COMMUNITY OPERATIONS' => Icons.event_outlined,
    'INSIGHTS & GOVERNANCE' => Icons.bar_chart_rounded,
    'ORGANIZATION' => Icons.storefront_outlined,
    _ => Icons.folder_outlined,
  };

  Widget _groupHeader(
    BuildContext context,
    (String, List<(String, IconData, String)>) group, {
    required bool compact,
  }) {
    final expanded = _expandedGroups.contains(group.$1);
    final active = group.$2.any(
      (item) =>
          item.$3 ==
          _activePath(GoRouterState.of(context).uri.pathSegments.last),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 0 : 12, 12, compact ? 0 : 8, 4),
      child: Tooltip(
        message: group.$1,
        child: Material(
          color: compact && expanded ? _selected : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() {
              if (expanded) {
                _expandedGroups.remove(group.$1);
              } else {
                _expandedGroups.add(group.$1);
              }
            }),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 0 : 8,
                vertical: compact ? 11 : 7,
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  if (compact)
                    Icon(
                      _groupIcon(group.$1),
                      size: 20,
                      color: active || expanded ? _gold : _muted,
                    )
                  else ...[
                    Expanded(
                      child: Text(
                        group.$1,
                        style: KaisaTypography.control(
                          TextStyle(
                            color: active || expanded
                                ? Colors.white
                                : const Color(0xFFACC9B7),
                            fontSize: 10,
                            letterSpacing: 1.1,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Icon(
                      expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 18,
                      color: _muted,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _brandMark(double size) => Container(
    width: size,
    height: size,
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Image.asset(
      'assets/images/kaisa_logo.png',
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) =>
          const Icon(Icons.account_balance_rounded, color: _forest),
    ),
  );

  Widget _navItem(
    BuildContext context,
    Uri uri,
    (String, IconData, String) item, {
    required bool compact,
    required bool drawer,
    int attentionCount = 0,
  }) {
    final active = _activePath(uri.pathSegments.last) == item.$3;
    final icon = Icon(item.$2, size: 21, color: active ? _gold : _muted);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Tooltip(
        message: item.$1,
        child: Material(
          color: active ? _selected : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              await _navigateTo(context, uri, item.$3, drawer: drawer);
            },
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 14,
                vertical: compact ? 13 : 10,
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  icon,
                  if (!compact) ...[
                    const SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        item.$1,
                        style: KaisaTypography.control(
                          TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: active
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                    if (item.$3 == 'events' && attentionCount > 0)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFDBC19),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$attentionCount',
                          style: const TextStyle(
                            color: Color(0xFF362600),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    if (active)
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: _gold,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navigation(
    BuildContext context,
    Uri uri, {
    required bool compact,
    required bool canToggle,
    bool drawer = false,
  }) => Material(
    color: _forest,
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final dense = compact || constraints.maxWidth < 220;
          return Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  dense ? 10 : 18,
                  18,
                  dense ? 10 : 12,
                  18,
                ),
                child: dense
                    ? Column(
                        children: [
                          _brandMark(34),
                          if (canToggle)
                            IconButton(
                              tooltip: 'Expand sidebar',
                              onPressed: () =>
                                  setState(() => _sidebarCollapsed = false),
                              icon: const Icon(
                                Icons.menu_open_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                        ],
                      )
                    : Row(
                        children: [
                          _brandMark(38),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'KAISA',
                                  style: KaisaTypography.heading(
                                    const TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: .4,
                                    ),
                                  ),
                                ),
                                Text(
                                  'ORGANIZATION PORTAL',
                                  style: KaisaTypography.control(
                                    const TextStyle(
                                      color: Color(0xFFB6D0C0),
                                      fontSize: 9,
                                      letterSpacing: .8,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (canToggle)
                            IconButton(
                              tooltip: 'Collapse sidebar',
                              onPressed: () =>
                                  setState(() => _sidebarCollapsed = true),
                              icon: const Icon(
                                Icons.menu_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                        ],
                      ),
              ),
              const Divider(height: 1, color: Color(0xFF32654A)),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  children: [
                    for (final group in _visibleGroups) ...[
                      _groupHeader(context, group, compact: dense),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeInOut,
                        child: _expandedGroups.contains(group.$1)
                            ? Column(
                                children: [
                                  for (final item in group.$2)
                                    _navItem(
                                      context,
                                      uri,
                                      item,
                                      compact: dense,
                                      drawer: drawer,
                                      attentionCount: item.$3 == 'events' ? _eventAttentionCount : 0,
                                    ),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFF32654A)),
              Tooltip(
                message: 'Resident Portal',
                child: ListTile(
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: dense ? 10 : 20,
                    vertical: 7,
                  ),
                  leading: const Icon(Icons.swap_horiz_rounded, color: _gold),
                  title: dense
                      ? null
                      : Text(
                          'Resident Portal',
                          style: KaisaTypography.control(
                            const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                  onTap: () async {
                    if (!await _canNavigate() || !context.mounted) return;
                    final router = GoRouter.of(context);
                    if (drawer) Navigator.of(context).pop();
                    router.go('/resident/home');
                  },
                ),
              ),
            ],
          );
        },
      ),
    ),
  );

  Widget _accountMenu(Uri uri) => PopupMenuButton<String>(
    tooltip: 'Organization account',
    onSelected: (path) async {
      if (!await _canNavigate() || !mounted) return;
      context.go(_destination(uri, path));
    },
    itemBuilder: (_) => const [
      PopupMenuItem(value: 'profile', child: Text('Organization profile')),
      PopupMenuItem(value: 'account-settings', child: Text('Account settings')),
    ],
  );

  Widget _topBar(BuildContext context, Uri uri, {required bool compact}) =>
      Material(
        color: Theme.of(context).colorScheme.surface,
        child: SafeArea(
          bottom: false,
          child: Container(
            height: 66,
            padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 28),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
            ),
            child: Row(
              children: [
                _brandMark(34),
                const SizedBox(width: 9),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'KAISA',
                      style: KaisaTypography.heading(
                        TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          height: 1.05,
                        ),
                      ),
                    ),
                    Text(
                      'CAVITE CITY',
                      style: KaisaTypography.control(
                        TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                if (!compact)
                  TextButton.icon(
                    onPressed: () async {
                      if (!await _canNavigate() || !context.mounted) return;
                      context.go('/resident/home');
                    },
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('Resident Portal'),
                  ),
                _accountMenu(uri),
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    return Theme(
      data: KaisaTypography.theme(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final mobile = width < 768;
          final tablet = width >= 768 && width < 1024;
          final compact = tablet || _sidebarCollapsed;
          final theme = Theme.of(context);

          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            appBar: mobile
                ? AppBar(
                    automaticallyImplyLeading: true,
                    toolbarHeight: 66,
                    titleSpacing: 0,
                    backgroundColor: theme.colorScheme.surface,
                    foregroundColor: theme.colorScheme.onSurface,
                    elevation: 0,
                    surfaceTintColor: Colors.transparent,
                    title: Row(
                      children: [
                        _brandMark(34),
                        const SizedBox(width: 9),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'KAISA',
                              style: KaisaTypography.heading(
                                TextStyle(
                                  color: theme.colorScheme.primary,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  height: 1.05,
                                ),
                              ),
                            ),
                            Text(
                              'CAVITE CITY',
                              style: KaisaTypography.control(
                                TextStyle(
                                  color: theme.colorScheme.onSurfaceVariant,
                                  fontSize: 8,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    actions: [_accountMenu(uri), const SizedBox(width: 8)],
                  )
                : null,
            drawer: mobile
                ? Drawer(
                    backgroundColor: _forest,
                    child: Builder(
                      builder: (drawerContext) => _navigation(
                        drawerContext,
                        uri,
                        compact: false,
                        canToggle: false,
                        drawer: true,
                      ),
                    ),
                  )
                : null,
            body: mobile
                ? Material(
                    color: theme.scaffoldBackgroundColor,
                    child: DefaultTextStyle(
                      style: KaisaTypography.body(
                        (theme.textTheme.bodyMedium ??
                                const TextStyle(fontSize: 14))
                            .copyWith(
                              color: theme.colorScheme.onSurface,
                              decoration: TextDecoration.none,
                            ),
                      ),
                      child: widget.child,
                    ),
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: compact ? 78 : 246,
                        child: _navigation(
                          context,
                          uri,
                          compact: compact,
                          canToggle: !tablet,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            _topBar(context, uri, compact: false),
                            Expanded(
                              child: Material(
                                color: theme.scaffoldBackgroundColor,
                                child: DefaultTextStyle(
                                  style: KaisaTypography.body(
                                    (theme.textTheme.bodyMedium ??
                                            const TextStyle(fontSize: 14))
                                        .copyWith(
                                          color: theme.colorScheme.onSurface,
                                          decoration: TextDecoration.none,
                                        ),
                                  ),
                                  child: widget.child,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          );
        },
      ),
    );
  }
}
