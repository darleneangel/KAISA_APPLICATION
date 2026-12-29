import '../../../core/widgets/action_reason.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../resident/widgets/kaisa_resident_design.dart';
import 'verification_review_design.dart';

typedef _Record = Map<String, dynamic>;

List<_Record> _rows(Object? value) =>
    (value as List).map((row) => _Record.from(row as Map)).toList();
String _str(_Record row, String key) => row[key]?.toString() ?? '';
String _label(String text) =>
    text.isEmpty ? 'Unknown' : text[0].toUpperCase() + text.substring(1);
String _error(Object error) => error is PostgrestException
    ? switch (error.code) {
        '42501' => 'Community Affairs administrator access is required.',
        'PGRST202' => 'The Admin Assignments database service is unavailable.',
        'P0001' || '22023' => error.message,
        _ => 'Request failed. Please retry.',
      }
    : 'Request failed. Please retry.';

String _normalized(String value) {
  var text = value.trim().toLowerCase();
  const accents = {
    'áàâäãå': 'a',
    'éèêë': 'e',
    'íìîï': 'i',
    'óòôöõ': 'o',
    'úùûü': 'u',
    'ñ': 'n',
    'ç': 'c',
  };
  for (final entry in accents.entries) {
    text = text.replaceAll(RegExp('[${entry.key}]'), entry.value);
  }
  return text
      .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
}

int _matchRank(List<String> fields, String query) {
  if (query.isEmpty) return 0;
  final normalized = fields.map(_normalized).toList();
  if (normalized.contains(query)) return 0;
  if (normalized.any((field) => field.startsWith(query))) return 1;
  if (normalized.any((field) => field.contains(query))) return 2;
  final text = normalized.join(' ');
  if (query.split(' ').every(text.contains)) return 3;
  return -1;
}

InputDecoration _input(
  String label, {
  IconData? icon,
  String? hint,
  Widget? suffix,
}) => InputDecoration(
  labelText: label,
  hintText: hint,
  prefixIcon: icon == null ? null : Icon(icon, size: 18),
  suffixIcon: suffix,
  isDense: true,
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
);

class AdminAssignmentsData {
  const AdminAssignmentsData();

  SupabaseClient get _client => Supabase.instance.client;

  Future<({List<Map<String, dynamic>> organizations, int pendingInvites})>
  workspace() async {
    final result = await _client.rpc<Map<String, dynamic>>(
      'kaisa_community_admin_assignments',
    );
    return (
      organizations: _rows(result['organizations']),
      pendingInvites: (result['pending_invites'] as num).toInt(),
    );
  }

  Future<List<Map<String, dynamic>>> candidates(String query) async => _rows(
    await _client.rpc(
      'kaisa_community_eligible_representatives',
      params: {'p_query': query},
    ),
  );

  Future<List<Map<String, dynamic>>> history(String id) async => _rows(
    await _client.rpc(
      'kaisa_community_assignment_history',
      params: {'p_organization_id': id},
    ),
  );

  Future<void> change({
    required String organizationId,
    required String? oldUserId,
    required String? newUserId,
    required String reason,
    required String? reference,
  }) async {
    await _client.rpc(
      'kaisa_community_change_org_admin',
      params: {
        'p_organization_id': organizationId,
        'p_old_user_id': oldUserId,
        'p_new_user_id': newUserId,
        'p_reason': reason,
        'p_reference': reference,
      },
    );
  }
}

class AdminAssignmentsPreviewPage extends CommunityAdminAssignmentsPage {
  const AdminAssignmentsPreviewPage({super.key});
}

class CommunityAdminAssignmentsPage extends StatefulWidget {
  const CommunityAdminAssignmentsPage({
    super.key,
    this.data = const AdminAssignmentsData(),
  });
  final AdminAssignmentsData data;

  @override
  State<CommunityAdminAssignmentsPage> createState() =>
      _CommunityAdminAssignmentsPageState();
}

class _CommunityAdminAssignmentsPageState
    extends State<CommunityAdminAssignmentsPage> {
  static const _filters = [
    'All',
    'Assigned',
    'Unassigned',
    'draft',
    'published',
    'unpublished',
    'archived',
  ];
  final _search = TextEditingController();
  List<_Record> _organizations = [];
  bool _loading = true;
  String? _failure;
  String _filter = 'All';
  int _pendingInvites = 0;

  List<_Record> _admins(_Record org) => _rows(org['admins']);
  bool _appointable(_Record org) =>
      ['draft', 'published'].contains(org['status']);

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
    setState(() {
      _loading = true;
      _failure = null;
    });
    try {
      final result = await widget.data.workspace();
      if (!mounted) return;
      setState(() {
        _organizations = result.organizations;
        _pendingInvites = result.pendingInvites;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _organizations = [];
        _pendingInvites = 0;
        _failure = _error(error);
        _loading = false;
      });
    }
  }

  Future<void> _change(_Record org, {_Record? old, bool revoke = false}) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _AssignmentDialog(
        data: widget.data,
        org: org,
        old: old,
        revoke: revoke,
      ),
    );
    if (!mounted || result != true) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Administrative assignment updated.')),
    );
    await _load();
  }

  void _history(_Record org) {
    showDialog<void>(
      context: context,
      builder: (_) => _HistoryDialog(data: widget.data, org: org),
    );
  }

  List<_Record> _visible() {
    final query = _normalized(_search.text);
    final matches = <(_Record, int)>[];
    for (final organization in _organizations) {
      final admins = _admins(organization);
      final included = switch (_filter) {
        'All' => true,
        'Assigned' => admins.isNotEmpty,
        'Unassigned' => admins.isEmpty,
        _ => organization['status'] == _filter,
      };
      if (!included) continue;
      final rank = _matchRank([
        _str(organization, 'name'),
        _str(organization, 'id'),
        for (final admin in admins) ...[_str(admin, 'name'), _str(admin, 'id')],
      ], query);
      if (rank >= 0) matches.add((organization, rank));
    }
    matches.sort((a, b) {
      final rank = a.$2.compareTo(b.$2);
      return rank != 0
          ? rank
          : _normalized(
              _str(a.$1, 'name'),
            ).compareTo(_normalized(_str(b.$1, 'name')));
    });
    return matches.map((match) => match.$1).toList();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: KaisaTypography.homeTheme(context),
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final compact = bounds.maxWidth < 640;
              return ListView(
                padding: EdgeInsets.fromLTRB(
                  compact ? 14 : 28,
                  24,
                  compact ? 14 : 28,
                  32,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1600),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.end,
                            spacing: 20,
                            runSpacing: 12,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'KAISA / ORGANIZATION MANAGEMENT',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.primary,
                                      letterSpacing: 1,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Admin Assignments',
                                    style: compact
                                        ? theme.textTheme.headlineMedium
                                        : theme.textTheme.headlineLarge,
                                  ),
                                  const SizedBox(height: 4),
                                  const Text(
                                    'Appoint authorized representatives and manage organization administrative access.',
                                  ),
                                ],
                              ),
                              OutlinedButton.icon(
                                onPressed: _loading ? null : _load,
                                icon: const Icon(Icons.refresh, size: 18),
                                label: const Text('Refresh'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 24),
                          if (_loading)
                            const LinearProgressIndicator()
                          else if (_failure != null)
                            VerificationPanel(
                              child: Column(
                                children: [
                                  Text(_failure!),
                                  const SizedBox(height: 8),
                                  OutlinedButton(
                                    onPressed: _load,
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            )
                          else ...[
                            _metrics(context),
                            if (_pendingInvites > 0) ...[
                              const SizedBox(height: 16),
                              const VerificationNotice(
                                'Legacy Admin invitations await review. Coordinate with the authorized administrator.',
                              ),
                            ],
                            const SizedBox(height: 24),
                            _directory(context),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    ),
  );

  Widget _metrics(BuildContext context) {
    final theme = Theme.of(context);
    final stats = [
      ('Organization records', _organizations.length, Icons.apartment_outlined),
      (
        'Assigned organizations',
        _organizations.where((org) => _admins(org).isNotEmpty).length,
        Icons.verified_user_outlined,
      ),
      (
        'Awaiting appointment',
        _organizations
            .where((org) => _appointable(org) && _admins(org).isEmpty)
            .length,
        Icons.person_add_alt_1_outlined,
      ),
      ('Pending Admin invitations', _pendingInvites, Icons.mail_outline),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        final columns = bounds.maxWidth >= 820
            ? 4
            : bounds.maxWidth >= 340
            ? 2
            : 1;
        const gap = 12.0;
        final width = (bounds.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (index, (label, count, icon)) in stats.indexed)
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
                            padding: const EdgeInsets.fromLTRB(12, 11, 10, 12),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '$count',
                                        style: KaisaTypography.metric(
                                          theme.textTheme.headlineMedium!
                                              .copyWith(fontSize: 29),
                                        ),
                                      ),
                                      Text(
                                        label,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 4),
                                _IconTile(icon, gold: index.isOdd),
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
    final visible = _visible();
    return VerificationPanel(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Organization representatives',
                  style: theme.textTheme.titleLarge,
                ),
                Text(
                  '${visible.length} matching organizations',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 13),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: _input(
                          'Search organization, representative, or UUID',
                          icon: Icons.search,
                          suffix: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  onPressed: () => setState(_search.clear),
                                  icon: const Icon(Icons.close, size: 18),
                                  tooltip: 'Clear search',
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    PopupMenuButton<String>(
                      tooltip: 'Filter organizations',
                      initialValue: _filter,
                      onSelected: (value) => setState(() => _filter = value),
                      itemBuilder: (_) => [
                        for (final option in _filters)
                          PopupMenuItem(
                            value: option,
                            child: Text(_label(option)),
                          ),
                      ],
                      child: _StatusChip(_filter, icon: Icons.tune),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.all(22),
              child: Center(
                child: Text(
                  _organizations.isEmpty
                      ? 'No organizations are registered.'
                      : 'No matching organizations.',
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, bounds) => bounds.maxWidth >= 960
                  ? _table(context, visible)
                  : Column(
                      children: [
                        for (final org in visible) _compactRow(context, org),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _table(BuildContext context, List<_Record> rows) {
    final theme = Theme.of(context);
    Widget cell(Widget child) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: child,
    );
    return Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const {
        0: FlexColumnWidth(1.5),
        1: FixedColumnWidth(154),
        2: FlexColumnWidth(1.2),
        3: FixedColumnWidth(330),
      },
      border: TableBorder(
        horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      children: [
        TableRow(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
          ),
          children: [
            for (final label in [
              'Organization',
              'Status',
              'Admin memberships',
              'Actions',
            ])
              cell(
                Semantics(
                  header: true,
                  child: Text(
                    label.toUpperCase(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'Inter',
                      fontWeight: FontWeight.w600,
                      letterSpacing: .7,
                    ),
                  ),
                ),
              ),
          ],
        ),
        for (final org in rows)
          TableRow(
            children: [
              cell(_name(context, org)),
              cell(
                Align(
                  alignment: Alignment.centerLeft,
                  child: _StatusChip(_str(org, 'status')),
                ),
              ),
              cell(_members(context, org)),
              cell(_actions(org, desktop: true)),
            ],
          ),
      ],
    );
  }

  Widget _compactRow(BuildContext context, _Record org) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _name(context, org),
            const SizedBox(height: 7),
            _StatusChip(_str(org, 'status')),
            const SizedBox(height: 7),
            _members(context, org),
            const SizedBox(height: 7),
            _actions(org),
          ],
        ),
      ),
      const Divider(height: 1),
    ],
  );

  Widget _name(BuildContext context, _Record org) => Row(
    children: [
      const _IconTile(Icons.apartment_outlined),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          _str(org, 'name'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ),
    ],
  );

  Widget _members(BuildContext context, _Record org) {
    final admins = _admins(org);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (admins.isEmpty) const Text('No administrator assigned'),
        for (final admin in admins)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(
              _str(admin, 'name'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        if (admins.length > 1)
          const Text('Resolve multiple assignments before replacing.'),
        if (org['status'] != 'published')
          Text(
            'Workspace access inactive',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
  }

  Widget _actions(_Record org, {bool desktop = false}) {
    final admins = _admins(org);
    final buttons = <Widget>[
      if (admins.isEmpty && _appointable(org))
        OutlinedButton.icon(
          onPressed: () => _change(org),
          icon: const Icon(Icons.person_add_alt_1, size: 16),
          label: const Text('Assign administrator'),
        ),
      if (admins.length == 1 && _appointable(org))
        OutlinedButton(
          onPressed: () => _change(org, old: admins.single),
          child: const Text('Replace'),
        ),
      if (admins.length == 1)
        TextButton(
          onPressed: () => _change(org, old: admins.single, revoke: true),
          child: const Text('Revoke'),
        ),
      if (admins.length > 1)
        PopupMenuButton<_Record>(
          tooltip: 'Revoke administrator',
          onSelected: (admin) => _change(org, old: admin, revoke: true),
          itemBuilder: (_) => [
            for (final admin in admins)
              PopupMenuItem(
                value: admin,
                child: Text('Revoke ${_str(admin, 'name')}'),
              ),
          ],
          child: const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Revoke administrator'),
          ),
        ),
    ];
    final history = IconButton(
      tooltip: 'Assignment history',
      onPressed: () => _history(org),
      icon: const Icon(Icons.history, size: 20),
    );
    if (!desktop) {
      return Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [...buttons, history],
      );
    }
    // Keep history at the end of the action row independently of button widths.
    return Row(
      children: [
        Expanded(
          child: Wrap(
            spacing: 4,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: buttons,
          ),
        ),
        const SizedBox(width: 4),
        history,
      ],
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile(this.icon, {this.gold = false});
  final IconData icon;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return Container(
      width: 35,
      height: 35,
      decoration: BoxDecoration(
        color: gold ? color.secondaryContainer : color.primaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        icon,
        size: 19,
        color: gold ? color.onSecondaryContainer : color.onPrimaryContainer,
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status, {this.icon});
  final String status;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground) = switch (status) {
      'published' ||
      'Assigned' => (colors.primaryContainer, colors.onPrimaryContainer),
      'unpublished' ||
      'Unassigned' ||
      'draft' => (colors.secondaryContainer, colors.onSecondaryContainer),
      _ => (colors.surfaceContainerHighest, colors.onSurfaceVariant),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(icon == null ? 999 : 8),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 9,
          vertical: icon == null ? 4 : 10,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 17, color: foreground),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                _label(status),
                style: theme.textTheme.labelSmall?.copyWith(color: foreground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AssignmentDialog extends StatefulWidget {
  const _AssignmentDialog({
    required this.data,
    required this.org,
    required this.old,
    required this.revoke,
  });
  final AdminAssignmentsData data;
  final _Record org;
  final _Record? old;
  final bool revoke;

  @override
  State<_AssignmentDialog> createState() => _AssignmentDialogState();
}

class _AssignmentDialogState extends State<_AssignmentDialog> {
  static const _other = 'R10';
  static const _reasons = ['R01', 'R08', _other];
  final _form = GlobalKey<FormState>();
  final _query = TextEditingController();
  final _reason = TextEditingController();
  final _reference = TextEditingController();
  Timer? _debounce;
  int _request = 0;
  List<_Record> _candidates = [];
  _Record? _selected;
  String? _preset;
  bool _confirmed = false;
  bool _busy = false;
  bool _searching = false;
  bool _searched = false;
  String? _searchError;
  String? _saveError;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _reason.dispose();
    _reference.dispose();
    super.dispose();
  }

  String get _queryText => _query.text.trim().replaceAll(RegExp(r'\s+'), ' ');

  void _queryChanged(String _) {
    _debounce?.cancel();
    _request++;
    setState(() {
      _selected = null;
      _candidates = [];
      _searched = false;
      _searching = false;
      _searchError = null;
    });
    if (_queryText.length >= 3) {
      _debounce = Timer(const Duration(milliseconds: 350), _find);
    }
  }

  Future<void> _find() async {
    if (_busy) return;
    _debounce?.cancel();
    final token = ++_request;
    final query = _queryText;
    if (query.length < 3 || query.length > 150) {
      setState(() => _searchError = 'Enter 3 to 150 characters.');
      return;
    }
    setState(() {
      _selected = null;
      _candidates = [];
      _searched = false;
      _searching = true;
      _searchError = null;
    });
    final terms =
        query.split(' ').where((term) => term.length >= 3).toSet().toList()
          ..sort((a, b) => b.length.compareTo(a.length));
    try {
      final searchTerms = [query, if (query.contains(' ')) ...terms.take(2)];
      final results = await Future.wait(
        searchTerms.map(widget.data.candidates),
      );
      if (!mounted || token != _request) return;
      final found = <String, (_Record, int)>{};
      for (final candidate in results.expand((rows) => rows)) {
        final id = _str(candidate, 'id');
        if (id.isEmpty || id == widget.old?['id']) continue;
        final rank = _matchRank([
          _str(candidate, 'name'),
          _str(candidate, 'email'),
          id,
        ], _normalized(query));
        if (rank >= 0) found[id] = (candidate, rank);
      }
      final ranked = found.values.toList()
        ..sort((a, b) {
          final rank = a.$2.compareTo(b.$2);
          return rank == 0
              ? _str(a.$1, 'name').compareTo(_str(b.$1, 'name'))
              : rank;
        });
      setState(() {
        _candidates = ranked.map((entry) => entry.$1).toList();
        _searched = true;
        _searching = false;
      });
    } catch (error) {
      if (!mounted || token != _request) return;
      setState(() {
        _searchError = _error(error);
        _searching = false;
      });
    }
  }

  Future<void> _save() async {
    if (_busy || _searching || !_form.currentState!.validate()) return;
    if (!_confirmed || (!widget.revoke && _selected == null)) {
      setState(
        () => _saveError = widget.revoke
            ? 'Confirm the revocation to continue.'
            : 'Select an eligible resident and confirm the appointment.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      await widget.data.change(
        organizationId: _str(widget.org, 'id'),
        oldUserId: widget.old?['id'] as String?,
        newUserId: widget.revoke ? null : _str(_selected!, 'id'),
        reason: decisionReason(_preset!, _reason.text),
        reference: widget.revoke ? null : _reference.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saveError = _error(error);
        _busy = false;
      });
    }
  }

  Widget _searchControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      LayoutBuilder(
        builder: (context, bounds) {
          final field = TextField(
            controller: _query,
            enabled: !_busy,
            onChanged: _queryChanged,
            onSubmitted: (_) => _find(),
            textInputAction: TextInputAction.search,
            decoration: _input(
              'Search eligible residents',
              icon: Icons.search,
              hint: 'Name, registered email, or UUID',
            ),
          );
          final button = OutlinedButton(
            onPressed: _busy || _searching ? null : _find,
            child: const Text('Search verified residents'),
          );
          if (bounds.maxWidth >= 525) {
            return Row(
              children: [
                Expanded(child: field),
                const SizedBox(width: 8),
                button,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [field, const SizedBox(height: 8), button],
          );
        },
      ),
      const SizedBox(height: 6),
      const Text(
        'Search eligible Tier 2 residents by name, registered email, or UUID.',
      ),
      if (_searching)
        const Padding(
          padding: EdgeInsets.only(top: 10),
          child: LinearProgressIndicator(),
        ),
      if (_searchError != null) VerificationNotice(_searchError!),
      if (_searched && _candidates.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'No eligible residents found. Try a full name, email, or UUID.',
          ),
        ),
      if (_candidates.isNotEmpty) ...[
        const SizedBox(height: 8),
        VerificationPanel(
          padding: EdgeInsets.zero,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              primary: false,
              shrinkWrap: true,
              itemCount: _candidates.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final candidate = _candidates[index];
                final selected = _selected?['id'] == candidate['id'];
                return ListTile(
                  selected: selected,
                  leading: Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  title: Text(_str(candidate, 'name')),
                  subtitle: Text(
                    [
                      _str(candidate, 'email'),
                      _str(candidate, 'barangay'),
                      _str(candidate, 'id'),
                    ].where((value) => value.isNotEmpty).join('\n'),
                  ),
                  onTap: _busy
                      ? null
                      : () => setState(() => _selected = candidate),
                );
              },
            ),
          ),
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final revoking = widget.revoke;
    final replacing = widget.old != null && !revoking;
    void close() {
      if (!_busy) Navigator.pop(context);
    }

    return PopScope(
      canPop: !_busy,
      child: VerificationReviewDialog(
        title: revoking
            ? 'Revoke administrator'
            : replacing
            ? 'Replace administrator'
            : 'Assign administrator',
        subtitle: _str(widget.org, 'name'),
        icon: revoking
            ? Icons.person_remove_outlined
            : Icons.person_add_alt_1_outlined,
        width: 650,
        onClose: close,
        feedback: _saveError == null ? null : VerificationNotice(_saveError!),
        body: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.old != null) ...[
                VerificationNotice(
                  'Current administrator: ${_str(widget.old!, 'name')}. The former administrator becomes an approved member. This removes their staff grants and cancels their pending invitations for this organization.',
                ),
                const SizedBox(height: 14),
              ],
              if (!revoking) ...[
                _searchControls(),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _reference,
                  readOnly: _busy,
                  maxLength: 250,
                  decoration: _input(
                    'Authorization evidence reference',
                    hint: 'Memorandum, resolution, or endorsement reference',
                  ),
                  validator: (value) => (value ?? '').trim().length < 3
                      ? 'Enter an evidence reference.'
                      : null,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _preset,
                  hint: const Text('Select a reason'),
                  decoration: _input('Appointment reason'),
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _preset = value),
                  items: [
                    for (final reason in _reasons)
                      DropdownMenuItem(
                        value: reason,
                        child: Text(reasonLabel(reason)),
                      ),
                  ],
                  validator: (value) =>
                      value == null ? 'Select an appointment reason.' : null,
                ),
              ],
              if (!revoking && _preset != null)
                ReasonDefinition(code: _preset!),
              if (revoking)
                ActionReason(
                  codes: const ['R05', 'R08'],
                  value: _preset,
                  enabled: !_busy,
                  onChanged: (v) => setState(() => _preset = v),
                ),
              if (_preset == _other) ...[
                if (!revoking) const SizedBox(height: 12),
                TextFormField(
                  controller: _reason,
                  onChanged: (_) => setState(() {}),
                  readOnly: _busy,
                  maxLength: 1000,
                  maxLines: 3,
                  decoration: _input('Reason'),
                  validator: (value) => (value ?? '').trim().length < 3
                      ? 'Enter a reason of at least 3 characters.'
                      : null,
                ),
              ],
              const SizedBox(height: 14),
              VerificationPanel(
                tinted: true,
                padding: EdgeInsets.zero,
                child: CheckboxListTile(
                  value: _confirmed,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _confirmed = value ?? false),
                  title: Text(
                    revoking
                        ? 'I confirm this removal of administrative authority.'
                        : 'I have reviewed the evidence and confirmed the resident’s authority.',
                  ),
                ),
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
            ],
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: _busy ? null : close,
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed:
                _busy ||
                    _searching ||
                    !_confirmed ||
                    _preset == null ||
                    ((_preset == _other) && _reason.text.trim().length < 3)
                ? null
                : _save,
            child: Text(
              _busy
                  ? 'Saving…'
                  : revoking
                  ? 'Confirm revocation'
                  : 'Confirm appointment',
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog({required this.data, required this.org});
  final AdminAssignmentsData data;
  final _Record org;

  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  late Future<List<_Record>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<_Record>> _load() => widget.data.history(_str(widget.org, 'id'));

  @override
  Widget build(BuildContext context) => VerificationReviewDialog(
    title: 'Assignment history',
    subtitle: _str(widget.org, 'name'),
    icon: Icons.history,
    width: 620,
    onClose: () => Navigator.pop(context),
    body: FutureBuilder<List<_Record>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const LinearProgressIndicator();
        }
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              VerificationNotice(_error(snapshot.error!)),
              TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Retry'),
              ),
            ],
          );
        }
        final records = snapshot.data ?? [];
        if (records.isEmpty) {
          return const Text('No recorded assignment changes yet.');
        }
        return Column(
          children: [
            for (final record in records)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${_label(_str(record, 'action'))} · ${_str(record, 'name')}',
                ),
                subtitle: Text(
                  [
                    '${record['previous_role'] ?? 'None'} → ${_str(record, 'new_role')}',
                    _str(record, 'reason'),
                    'Reference: ${record['authorization_reference'] ?? '—'}',
                    _str(record, 'created_at'),
                    'Reviewer: ${_str(record, 'performed_by')}',
                  ].join('\n'),
                ),
              ),
          ],
        );
      },
    ),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
