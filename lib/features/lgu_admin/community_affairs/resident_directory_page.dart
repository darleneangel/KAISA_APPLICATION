import '../../../core/search/search_query.dart';
import 'dart:convert';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';
import '../../resident/widgets/kaisa_resident_design.dart';

enum _DirectoryFilter {
  all('All accounts'),
  tier1('Tier 1'),
  tier2('Tier 2'),
  incomplete('Incomplete');

  const _DirectoryFilter(this.label);
  final String label;

  bool matches(_Resident resident) => switch (this) {
    all => true,
    tier1 => resident.tier == 1,
    tier2 => resident.tier == 2,
    incomplete => !resident.profileComplete,
  };
}

enum _DirectorySort {
  name('Name (A–Z)'),
  tier('Access tier (highest)'),
  completion('Profile completion');

  const _DirectorySort(this.label);
  final String label;

  int compare(_Resident first, _Resident second) {
    final primary = switch (this) {
      name => 0,
      tier => (second.tier ?? 0).compareTo(first.tier ?? 0),
      completion => (first.profileComplete ? 1 : 0).compareTo(
        second.profileComplete ? 1 : 0,
      ),
    };
    if (primary != 0) return primary;
    final byName = first.name.toLowerCase().compareTo(
      second.name.toLowerCase(),
    );
    return byName != 0 ? byName : first.id.compareTo(second.id);
  }
}

String _text(Object? value, [String fallback = 'Not provided']) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? fallback : text;
}

String _status(Object? value) {
  final text = _text(value, 'Unavailable').replaceAll('_', ' ');
  return '${text[0].toUpperCase()}${text.substring(1)}';
}

class _Resident {
  _Resident.fromJson(Map<String, dynamic> data)
    : id = _text(data['id'], ''),
      name = _text(data['name'], 'Profile not completed'),
      email = _text(data['email'], ''),
      tier = int.tryParse('${data['tier']}'),
      profileComplete = data['profile_completed'] == true,
      account = _status(data['account']),
      registeredAt = DateTime.tryParse('${data['registered_at']}'),
      verification = _status(data['verification']),
      memberships = (data['memberships'] as List? ?? [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList(growable: false);

  final String id;
  final String name;
  final String email;
  final int? tier;
  final bool profileComplete;
  final String account;
  final String verification;
  final DateTime? registeredAt;
  final List<Map<String, dynamic>> memberships;

  String get tierLabel => tier == null ? 'Unavailable' : 'Tier $tier';
  String get completionLabel => profileComplete ? 'Complete' : 'Incomplete';
  bool matches(String query) => SearchQuery(query).matches([name, email, id]);
}

class ResidentDirectoryPage extends StatefulWidget {
  const ResidentDirectoryPage({
    super.key,
    this.previewOnly = false,
    this.reconcile = true,
  });
  final bool reconcile;

  final bool previewOnly;

  @override
  State<ResidentDirectoryPage> createState() => _ResidentDirectoryPageState();
}

class _ResidentDirectoryPageState extends State<ResidentDirectoryPage> {
  static const _pageSize = 5;
  final _search = TextEditingController();
  List<_Resident> _records = [];
  String? _recordOwner;
  bool _loading = true;
  bool _failed = false;
  bool _exporting = false;
  _DirectoryFilter _filter = _DirectoryFilter.all;
  _DirectorySort _sort = _DirectorySort.name;
  int _page = 0;
  int _request = 0;
  DatabaseReconciler? _sync;

  @override
  void initState() {
    super.initState();
    if (!widget.previewOnly) _load();
    if (!widget.previewOnly && widget.reconcile) {
      _sync = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {
          'resident_profiles': null,
          'kaisa_entitlements': null,
          'kaisa_organization_memberships': null,
        },
        refresh: () async {
          if (!_loading && !_exporting) await _load(background: true);
        },
        visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
      );
    }
  }

  @override
  void dispose() {
    _sync?.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool background = false}) async {
    final request = ++_request;
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (!background || _recordOwner != userId) {
      setState(() {
        _loading = true;
        _failed = false;
        _records = [];
        _recordOwner = null;
      });
    }
    try {
      final data = await client.rpc('kaisa_community_resident_directory');
      final records = (data as List)
          .map(
            (item) =>
                _Resident.fromJson(Map<String, dynamic>.from(item as Map)),
          )
          .toList();
      if (!mounted || request != _request) return;
      if (userId == null || client.auth.currentUser?.id != userId) {
        setState(() => _failed = true);
        return;
      }
      setState(() {
        _records = records;
        _recordOwner = userId;
        if (!background) _page = 0;
        _failed = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      debugPrint('Resident directory retrieval failed: ${error.runtimeType}');
      setState(() {
        _records = [];
        _recordOwner = null;
        _failed = true;
      });
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _export(List<_Resident> rows) async {
    if (_exporting || _loading || rows.isEmpty) return;
    if (_recordOwner == null ||
        Supabase.instance.client.auth.currentUser?.id != _recordOwner) {
      await _load();
      return;
    }
    setState(() => _exporting = true);
    try {
      String csvCell(String value) {
        final safe = RegExp(r'^[\s]*[=+\-@]|^[\t\r\n]').hasMatch(value)
            ? "'$value"
            : value;
        return '"${safe.replaceAll('"', '""')}"';
      }

      final csv = [
        [
          'Name',
          'Email',
          'Access tier',
          'Profile status',
          'Approved organization affiliations',
        ],
        for (final resident in rows)
          [
            resident.name,
            resident.email,
            resident.tierLabel,
            resident.completionLabel,
            resident.memberships
                .map((m) => _text(m['name'], ''))
                .where((name) => name.isNotEmpty)
                .join(', '),
          ],
      ].map((row) => row.map(csvCell).join(',')).join('\r\n');
      final path = await FileSaver.instance.saveAs(
        name: 'KAISA_Resident_Directory',
        bytes: utf8.encode('\uFEFF$csv\r\n'),
        fileExtension: 'csv',
        mimeType: MimeType.csv,
        dialogTitle: 'Export resident directory',
      );
      if (mounted && path != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Resident directory CSV exported.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not export the directory CSV.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _details(BuildContext context, _Resident resident) =>
      showDialog<void>(
        context: context,
        builder: (_) => _ResidentDetails(resident: resident),
      );

  Widget _header(BuildContext context, List<_Resident> rows) {
    final colors = Theme.of(context).colorScheme;
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _loading ? null : _load,
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh'),
        ),
        FilledButton.icon(
          onPressed: _loading || _failed || _exporting || rows.isEmpty
              ? null
              : () => _export(rows),
          icon: const Icon(Icons.file_download_outlined),
          label: Text(_exporting ? 'Exporting…' : 'Export CSV'),
        ),
      ],
    );
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'KAISA / RESIDENT MANAGEMENT',
          style: TextStyle(
            color: colors.primary,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Resident Directory',
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        const SizedBox(height: 6),
        Text(
          'Review accounts, access tiers, identity application status, and organization affiliations.',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 710) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [heading, const SizedBox(height: 12), actions],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 16),
            actions,
          ],
        );
      },
    );
  }

  Widget _stats(BuildContext context, Map<_DirectoryFilter, int> counts) {
    final colors = Theme.of(context).colorScheme;
    final total = counts[_DirectoryFilter.all]!;
    final tier2 = counts[_DirectoryFilter.tier2]!;
    final gold = _gold(context);
    final metrics = [
      (
        'Resident accounts',
        total,
        'Directory records',
        Icons.people_outline,
        colors.primary,
      ),
      (
        'Tier 1 residents',
        counts[_DirectoryFilter.tier1]!,
        'Basic access',
        Icons.person_outline,
        colors.onSurfaceVariant,
      ),
      (
        'Tier 2 residents',
        tier2,
        total == 0
            ? 'Tier 2 access'
            : '${(tier2 * 100 / total).toStringAsFixed(1)}% of accounts',
        Icons.verified_outlined,
        colors.primary,
      ),
      (
        'Incomplete profiles',
        counts[_DirectoryFilter.incomplete]!,
        'Pending completion',
        Icons.assignment_late_outlined,
        gold,
      ),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = bounds.maxWidth >= 820
            ? 4
            : bounds.maxWidth >= 340
            ? 2
            : 1;
        const gap = 14.0;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (title, count, caption, icon, accent) in metrics)
              SizedBox(
                width: (bounds.maxWidth - gap * (columns - 1)) / columns,
                child: _DirectoryPanel(
                  accent: title == 'Tier 1 residents'
                      ? null
                      : title == 'Incomplete profiles'
                      ? const Color(0xFFFDBC19)
                      : accent,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 13,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _DirectorySymbol(icon: icon, color: accent),
                        ],
                      ),
                      const SizedBox(height: 11),
                      Text(
                        '$count',
                        style: KaisaTypography.metric(
                          TextStyle(
                            color: accent,
                            fontSize: 32,
                            height: 1,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        caption,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _filters(Map<_DirectoryFilter, int> counts) {
    final search = TextField(
      controller: _search,
      onChanged: (_) => setState(() => _page = 0),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search),
        hintText: 'Search name, email, or ID',
        border: const OutlineInputBorder(),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear search',
                onPressed: () => setState(() {
                  _search.clear();
                  _page = 0;
                }),
                icon: const Icon(Icons.close),
              ),
      ),
    );
    final sort = DropdownButtonFormField<_DirectorySort>(
      initialValue: _sort,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Sort by',
        border: OutlineInputBorder(),
      ),
      items: [
        for (final sort in _DirectorySort.values)
          DropdownMenuItem(
            value: sort,
            child: Text(sort.label, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        if (value == null) return;
        setState(() {
          _sort = value;
          _page = 0;
        });
      },
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, bounds) {
              if (bounds.maxWidth < 620) {
                return Column(
                  children: [search, const SizedBox(height: 10), sort],
                );
              }
              return Row(
                children: [
                  Expanded(child: search),
                  const SizedBox(width: 12),
                  SizedBox(width: 220, child: sort),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 5,
            children: [
              for (final filter in _DirectoryFilter.values)
                ChoiceChip(
                  label: Text('${filter.label} (${counts[filter]})'),
                  selected: _filter == filter,
                  onSelected: (_) => setState(() {
                    _filter = filter;
                    _page = 0;
                  }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _directory(
    BuildContext context,
    List<_Resident> rows,
    Map<_DirectoryFilter, int> counts,
  ) {
    final colors = Theme.of(context).colorScheme;
    final pages = rows.isEmpty ? 1 : (rows.length / _pageSize).ceil();
    final page = _page.clamp(0, pages - 1);
    final start = page * _pageSize;
    final visible = rows.skip(start).take(_pageSize).toList(growable: false);
    return _DirectoryPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _filters(counts),
          const Divider(height: 1),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                children: [
                  Icon(
                    Icons.person_search_outlined,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(height: 8),
                  const Text('No matching resident accounts.'),
                ],
              ),
            )
          else
            LayoutBuilder(
              builder: (context, bounds) {
                if (bounds.maxWidth < 760) {
                  return Column(
                    children: [
                      for (final resident in visible) ...[
                        ListTile(
                          leading: _ResidentAvatar(resident: resident),
                          title: Text(
                            resident.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${resident.tierLabel} · ${resident.completionLabel}',
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _details(context, resident),
                        ),
                        const Divider(height: 1),
                      ],
                    ],
                  );
                }
                return Column(
                  children: [
                    ColoredBox(
                      color: colors.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            fontSize: 11,
                            letterSpacing: .6,
                            fontWeight: FontWeight.w700,
                            color: colors.onSurfaceVariant,
                          ),
                          child: const _DirectoryColumns(
                            contents: [
                              Text('RESIDENT'),
                              Text('ACCESS TIER'),
                              Text('PROFILE STATUS'),
                              Text('ORGANIZATION AFFILIATIONS'),
                              SizedBox.shrink(),
                            ],
                          ),
                        ),
                      ),
                    ),
                    for (final resident in visible) ...[
                      const Divider(height: 1),
                      InkWell(
                        onTap: () => _details(context, resident),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 13,
                          ),
                          child: _DirectoryColumns(
                            contents: [
                              Row(
                                children: [
                                  _ResidentAvatar(resident: resident),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          resident.name,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        if (resident.email.isNotEmpty)
                                          Text(
                                            resident.email,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: _tierBadge(context, resident),
                              ),
                              Text(
                                resident.completionLabel,
                                style: TextStyle(
                                  color: resident.profileComplete
                                      ? colors.primary
                                      : _gold(context),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (resident.memberships.isEmpty)
                                Text(
                                  'No affiliation',
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                  ),
                                )
                              else
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _text(resident.memberships.first['name']),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (resident.memberships.length > 1)
                                      Text(
                                        '+${resident.memberships.length - 1} more',
                                        style: TextStyle(
                                          color: colors.primary,
                                          fontSize: 12,
                                        ),
                                      ),
                                  ],
                                ),
                              const Icon(Icons.chevron_right, size: 18),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const Divider(height: 1),
                  ],
                );
              },
            ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                Text(
                  rows.isEmpty
                      ? '0 matching accounts'
                      : 'Showing ${start + 1}–${start + visible.length} of ${rows.length} matching accounts',
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 7,
                  children: [
                    OutlinedButton(
                      onPressed: page == 0
                          ? null
                          : () => setState(() => _page = page - 1),
                      child: const Text('Previous'),
                    ),
                    Text('Page ${page + 1} of $pages'),
                    OutlinedButton(
                      onPressed: page + 1 >= pages
                          ? null
                          : () => setState(() => _page = page + 1),
                      child: const Text('Next'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.previewOnly) {
      return const Center(
        child: Text('Open the authorized Community Affairs workspace.'),
      );
    }
    final query = _search.text.trim().toLowerCase();
    final rows =
        _records
            .where(
              (resident) =>
                  _filter.matches(resident) && resident.matches(query),
            )
            .toList()
          ..sort(_sort.compare);
    final counts = {
      for (final filter in _DirectoryFilter.values)
        filter: _records.where(filter.matches).length,
    };
    final theme = KaisaTypography.homeTheme(context);
    return Theme(
      data: theme,
      child: Builder(
        builder: (context) => ColoredBox(
          color: theme.brightness == Brightness.light
              ? const Color(0xFFF9F9FF)
              : theme.scaffoldBackgroundColor,
          child: LayoutBuilder(
            builder: (context, bounds) => RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.all(bounds.maxWidth < 640 ? 14 : 28),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1320),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _header(context, rows),
                          const SizedBox(height: 20),
                          if (_loading)
                            const LinearProgressIndicator()
                          else if (_failed)
                            _DirectoryPanel(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                children: [
                                  const Text(
                                    'Unable to retrieve resident records. Check your connection and Community Affairs access.',
                                  ),
                                  TextButton(
                                    onPressed: _load,
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            )
                          else ...[
                            _stats(context, counts),
                            const SizedBox(height: 20),
                            _directory(context, rows, counts),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Color _gold(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFFDBC19)
    : const Color(0xFF7B5600);

Widget _tierBadge(BuildContext context, _Resident resident) {
  final colors = Theme.of(context).colorScheme;
  final advanced = resident.tier == 2;
  return _DirectoryBadge(
    text: resident.tierLabel,
    color: advanced ? colors.primary : _gold(context),
    icon: advanced ? Icons.shield_outlined : null,
  );
}

class _DirectoryColumns extends StatelessWidget {
  const _DirectoryColumns({required this.contents});

  final List<Widget> contents;

  @override
  Widget build(BuildContext context) {
    const widths = [36, 14, 16, 27];
    return Row(
      children: [
        for (var index = 0; index < widths.length; index++)
          Expanded(
            flex: widths[index],
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 10),
              child: contents[index],
            ),
          ),
        SizedBox(width: 24, child: contents.last),
      ],
    );
  }
}

class _DirectoryPanel extends StatelessWidget {
  const _DirectoryPanel({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.accent,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final content = Padding(padding: padding, child: child);
    final strip = accent;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(9),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: strip == null
          ? content
          : Stack(
              children: [
                content,
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: 4,
                  child: IgnorePointer(child: ColoredBox(color: strip)),
                ),
              ],
            ),
    );
  }
}

class _ResidentAvatar extends StatelessWidget {
  const _ResidentAvatar({required this.resident, this.large = false});
  final _Resident resident;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final accent = resident.tier == 2 ? colors.primary : _gold(context);
    final initials = resident.name
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .take(2)
        .map((word) => word.characters.first.toUpperCase())
        .join();
    return SizedBox.square(
      dimension: large ? 54 : 36,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: large ? colors.primary : accent.withValues(alpha: .15),
          borderRadius: BorderRadius.circular(large ? 13 : 9),
        ),
        child: Center(
          child: Text(
            initials,
            style: TextStyle(
              color: large ? colors.onPrimary : accent,
              fontSize: large ? 20 : 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _DirectoryBadge extends StatelessWidget {
  const _DirectoryBadge({required this.text, required this.color, this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _DirectorySymbol extends StatelessWidget {
  const _DirectorySymbol({required this.icon, required this.color});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Icon(icon, size: 18, color: color),
    ),
  );
}

class _ResidentDetails extends StatelessWidget {
  const _ResidentDetails({required this.resident});
  final _Resident resident;

  Future<void> _copyId(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Clipboard.setData(ClipboardData(text: resident.id));
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Account ID copied.')),
        );
      }
    } catch (_) {
      if (messenger.mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Could not copy the account ID.')),
        );
      }
    }
  }

  Widget _fact(
    BuildContext context,
    String label,
    String value,
    IconData icon, {
    bool copyable = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return _DirectoryPanel(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: colors.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (copyable)
                IconButton(
                  tooltip: 'Copy account ID',
                  onPressed: () => _copyId(context),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_outlined, size: 16),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: copyable ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _section(BuildContext context, String title, Widget content) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        title,
        style: TextStyle(
          color: Theme.of(context).colorScheme.primary,
          fontWeight: FontWeight.w700,
          fontSize: 12,
          letterSpacing: .7,
        ),
      ),
      const SizedBox(height: 8),
      content,
    ],
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final account = _section(
      context,
      'ACCOUNT & VERIFICATION DETAILS',
      _DirectoryPanel(
        child: Column(
          children: [
            for (final (index, (label, value)) in [
              ('Access tier', resident.tierLabel),
              ('Account status', resident.account),
              ('Profile completed', resident.completionLabel),
              if (resident.registeredAt case final registeredAt?)
                (
                  'Registered',
                  MaterialLocalizations.of(context).formatFullDate(
                    registeredAt.toUtc().add(const Duration(hours: 8)),
                  ),
                ),
            ].indexed) ...[
              if (index > 0) const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        value,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
    final memberships = _section(
      context,
      'APPROVED ORGANIZATION MEMBERSHIPS',
      resident.memberships.isEmpty
          ? Text(
              'No approved memberships.',
              style: TextStyle(color: colors.onSurfaceVariant),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in resident.memberships)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _DirectoryPanel(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _DirectorySymbol(
                            icon: Icons.business_outlined,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _text(item['name']),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                _DirectoryBadge(
                                  text:
                                      '${_text(item['role'])} · ${_status(item['status'])}',
                                  color: colors.primary,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      backgroundColor: colors.surface,
      child: SizedBox(
        width: 710,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ColoredBox(color: colors.primary, child: const SizedBox(height: 5)),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _ResidentAvatar(resident: resident, large: true),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                resident.name,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineSmall,
                              ),
                              if (resident.email.isNotEmpty)
                                SelectableText(
                                  resident.email,
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close resident details',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      children: [
                        _tierBadge(context, resident),
                        _DirectoryBadge(
                          text: resident.account,
                          color: resident.account == 'Active'
                              ? colors.primary
                              : _gold(context),
                        ),
                        _DirectoryBadge(
                          text: resident.profileComplete
                              ? 'Profile complete'
                              : 'Profile incomplete',
                          color: resident.profileComplete
                              ? colors.primary
                              : _gold(context),
                          icon: resident.profileComplete
                              ? Icons.check_circle_outline
                              : Icons.pending_outlined,
                        ),
                      ],
                    ),
                    const Divider(height: 28),
                    LayoutBuilder(
                      builder: (context, bounds) {
                        final facts = [
                          _fact(
                            context,
                            'Account ID',
                            _text(resident.id),
                            Icons.badge_outlined,
                            copyable: resident.id.isNotEmpty,
                          ),
                          _fact(
                            context,
                            'Identity application',
                            resident.verification,
                            Icons.assignment_ind_outlined,
                          ),
                        ];
                        if (bounds.maxWidth < 560) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final fact in facts)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: fact,
                                ),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (
                              var index = 0;
                              index < facts.length;
                              index++
                            ) ...[
                              if (index > 0) const SizedBox(width: 8),
                              Expanded(child: facts[index]),
                            ],
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 18),
                    LayoutBuilder(
                      builder: (context, bounds) {
                        if (bounds.maxWidth < 560) {
                          return Column(
                            children: [
                              account,
                              const SizedBox(height: 14),
                              memberships,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: account),
                            const SizedBox(width: 16),
                            Expanded(child: memberships),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            ColoredBox(
              color: colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
