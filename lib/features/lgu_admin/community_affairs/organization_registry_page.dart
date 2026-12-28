import '../../../core/widgets/action_reason.dart';
import 'package:flutter/material.dart';

import '../../../core/search/search_query.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../resident/organizations/organization_profile_widgets.dart';
import '../../resident/widgets/kaisa_resident_design.dart';
import 'verification_review_design.dart';

typedef _Record = Map<String, dynamic>;

String _text(_Record record, String key, {String fallback = 'Not provided'}) {
  final value = record[key]?.toString().trim() ?? '';
  return value.isEmpty ? fallback : value;
}

String _statusLabel(String status) => switch (status) {
  'published' => 'Published',
  'unpublished' => 'Unpublished',
  'archived' => 'Archived',
  'draft' => 'Draft',
  _ => status,
};

String _date(BuildContext context, Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '');
  if (date == null) return 'Not provided';
  return MaterialLocalizations.of(context).formatMediumDate(date.toLocal());
}

class OrganizationRegistryData {
  const OrganizationRegistryData();

  SupabaseClient get _client => Supabase.instance.client;

  bool get canManage {
    final metadata = _client.auth.currentUser?.appMetadata;
    return metadata?['is_super_admin'] == true &&
        metadata?['kaisa_lgu_role'] == 'lgu_verification_admin';
  }

  Future<List<Map<String, dynamic>>> organizations() =>
      _read('kaisa_community_organization_registry');

  Future<Map<String, dynamic>?> publishedProfile(String id) async => _client
      .from('kaisa_organization_profiles')
      .select(
        'public_description, public_mission, public_location, public_contact_email, vision, website, office_hours, sdg_goals, logo_image, cover_image, gallery_images',
      )
      .eq('organization_id', id)
      .maybeSingle();

  Future<List<Map<String, dynamic>>> representatives(String id) =>
      _read('kaisa_community_org_representative', {'p_organization_id': id});

  Future<List<Map<String, dynamic>>> history(String id) => _read(
    'kaisa_community_organization_status_history',
    {'p_organization_id': id},
  );

  Future<List<_Record>> _read(String name, [_Record? params]) async {
    final result = await _client.rpc<List<dynamic>>(name, params: params);
    return result.map((row) => _Record.from(row as Map)).toList();
  }

  Future<void> save(
    Map<String, dynamic> values, {
    required bool editing,
  }) async {
    await _client.rpc(
      editing
          ? 'kaisa_community_update_organization'
          : 'kaisa_community_register_organization',
      params: values,
    );
  }

  Future<void> changeStatus({
    required String id,
    required String previous,
    required String target,
    required String reason,
  }) async {
    await _client.rpc(
      'kaisa_community_set_organization_status',
      params: {
        'p_organization_id': id,
        'p_expected_status': previous,
        'p_status': target,
        'p_reason': reason,
      },
    );
  }
}

String _actionError(Object error, String fallback) {
  if (error is! PostgrestException) return fallback;
  return switch (error.code) {
    '23505' => 'An organization with this name already exists.',
    '42501' => 'Community Affairs administrator access is required.',
    'PGRST202' => 'The Organization Registry database service is unavailable.',
    '22023' => error.message,
    _ => fallback,
  };
}

class OrganizationRegistryPreviewPage extends StatefulWidget {
  const OrganizationRegistryPreviewPage({
    super.key,
    this.previewOnly = true,
    this.data = const OrganizationRegistryData(),
  });

  final bool previewOnly;
  final OrganizationRegistryData data;

  @override
  State<OrganizationRegistryPreviewPage> createState() => _RegistryState();
}

class CommunityOrganizationRegistryPage
    extends OrganizationRegistryPreviewPage {
  const CommunityOrganizationRegistryPage({super.key, super.data})
    : super(previewOnly: false);
}

class _RegistryState extends State<OrganizationRegistryPreviewPage> {
  static const _pageSize = 8;
  final _search = TextEditingController();
  bool _loading = true;
  String? _error;
  String _category = '';
  String _status = '';
  int _page = 0;
  int _request = 0;
  List<_Record> _rows = [];

  bool get _authorized => !widget.previewOnly && widget.data.canManage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final token = ++_request;
    setState(() {
      _loading = true;
      _error = null;
    });
    if (!_authorized) {
      setState(() {
        _error =
            'Sign in to the Community Affairs workspace to view the registry.';
        _rows = [];
        _loading = false;
      });
      return;
    }
    try {
      final rows = await widget.data.organizations();
      if (!mounted || token != _request) return;
      setState(() {
        _rows = rows;
        if (!rows.any((record) => _text(record, 'category') == _category)) {
          _category = '';
        }
        if (!rows.any((record) => _text(record, 'status') == _status)) {
          _status = '';
        }
        _loading = false;
      });
    } catch (error) {
      if (!mounted || token != _request) return;
      setState(() {
        _rows = [];
        _error = _actionError(
          error,
          'Unable to load organizations. Please try again.',
        );
        _loading = false;
      });
    }
  }

  Future<void> _register([_Record? record]) async {
    if (!_authorized) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RegistrationDialog(
        record: record,
        categories: _categories,
        save: (values) => widget.data.save(values, editing: record != null),
      ),
    );
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          record == null ? 'Organization registered.' : 'Organization updated.',
        ),
      ),
    );
    if (record == null) _clearFilters();
    await _load();
  }

  Future<void> _changeStatus(_Record record, String target) async {
    if (!_authorized) return;
    final previous = _text(record, 'status');
    final action = switch (target) {
      'published' => previous == 'draft' ? 'Publish' : 'Republish',
      'unpublished' => 'Unpublish',
      _ => 'Archive',
    };
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _StatusDialog(
        action: action,
        name: _text(record, 'name'),
        save: (reason) => widget.data.changeStatus(
          id: _text(record, 'id'),
          previous: previous,
          target: target,
          reason: reason,
        ),
      ),
    );
    if (!mounted || saved != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Organization status updated to ${_statusLabel(target).toLowerCase()}.',
        ),
      ),
    );
    await _load();
  }

  void _clearFilters() => setState(() {
    _search.clear();
    _category = '';
    _status = '';
    _page = 0;
  });

  List<String> get _categories =>
      _rows.map((row) => _text(row, 'category')).toSet().toList()..sort();

  Future<void> _details(_Record record) async {
    if (!_authorized) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _OrganizationDetails(
        record: record,
        loadRepresentatives: () =>
            widget.data.representatives(_text(record, 'id')),
        loadPublicProfile: record['status'] == 'published'
            ? () => widget.data.publishedProfile(_text(record, 'id'))
            : null,
      ),
    );
  }

  Future<void> _history(_Record record) async {
    if (!_authorized) return;
    final history = widget.data.history(_text(record, 'id'));
    await showDialog<void>(
      context: context,
      builder: (ctx) => VerificationReviewDialog(
        icon: Icons.history,
        title: 'Status history',
        subtitle: _text(record, 'name'),
        width: 570,
        onClose: () => Navigator.pop(ctx),
        body: FutureBuilder<List<_Record>>(
          future: history,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Text('Unable to load status history.');
            }
            final entries = snapshot.data;
            if (entries == null) return const LinearProgressIndicator();
            if (entries.isEmpty) {
              return const Text('No recorded status changes.');
            }
            return Column(
              children: [
                for (final item in entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${_statusLabel(_text(item, 'previous_status'))} → ${_statusLabel(_text(item, 'new_status'))}',
                    ),
                    subtitle: Text(
                      "${_text(item, 'reason')}\n${_date(context, item['created_at'])} · Administrator: ${_text(item, 'performed_by')}",
                    ),
                  ),
              ],
            );
          },
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _menu(_Record record) => PopupMenuButton<String>(
    tooltip: 'Organization actions for ${_text(record, 'name')}',
    enabled: _authorized,
    onSelected: (value) {
      switch (value) {
        case 'details':
          _details(record);
        case 'history':
          _history(record);
        case 'edit':
          _register(record);
        default:
          _changeStatus(record, value);
      }
    },
    itemBuilder: (_) => [
      const PopupMenuItem(value: 'details', child: Text('View details')),
      if (record['status'] != 'archived')
        const PopupMenuItem(value: 'edit', child: Text('Edit details')),
      if (record['status'] == 'draft')
        const PopupMenuItem(value: 'published', child: Text('Publish')),
      if (record['status'] == 'published')
        const PopupMenuItem(value: 'unpublished', child: Text('Unpublish')),
      if (record['status'] == 'unpublished')
        const PopupMenuItem(value: 'published', child: Text('Republish')),
      if (record['status'] == 'draft' || record['status'] == 'unpublished')
        const PopupMenuItem(value: 'archived', child: Text('Archive')),
      const PopupMenuItem(value: 'history', child: Text('Status history')),
    ],
  );

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return LayoutBuilder(
          builder: (context, bounds) {
            final compact = bounds.maxWidth < 670;
            final description = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'KAISA / ORGANIZATION MANAGEMENT',
                  style: theme.textTheme.labelSmall?.copyWith(
                    letterSpacing: 1,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  'Organization Registry',
                  style: compact
                      ? theme.textTheme.headlineMedium
                      : theme.textTheme.headlineLarge,
                ),
                const SizedBox(height: 4),
                Text(
                  'Register and maintain official organization records.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            );
            final actions = Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Refresh'),
                ),
                FilledButton.icon(
                  onPressed: _loading || _error != null || !_authorized
                      ? null
                      : _register,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Register organization'),
                ),
              ],
            );
            return Material(
              color: theme.colorScheme.surfaceContainerLow,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  compact ? 14 : 28,
                  24,
                  compact ? 14 : 28,
                  32,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (compact)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                description,
                                const SizedBox(height: 14),
                                actions,
                              ],
                            )
                          else
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Expanded(child: description),
                                const SizedBox(width: 20),
                                actions,
                              ],
                            ),
                          const SizedBox(height: 24),
                          if (_loading)
                            const VerificationPanel(
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (_error != null)
                            VerificationPanel(
                              child: Column(
                                children: [
                                  Text(_error!, textAlign: TextAlign.center),
                                  const SizedBox(height: 12),
                                  OutlinedButton(
                                    onPressed: _load,
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            )
                          else ...[
                            _metrics(context),
                            const SizedBox(height: 24),
                            _directory(context),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    ),
  );

  Widget _metrics(BuildContext context) {
    final theme = Theme.of(context);
    final metrics = [
      ('Visible organizations', _rows.length),
      (
        'Published organizations',
        _rows.where((row) => row['status'] == 'published').length,
      ),
      ('Drafts', _rows.where((row) => row['status'] == 'draft').length),
      (
        'Unpublished',
        _rows.where((row) => row['status'] == 'unpublished').length,
      ),
      ('Archived', _rows.where((row) => row['status'] == 'archived').length),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = bounds.maxWidth >= 850
            ? 5
            : bounds.maxWidth >= 310
            ? 2
            : 1;
        const gap = 12.0;
        final width = (bounds.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (index, (label, total)) in metrics.indexed)
              SizedBox(
                width: width,
                child: VerificationPanel(
                  padding: EdgeInsets.zero,
                  child: IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ColoredBox(
                          color: index.isOdd
                              ? const Color(0xfffdbc19)
                              : theme.colorScheme.primary,
                          child: const SizedBox(width: 4),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$total',
                                  style: KaisaTypography.metric(
                                    theme.textTheme.headlineSmall!.copyWith(
                                      fontSize: 30,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  label,
                                  style: theme.textTheme.bodySmall,
                                  maxLines: 2,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _directory(BuildContext context) {
    final theme = Theme.of(context);
    final categories = _categories;
    final statuses = _rows.map((r) => _text(r, 'status')).toSet().toList()
      ..sort();
    final query = SearchQuery(_search.text);
    final filtered =
        _rows
            .where(
              (record) =>
                  (_category.isEmpty ||
                      _text(record, 'category') == _category) &&
                  (_status.isEmpty || _text(record, 'status') == _status) &&
                  query.matches(
                    [
                      'name',
                      'category',
                      'id',
                      'location',
                    ].map((key) => record[key]),
                  ),
            )
            .toList()
          ..sort(
            (a, b) => _text(
              a,
              'name',
            ).toLowerCase().compareTo(_text(b, 'name').toLowerCase()),
          );
    final pages = (filtered.length / _pageSize).ceil();
    final page = _page.clamp(0, pages == 0 ? 0 : pages - 1);
    final visible = filtered.skip(page * _pageSize).take(_pageSize);
    return VerificationPanel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Text(
                  'Organization directory',
                  style: theme.textTheme.titleLarge,
                ),
                _RegistryBadge(
                  label: '${filtered.length} matching organizations',
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ColoredBox(
            color: theme.colorScheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: LayoutBuilder(
                builder: (context, bounds) {
                  final search = TextField(
                    controller: _search,
                    onChanged: (_) => setState(() => _page = 0),
                    decoration: _input(
                      context,
                      hint: 'Search name, category, ID or location',
                      icon: Icons.search,
                    ),
                  );
                  final controls = Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _filter(
                        context,
                        'Category',
                        'All categories',
                        _category,
                        categories,
                        (value) => setState(() {
                          _category = value ?? '';
                          _page = 0;
                        }),
                      ),
                      _filter(
                        context,
                        'Publication status',
                        'All statuses',
                        _status,
                        statuses,
                        (value) => setState(() {
                          _status = value ?? '';
                          _page = 0;
                        }),
                        format: _statusLabel,
                      ),
                      TextButton(
                        onPressed: _clearFilters,
                        child: const Text('Clear filters'),
                      ),
                    ],
                  );
                  if (bounds.maxWidth >= 780) {
                    return Row(
                      children: [
                        Expanded(child: search),
                        const SizedBox(width: 10),
                        controls,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [search, const SizedBox(height: 10), controls],
                  );
                },
              ),
            ),
          ),
          const Divider(height: 1),
          if (filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  _rows.isEmpty
                      ? 'No organizations have been registered.'
                      : 'No matching organizations.',
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, bounds) => bounds.maxWidth >= 700
                  ? _table(context, visible)
                  : Column(
                      children: [for (final row in visible) _compactRow(row)],
                    ),
            ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  filtered.isEmpty
                      ? 'Showing 0 organizations'
                      : 'Showing ${page * _pageSize + 1}–${page * _pageSize + visible.length} of ${filtered.length} organizations',
                  style: theme.textTheme.bodySmall,
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Previous page',
                      onPressed: page > 0
                          ? () => setState(() => _page = page - 1)
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(
                      'Page ${page + 1} of ${pages == 0 ? 1 : pages}',
                      style: theme.textTheme.bodySmall,
                    ),
                    IconButton(
                      tooltip: 'Next page',
                      onPressed: page + 1 < pages
                          ? () => setState(() => _page = page + 1)
                          : null,
                      icon: const Icon(Icons.chevron_right),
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

  Widget _filter(
    BuildContext context,
    String label,
    String all,
    String value,
    List<String> items,
    ValueChanged<String?> changed, {
    String Function(String)? format,
  }) => SizedBox(
    width: 166,
    child: DropdownButtonFormField<String>(
      key: ValueKey('$label-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: _input(context, label: label),
      onChanged: changed,
      items: [
        DropdownMenuItem(value: '', child: Text(all)),
        for (final item in items)
          DropdownMenuItem(
            value: item,
            child: Text(
              format?.call(item) ?? item,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    ),
  );

  Widget _table(BuildContext context, Iterable<_Record> rows) {
    final theme = Theme.of(context);
    Widget cell(Widget content) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: content,
    );
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      columnWidths: const {
        0: FlexColumnWidth(2.3),
        1: FlexColumnWidth(1.15),
        2: FlexColumnWidth(1.6),
        3: FixedColumnWidth(122),
        4: FixedColumnWidth(74),
      },
      children: [
        TableRow(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
          ),
          children: [
            for (final label in [
              'Organization',
              'Category',
              'Location',
              'Status',
              'Action',
            ])
              cell(
                Semantics(
                  header: true,
                  child: Text(
                    label.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'Inter',
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.onSurfaceVariant,
                      letterSpacing: .65,
                    ),
                  ),
                ),
              ),
          ],
        ),
        for (final row in rows)
          TableRow(
            children: [
              cell(
                InkWell(
                  onTap: () => _details(row),
                  child: _OrganizationName(record: row),
                ),
              ),
              cell(
                Text(
                  _text(row, 'category'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              cell(
                Text(
                  _text(row, 'location'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              cell(
                Align(
                  alignment: Alignment.centerLeft,
                  child: _RegistryBadge(status: _text(row, 'status')),
                ),
              ),
              cell(Align(alignment: Alignment.centerRight, child: _menu(row))),
            ],
          ),
      ],
    );
  }

  Widget _compactRow(_Record row) => Column(
    children: [
      InkWell(
        onTap: () => _details(row),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _OrganizationName(record: row),
                    const SizedBox(height: 8),
                    Text(
                      '${_text(row, 'category')} · ${_text(row, 'location')}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    _RegistryBadge(status: _text(row, 'status')),
                  ],
                ),
              ),
              _menu(row),
            ],
          ),
        ),
      ),
      const Divider(height: 1),
    ],
  );
}

InputDecoration _input(
  BuildContext context, {
  String? label,
  String? hint,
  IconData? icon,
}) => InputDecoration(
  labelText: label,
  hintText: hint,
  prefixIcon: icon == null ? null : Icon(icon, size: 19),
  isDense: true,
  filled: true,
  fillColor: Theme.of(context).colorScheme.surface,
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
);

class _OrganizationName extends StatelessWidget {
  const _OrganizationName({required this.record});
  final _Record record;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            Icons.apartment_outlined,
            color: theme.colorScheme.onPrimaryContainer,
            size: 20,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            _text(record, 'name'),
            style: theme.textTheme.titleSmall,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _RegistryBadge extends StatelessWidget {
  const _RegistryBadge({this.status, this.label});
  final String? status;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground) = switch (status) {
      'published' => (colors.primaryContainer, colors.onPrimaryContainer),
      'unpublished' => (colors.secondaryContainer, colors.onSecondaryContainer),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          label ?? _statusLabel(status!),
          style: theme.textTheme.labelSmall?.copyWith(color: foreground),
        ),
      ),
    );
  }
}

class _OrganizationDetails extends StatefulWidget {
  const _OrganizationDetails({
    required this.record,
    required this.loadRepresentatives,
    required this.loadPublicProfile,
  });
  final _Record record;
  final Future<List<_Record>> Function() loadRepresentatives;
  final Future<_Record?> Function()? loadPublicProfile;

  @override
  State<_OrganizationDetails> createState() => _OrganizationDetailsState();
}

class _OrganizationDetailsState extends State<_OrganizationDetails> {
  late Future<List<_Record>> _representatives;
  Future<_Record?>? _publicProfile;

  @override
  void initState() {
    super.initState();
    _representatives = widget.loadRepresentatives();
    _publicProfile = widget.loadPublicProfile?.call();
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final theme = KaisaTypography.homeTheme(context);
    return VerificationReviewDialog(
      title: _text(record, 'name'),
      subtitle: 'Official organization record',
      icon: Icons.apartment_outlined,
      width: 760,
      onClose: () => Navigator.pop(context),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _RegistryBadge(status: _text(record, 'status')),
          const SizedBox(height: 8),
          _RegistryColumns(
            children: [
              _DetailField('Organization ID', _text(record, 'id')),
              _DetailField('Category', _text(record, 'category')),
              _DetailField(
                'Publication status',
                _statusLabel(_text(record, 'status')),
              ),
              _DetailField('Location', _text(record, 'location')),
            ],
          ),
          _DetailField('Description', _text(record, 'description')),
          _DetailField('Mission', _text(record, 'mission')),
          if (widget.loadPublicProfile != null) ...[
            const SizedBox(height: 20),
            Text(
              'Published organization profile',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            FutureBuilder<_Record?>(
              future: _publicProfile,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.hasError) {
                  return Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('Unable to load the published profile.'),
                      TextButton(
                        onPressed: () => setState(
                          () =>
                              _publicProfile = widget.loadPublicProfile?.call(),
                        ),
                        child: const Text('Retry'),
                      ),
                    ],
                  );
                }
                final profile = snapshot.data;
                if (profile == null) {
                  return const Text(
                    'The public profile uses the official registry information.',
                  );
                }
                return _PublishedProfileDetails(
                  official: record,
                  profile: profile,
                );
              },
            ),
          ],
          const SizedBox(height: 20),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: theme.colorScheme.primary, width: 4),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Text(
                'Authorized representative',
                style: theme.textTheme.titleLarge,
              ),
            ),
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<_Record>>(
            future: _representatives,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    const Text('Unable to load representative details.'),
                    TextButton(
                      onPressed: () => setState(
                        () => _representatives = widget.loadRepresentatives(),
                      ),
                      child: const Text('Retry'),
                    ),
                  ],
                );
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final rows = snapshot.data ?? [];
              if (rows.isEmpty) {
                return const VerificationNotice(
                  'Use Admin Assignments to appoint a representative for this organization.',
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (rows.length > 1)
                    const VerificationNotice(
                      'Multiple approved administrators found. Review Admin Assignments.',
                    ),
                  for (final person in rows) ...[
                    _RegistryColumns(
                      children: [
                        _DetailField(
                          'Representative name',
                          _text(person, 'name'),
                        ),
                        _DetailField(
                          'Private account email',
                          _text(person, 'email'),
                        ),
                        _DetailField(
                          'Resident access tier',
                          'Tier ${_text(person, 'tier', fallback: '—')}',
                        ),
                        _DetailField(
                          'Appointment date',
                          _date(context, person['reviewed_at']),
                        ),
                      ],
                    ),
                    _DetailField(
                      'Workspace eligibility',
                      _text(person, 'access_status'),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    'Representative information is private to the LGU workspace. The Organization Admin manages public contact details.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PublishedProfileDetails extends StatelessWidget {
  const _PublishedProfileDetails({
    required this.official,
    required this.profile,
  });

  final _Record official;
  final _Record profile;

  @override
  Widget build(BuildContext context) {
    final goals = (profile['sdg_goals'] as List? ?? []).whereType<num>().join(
      ', ',
    );
    final gallery = (profile['gallery_images'] as List? ?? [])
        .whereType<String>();
    final media = [
      if (profile['logo_image'] case final String logo when logo.isNotEmpty)
        ('Public logo', logo),
      if (profile['cover_image'] case final String cover when cover.isNotEmpty)
        ('Public cover', cover),
      for (final photo in gallery) ('Gallery photo', photo),
    ];
    String publicText(String key) => profile['public_$key'] == null
        ? _text(official, key)
        : _text(profile, 'public_$key');

    return VerificationPanel(
      tinted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DetailField('Public description', publicText('description')),
          _DetailField('Public mission', publicText('mission')),
          _DetailField('Vision', _text(profile, 'vision')),
          _RegistryColumns(
            children: [
              _DetailField('Public office location', publicText('location')),
              _DetailField('Public contact email', publicText('contact_email')),
              _DetailField('Office hours', _text(profile, 'office_hours')),
              _DetailField('Website', _text(profile, 'website')),
            ],
          ),
          if (goals.isNotEmpty) _DetailField('SDG alignment', goals),
          if (media.isNotEmpty) ...[
            const SizedBox(height: 9),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final (label, image) in media)
                  Tooltip(
                    message: label,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: SizedBox(
                        width: 84,
                        height: 56,
                        child: OrganizationImage(
                          reference: image,
                          icon: Icons.photo_outlined,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        SelectableText(value),
        const SizedBox(height: 9),
        const Divider(height: 1),
      ],
    );
  }
}

class _RegistryColumns extends StatelessWidget {
  const _RegistryColumns({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth >= 530
          ? (bounds.maxWidth - 18) / 2
          : bounds.maxWidth;
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.start,
        spacing: 18,
        runSpacing: 4,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _RegistrationDialog extends StatefulWidget {
  const _RegistrationDialog({
    this.record,
    required this.categories,
    required this.save,
  });
  final _Record? record;
  final List<String> categories;
  final Future<void> Function(_Record) save;
  @override
  State<_RegistrationDialog> createState() => _RegistrationDialogState();
}

class _RegistrationDialogState extends State<_RegistrationDialog> {
  static const _custom = 'Enter another category…';
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _categoryText = TextEditingController();
  final _description = TextEditingController();
  final _mission = TextEditingController();
  final _location = TextEditingController();
  String? _category;
  bool _publish = false;
  bool _confirmed = false;
  bool _saving = false;
  String? _error;

  List<String> get _categories => {
    'Community',
    'Youth & Education',
    'Disaster & Relief',
    'Health & Civic',
    ...widget.categories.where(
      (value) => value != 'Not provided' && value != _custom,
    ),
    if ((_category ?? '').isNotEmpty && _category != _custom) _category!,
  }.toList();

  @override
  void initState() {
    super.initState();
    final record = widget.record;
    if (record == null) return;
    _name.text = _text(record, 'name', fallback: '');
    _category = _text(record, 'category', fallback: '');
    if (_category!.isEmpty) _category = null;
    _description.text = _text(record, 'description', fallback: '');
    _mission.text = _text(record, 'mission', fallback: '');
    _location.text = _text(record, 'location', fallback: '');
    _publish = record['status'] == 'published';
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _categoryText,
      _description,
      _mission,
      _location,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save({
        'p_name': _name.text.trim(),
        'p_category': _category == _custom
            ? _categoryText.text.trim()
            : _category,
        'p_description': _description.text.trim(),
        'p_mission': _mission.text.trim(),
        'p_location': _location.text.trim(),
        'p_contact_email': '',
        'p_publish': _publish,
        if (widget.record != null) 'p_id': widget.record!['id'],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _actionError(
          error,
          'Unable to save the organization. Please try again.',
        );
      });
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    int max, {
    String? hint,
    IconData? icon,
    int lines = 1,
  }) => TextFormField(
    controller: controller,
    readOnly: _saving,
    maxLength: max,
    maxLines: lines,
    decoration: _input(context, label: label, hint: hint, icon: icon),
    validator: (value) {
      final input = (value ?? '').trim();
      if (input.isEmpty) return 'Required';
      if (controller == _name && input.length < 3) {
        return 'Enter at least 3 characters';
      }
      return null;
    },
  );

  @override
  Widget build(BuildContext context) {
    final editing = widget.record != null;
    void close() {
      if (!_saving) Navigator.pop(context);
    }

    return PopScope(
      canPop: !_saving,
      child: VerificationReviewDialog(
        title: editing ? 'Edit organization' : 'Register organization',
        subtitle:
            'Maintain the official organization record. Administrator appointments are handled in Admin Assignments.',

        icon: editing ? Icons.edit_outlined : Icons.apartment_outlined,
        width: 730,
        onClose: close,
        feedback: _error == null ? null : VerificationNotice(_error!),
        body: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _RegistryColumns(
                children: [
                  _field(
                    _name,
                    'Official organization name',
                    150,
                    hint: 'Enter the full registered name',
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _category,
                    isExpanded: true,
                    decoration: _input(context, label: 'Category'),
                    items: [
                      for (final value in [..._categories, _custom])
                        DropdownMenuItem(
                          value: value,
                          child: Text(value, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: _saving
                        ? null
                        : (value) => setState(() => _category = value),
                    validator: (value) =>
                        value == null ? 'Select a category' : null,
                  ),
                ],
              ),
              if (_category == _custom) ...[
                const SizedBox(height: 8),
                _field(_categoryText, 'Custom category', 100),
              ],
              const SizedBox(height: 10),
              _field(
                _location,
                'Location',
                250,
                hint: 'Street address, barangay, or district',
                icon: Icons.location_on_outlined,
              ),
              const SizedBox(height: 10),
              _field(
                _description,
                'Description',
                4000,
                hint: 'Summarize programs and community activities',
                lines: 3,
              ),
              const SizedBox(height: 10),
              _field(
                _mission,
                'Mission',
                4000,
                hint: 'Describe the organization’s civic purpose',
                lines: 3,
              ),
              if (!editing) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Publish immediately'),
                  subtitle: const Text(
                    'Published organizations appear in resident discovery.',
                  ),
                  value: _publish,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          _publish = value;
                          _confirmed = false;
                        }),
                ),
                if (_publish)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'I reviewed the organization information and authorize publication.',
                    ),
                    value: _confirmed,
                    onChanged: _saving
                        ? null
                        : (value) =>
                              setState(() => _confirmed = value ?? false),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: _saving ? null : close,
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving || (!editing && _publish && !_confirmed)
                ? null
                : _submit,
            child: Text(
              _saving
                  ? 'Saving…'
                  : editing
                  ? 'Save changes'
                  : _publish
                  ? 'Save and publish'
                  : 'Save draft',
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusDialog extends StatefulWidget {
  const _StatusDialog({
    required this.action,
    required this.name,
    required this.save,
  });
  final String action;
  final String name;
  final Future<void> Function(String) save;
  @override
  State<_StatusDialog> createState() => _StatusDialogState();
}

class _StatusDialogState extends State<_StatusDialog> {
  String? _code;
  final _reason = TextEditingController();
  bool _confirmed = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.save(decisionReason(_code!, _reason.text));
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _actionError(
          error,
          'Unable to change the organization status. Please try again.',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final explanation = switch (widget.action) {
      'Archive' =>
        'Archiving retains records and is final through this interface.',
      'Unpublish' =>
        'Unpublishing removes the organization from resident discovery and restricts workspace access. Resolve upcoming or ongoing published events first.',
      _ =>
        'Publishing makes the organization visible to residents and allows eligible assigned administrators to access its workspace.',
    };
    void close() {
      if (!_saving) Navigator.pop(context);
    }

    return PopScope(
      canPop: !_saving,
      child: VerificationReviewDialog(
        title: '${widget.action} organization',
        subtitle: widget.name,
        width: 530,
        icon: Icons.fact_check_outlined,
        onClose: close,
        feedback: _error == null ? null : VerificationNotice(_error!),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VerificationNotice(explanation),
            const SizedBox(height: 16),
            ActionReason(
              codes: widget.action == 'Publish'
                  ? const ['R01']
                  : const ['R05', 'R08'],
              value: _code,
              onChanged: (v) => setState(() => _code = v),
            ),
            if (_code == 'R10')
              TextField(
                controller: _reason,
                readOnly: _saving,
                maxLength: 1000,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                decoration: _input(context, label: 'Reason (required)'),
              ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _confirmed,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _confirmed = value ?? false),
              title: const Text(
                'I reviewed the impact and authorize this change.',
              ),
            ),
          ],
        ),
        actions: [
          OutlinedButton(
            onPressed: _saving ? null : close,
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed:
                _code == null ||
                    _saving ||
                    !_confirmed ||
                    _code == 'R10' && _reason.text.trim().length < 3
                ? null
                : _submit,
            child: Text(_saving ? 'Saving…' : widget.action),
          ),
        ],
      ),
    );
  }
}
