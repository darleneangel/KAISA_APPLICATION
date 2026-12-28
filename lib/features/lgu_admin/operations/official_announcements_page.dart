import '../../../core/widgets/action_reason.dart';
import '../../../core/search/search_query.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/database_reconciler.dart';
import 'operations_announcement_model.dart';
import 'operations_announcement_service.dart';

class OfficialAnnouncementsPage extends StatefulWidget {
  const OfficialAnnouncementsPage({super.key, this.announcementService});
  final OperationsAnnouncementService? announcementService;
  @override
  State<OfficialAnnouncementsPage> createState() =>
      _OfficialAnnouncementsPageState();
}

class _OfficialAnnouncementsPageState extends State<OfficialAnnouncementsPage> {
  static const green = Color(0xff00492c);
  late final service =
      widget.announcementService ?? OperationsAnnouncementService.instance;
  DatabaseReconciler? _reconciler;
  final directorySearch = TextEditingController();
  final historySearch = TextEditingController();
  int _request = 0;
  List<OperationsAnnouncement> rows = [];
  List<Map<String, dynamic>> history = [];
  bool loading = true, failed = false, busy = false;
  String query = '', filter = 'all', historyQuery = '', historyAction = '';
  DateTimeRange? historyRange;
  int historyPage = 0;
  int tab = 0;
  @override
  void initState() {
    super.initState();
    load();
    if (widget.announcementService == null) {
      _reconciler = DatabaseReconciler(
        client: Supabase.instance.client,
        tables: const {},
        visible: () => mounted && (ModalRoute.isCurrentOf(context) ?? true),
        refresh: () async {
          if (!busy && !loading) await load(background: true);
        },
      );
    }
  }

  @override
  void dispose() {
    _reconciler?.dispose();
    directorySearch.dispose();
    historySearch.dispose();
    super.dispose();
  }

  Future<void> load({bool background = false}) async {
    final request = ++_request;
    if (!background) {
      setState(() {
        loading = true;
        failed = false;
      });
    }
    try {
      final (a, h) = await (service.list(), service.history()).wait;
      if (!mounted || request != _request) return;
      setState(() {
        rows = a;
        history = h;
        loading = false;
        failed = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        failed = true;
        loading = false;
      });
    }
  }

  String displayDate(dynamic value) {
    final d = DateTime.tryParse(
      '$value',
    )?.toUtc().add(const Duration(hours: 8));
    if (d == null) return 'Unavailable';
    const months = <String>[
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final hour = d.hour == 0 ? 12 : (d.hour > 12 ? d.hour - 12 : d.hour);
    final minute = d.minute.toString().padLeft(2, '0');
    return '${months[d.month - 1]} ${d.day}, ${d.year} $hour:$minute ${d.hour >= 12 ? 'PM' : 'AM'}';
  }

  void message(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  Future<String?> save(
    String action, {
    OperationsAnnouncement? existing,
    String? title,
    String? body,
    String? category,
    String? priority,
    String? reason,
  }) async {
    if (busy) return 'An announcement action is already in progress.';
    setState(() => busy = true);
    try {
      await service.manage(
        action,
        existing: existing,
        title: title,
        body: body,
        category: category,
        priority: priority,
        reason: reason,
      );
      return null;
    } on PostgrestException catch (e) {
      return switch (e.code) {
        '42501' => 'You do not have permission for this action.',
        '40001' =>
          'This announcement changed. Close the form and refresh before editing again.',
        '22023' =>
          'The server rejected the announcement details. Review the fields and try again.',
        _ => 'The announcement could not be saved.',
      };
    } catch (_) {
      return 'The save could not be confirmed. Check the directory before retrying.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> compose([OperationsAnnouncement? a]) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Composer(
        existing: a,
        persist: (fields) => save(
          a == null ? 'create' : 'update',
          existing: a,
          title: fields['title'],
          body: fields['body'],
          category: fields['category'],
          priority: fields['priority'],
          reason: fields['reason'],
        ),
      ),
    );
    if (!mounted || saved != true) return;
    message(a == null ? 'Draft saved.' : 'Announcement updated.');
    await load();
  }

  Future<void> transition(OperationsAnnouncement a, String action) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _ReasonDialog(action: action, title: a.title),
    );
    if (!mounted || reason == null) return;
    final error = await save(action, existing: a, reason: reason);
    if (!mounted) return;
    message(
      error ??
          (action == 'publish'
              ? 'Announcement published.'
              : 'Announcement archived.'),
    );
    if (error == null) await load();
  }

  Widget panel(Widget child) => Card(
    elevation: 0,
    margin: EdgeInsets.zero,
    color: Theme.of(context).colorScheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xffdde8e0)),
    ),
    child: Padding(padding: const EdgeInsets.all(18), child: child),
  );
  Widget metric(String title, int count, IconData icon, Color accent) =>
      Container(
        height: 104,
        clipBehavior: Clip.antiAlias,
        padding: EdgeInsets.zero,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xffdce6df)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          children: [
            Container(height: 3, color: accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 12, 9),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xff66736c),
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '$count',
                            style: const TextStyle(
                              fontSize: 25,
                              fontWeight: FontWeight.w700,
                              color: green,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(icon, size: 20, color: accent),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
  Widget badge(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .12),
      border: Border.all(color: color.withValues(alpha: .35)),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
    ),
  );

  Widget announcementEntry(OperationsAnnouncement a) {
    final statusColor = a.status == 'published'
        ? const Color(0xff16834b)
        : a.status == 'draft'
        ? const Color(0xffa56b00)
        : const Color(0xff66736c);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xffdce6df)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ResponsiveToolbar(
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 5,
                  children: [
                    badge(_actionLabel(a.status), statusColor),
                    badge(
                      _actionLabel(a.priority),
                      a.priority == 'general'
                          ? const Color(0xff66736c)
                          : const Color(0xff7b5c00),
                    ),
                    Text(
                      a.category,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xff66736c),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 4,
                  children: [
                    OutlinedButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => _ViewDialog(announcement: a),
                      ),
                      child: const Text('View'),
                    ),
                    if (a.status == 'draft' ||
                        (a.status == 'published' && service.canPublish))
                      OutlinedButton(
                        onPressed: busy ? null : () => compose(a),
                        child: const Text('Edit'),
                      ),
                    if (a.status == 'draft')
                      OutlinedButton(
                        onPressed: busy || !service.canPublish
                            ? null
                            : () => transition(a, 'publish'),
                        child: const Text('Publish'),
                      ),
                    if (a.status == 'draft' ||
                        (a.status == 'published' && service.canPublish))
                      OutlinedButton(
                        onPressed: busy ? null : () => transition(a, 'archive'),
                        child: const Text('Archive'),
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              a.title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: green,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              a.body,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, height: 1.35),
            ),
            const Divider(height: 20),
            Text(
              'Updated ${displayDate(a.updatedAt.toIso8601String())}  •  Version ${a.version}',
              style: const TextStyle(fontSize: 11, color: Color(0xff66736c)),
            ),
          ],
        ),
      ),
    );
  }

  Widget directoryTabs() => Row(
    children: [
      FilledButton.icon(
        onPressed: () => setState(() => tab = 0),
        icon: const Icon(Icons.folder_open_outlined, size: 17),
        label: const Text('Directory'),
        style: FilledButton.styleFrom(
          backgroundColor: tab == 0 ? green : const Color(0xffeef3ef),
          foregroundColor: tab == 0 ? Colors.white : green,
          elevation: 0,
        ),
      ),
      const SizedBox(width: 8),
      FilledButton.icon(
        onPressed: () => setState(() => tab = 1),
        icon: const Icon(Icons.history, size: 17),
        label: const Text('History'),
        style: FilledButton.styleFrom(
          backgroundColor: tab == 1 ? green : const Color(0xffeef3ef),
          foregroundColor: tab == 1 ? Colors.white : green,
          elevation: 0,
        ),
      ),
    ],
  );

  String _actionLabel(dynamic value) {
    final raw = '$value'.replaceAll('_', ' ').trim();
    if (raw.isEmpty || raw == 'null') return 'Unavailable';
    return raw[0].toUpperCase() + raw.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final shown = rows
        .where(
          (a) =>
              (filter == 'all' || a.status == filter) &&
              SearchQuery(
                query,
              ).matches(['${a.title} ${a.body} ${a.category} ${a.priority}']),
        )
        .toList();
    final filteredHistory = history.where((h) {
      final text =
          '${h['announcement_title'] ?? ''} ${h['administrator_name'] ?? ''}'
              .toLowerCase();
      final created = DateTime.tryParse('${h['created_at']}');
      final inRange =
          historyRange == null ||
          (created != null &&
              !created.isBefore(historyRange!.start) &&
              !created.isAfter(historyRange!.end.add(const Duration(days: 1))));
      return SearchQuery(historyQuery).matches([text]) &&
          (historyAction.isEmpty || '${h['action']}' == historyAction) &&
          inRange;
    }).toList();
    final page = historyPage.clamp(
      0,
      filteredHistory.isEmpty ? 0 : (filteredHistory.length - 1) ~/ 10,
    );
    final shownHistory = filteredHistory.skip(page * 10).take(10).toList();
    return ColoredBox(
      color: Theme.of(context).brightness == Brightness.dark
          ? Theme.of(context).colorScheme.surface
          : const Color(0xfff6f6fc),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1400),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'KAISA / COMMUNITY OPERATIONS / OFFICIAL ANNOUNCEMENTS',
                        style: TextStyle(
                          color: green,
                          letterSpacing: 1,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                      _ResponsiveToolbar(
                        children: [
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Official Announcements',
                                style: TextStyle(
                                  fontSize: 27,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                'Manage official communications and community advisories.',
                              ),
                            ],
                          ),
                          OutlinedButton.icon(
                            onPressed: loading || busy ? null : load,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Refresh'),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.icon(
                            onPressed: loading || failed || busy
                                ? null
                                : () => compose(),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('New Announcement'),
                            style: FilledButton.styleFrom(
                              backgroundColor: green,
                              foregroundColor: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      if (!service.canPublish) ...[
                        const Divider(height: 24),
                        const Row(
                          children: [
                            Icon(
                              Icons.lock_outline,
                              size: 16,
                              color: Color(0xff8a6100),
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Draft management only · Publication authority required.',
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (loading)
                  const LinearProgressIndicator()
                else if (failed)
                  panel(
                    Column(
                      children: [
                        const Text(
                          'Unable to retrieve announcements or history.',
                        ),
                        TextButton(onPressed: load, child: const Text('Retry')),
                      ],
                    ),
                  )
                else ...[
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final cards = [
                        metric(
                          'Total Announcements',
                          rows.length,
                          Icons.campaign_outlined,
                          green,
                        ),
                        metric(
                          'Drafts',
                          rows.where((a) => a.status == 'draft').length,
                          Icons.edit_note,
                          const Color(0xffc18a00),
                        ),
                        metric(
                          'Published',
                          rows.where((a) => a.status == 'published').length,
                          Icons.public,
                          const Color(0xff16834b),
                        ),
                        metric(
                          'Archived',
                          rows.where((a) => a.status == 'archived').length,
                          Icons.archive_outlined,
                          const Color(0xff66736c),
                        ),
                      ];
                      final columns = constraints.maxWidth >= 700
                          ? 4
                          : constraints.maxWidth >= 310
                          ? 2
                          : 1;
                      final width =
                          (constraints.maxWidth - (columns - 1) * 12) / columns;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final card in cards)
                            SizedBox(width: width, child: card),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 20),
                  if (tab == 0)
                    panel(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          directoryTabs(),
                          const Divider(height: 28),
                          _ResponsiveToolbar(
                            children: [
                              TextField(
                                controller: directorySearch,
                                onChanged: (v) => setState(() => query = v),
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search),
                                  hintText:
                                      'Search announcements by title, category, or content...',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(width: 12),
                              ...['all', 'draft', 'published', 'archived'].map(
                                (s) => Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: ChoiceChip(
                                    selectedColor: green,
                                    showCheckmark: false,
                                    labelStyle: TextStyle(
                                      color: filter == s ? Colors.white : green,
                                    ),
                                    label: Text(
                                      s == 'all'
                                          ? 'All'
                                          : s[0].toUpperCase() + s.substring(1),
                                    ),
                                    selected: filter == s,
                                    onSelected: (_) =>
                                        setState(() => filter = s),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (shown.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(
                                child: Text('No matching announcements.'),
                              ),
                            )
                          else
                            ...shown.map((a) => announcementEntry(a)),
                        ],
                      ),
                    )
                  else
                    panel(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          directoryTabs(),
                          const SizedBox(height: 14),
                          const Text(
                            'Announcement History',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Track announcement revisions and administrative activities.',
                            style: TextStyle(color: Color(0xff66736c)),
                          ),
                          const SizedBox(height: 14),
                          _ResponsiveToolbar(
                            children: [
                              TextField(
                                controller: historySearch,
                                onChanged: (v) => setState(() {
                                  historyQuery = v;
                                  historyPage = 0;
                                }),
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(Icons.search),
                                  hintText:
                                      'Search by announcement or administrator',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(width: 10),
                              PopupMenuButton<String>(
                                onSelected: (v) => setState(() {
                                  historyAction = v == 'all' ? '' : v;
                                  historyPage = 0;
                                }),
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'all',
                                    child: Text('All actions'),
                                  ),
                                  ...history
                                      .map((h) => '${h['action']}')
                                      .toSet()
                                      .map(
                                        (a) => PopupMenuItem(
                                          value: a,
                                          child: Text(_actionLabel(a)),
                                        ),
                                      ),
                                ],
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 12,
                                  ),
                                  child: Text(
                                    historyAction.isEmpty
                                        ? 'Action ▾'
                                        : '${_actionLabel(historyAction)} ▾',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final range = await showDateRangePicker(
                                    context: context,
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime.now().add(
                                      const Duration(days: 365),
                                    ),
                                  );
                                  if (range != null && mounted) {
                                    setState(() {
                                      historyRange = range;
                                      historyPage = 0;
                                    });
                                  }
                                },
                                icon: const Icon(Icons.date_range, size: 17),
                                label: Text(
                                  historyRange == null
                                      ? 'Date range'
                                      : 'Date selected',
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () => setState(() {
                                  historySearch.clear();
                                  historyQuery = '';
                                  historyAction = '';
                                  historyRange = null;
                                  historyPage = 0;
                                }),
                                child: const Text('Clear filters'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          if (shownHistory.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(20),
                              child: Text('No recorded actions.'),
                            )
                          else
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _HistoryTable(
                                  child: DataTable(
                                    columnSpacing: 28,
                                    headingRowHeight: 38,
                                    dataRowMinHeight: 48,
                                    dataRowMaxHeight: 60,
                                    columns: const [
                                      DataColumn(label: Text('Announcement')),
                                      DataColumn(label: Text('Administrator')),
                                      DataColumn(label: Text('Action')),
                                      DataColumn(label: Text('Status Change')),
                                      DataColumn(label: Text('Date and Time')),
                                      DataColumn(label: Text('Details')),
                                    ],
                                    rows: shownHistory
                                        .map(
                                          (h) => DataRow(
                                            cells: [
                                              DataCell(
                                                Text(
                                                  '${h['announcement_title'] ?? 'Unavailable'}',
                                                ),
                                              ),
                                              DataCell(
                                                Text(
                                                  '${h['administrator_name'] ?? 'Unavailable'}',
                                                ),
                                              ),
                                              DataCell(
                                                Text(_actionLabel(h['action'])),
                                              ),
                                              DataCell(
                                                Text(
                                                  '${h['previous_status'] ?? 'New'} → ${h['new_status'] ?? 'Unavailable'}',
                                                ),
                                              ),
                                              DataCell(
                                                Text(
                                                  displayDate(h['created_at']),
                                                ),
                                              ),
                                              DataCell(
                                                TextButton(
                                                  onPressed: () =>
                                                      showDialog<void>(
                                                        context: context,
                                                        builder: (_) =>
                                                            _HistoryDetailsDialog(
                                                              record: h,
                                                            ),
                                                      ),
                                                  child: const Text('View'),
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                        .toList(),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${filteredHistory.length} matching records',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xff66736c),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    IconButton(
                                      onPressed: page > 0
                                          ? () => setState(
                                              () => historyPage = page - 1,
                                            )
                                          : null,
                                      icon: const Icon(
                                        Icons.chevron_left,
                                        size: 18,
                                      ),
                                    ),
                                    IconButton(
                                      onPressed:
                                          (page + 1) * 10 <
                                              filteredHistory.length
                                          ? () => setState(
                                              () => historyPage = page + 1,
                                            )
                                          : null,
                                      icon: const Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HistoryTable extends StatelessWidget {
  const _HistoryTable({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: constraints.maxWidth),
        child: child,
      ),
    ),
  );
}

class _ResponsiveToolbar extends StatelessWidget {
  const _ResponsiveToolbar({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth >= 640) {
        return Row(
          children: [
            Expanded(child: children.first),
            ...children.skip(1),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          children.first,
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: children.skip(1).where((w) => w is! SizedBox).toList(),
          ),
        ],
      );
    },
  );
}

class _Composer extends StatefulWidget {
  const _Composer({this.existing, required this.persist});
  final Future<String?> Function(Map<String, String>) persist;
  final OperationsAnnouncement? existing;
  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final form = GlobalKey<FormState>();
  late final TextEditingController title, body, reason;
  late String category, priority;
  String? editReason;
  bool preview = false;
  bool saving = false;
  String? saveError;
  @override
  void initState() {
    super.initState();
    final a = widget.existing;
    title = TextEditingController(text: a?.title);
    body = TextEditingController(text: a?.body);
    reason = TextEditingController();
    category = a?.category ?? announcementCategories.first;
    priority = a?.priority ?? announcementPriorities.first;
  }

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (saving || (!preview && form.currentState?.validate() != true)) return;
    setState(() {
      saving = true;
      saveError = null;
    });
    final error = await widget.persist({
      'title': title.text.trim(),
      'body': body.text.trim(),
      'category': category,
      'priority': priority,
      'reason': editReason == null ? '' : decisionReason(editReason!, reason.text),
    });
    if (!mounted) return;
    setState(() {
      saving = false;
      saveError = error;
    });
    if (error == null) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: Dialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 672, maxHeight: 625),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          preview
                              ? 'Announcement preview'
                              : widget.existing == null
                              ? 'Compose Announcement'
                              : 'Edit Announcement',
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: _OfficialAnnouncementsPageState.green,
                          ),
                        ),
                        if (!preview)
                          const Text(
                            'Create a draft advisory for LGU review and publication.',
                            style: TextStyle(color: Color(0xff66736c)),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: saving ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const Divider(height: 24),
              Expanded(
                child: SingleChildScrollView(
                  child: preview
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '$category • $priority',
                              style: const TextStyle(color: Color(0xff66736c)),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              title.text,
                              style: const TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Text(body.text),
                          ],
                        )
                      : Form(
                          key: form,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'Announcement Title',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              TextFormField(
                                controller: title,
                                maxLength: 200,
                                decoration: const InputDecoration(
                                  hintText:
                                      'Enter a clear, official title for the announcement...',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (v) => (v ?? '').trim().length < 5
                                    ? 'Enter at least 5 characters'
                                    : null,
                              ),
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Category',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: category,
                                          decoration: const InputDecoration(
                                            border: OutlineInputBorder(),
                                          ),
                                          items: announcementCategories
                                              .map(
                                                (s) => DropdownMenuItem(
                                                  value: s,
                                                  child: Text(s),
                                                ),
                                              )
                                              .toList(),
                                          onChanged: (v) =>
                                              setState(() => category = v!),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Priority',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: priority,
                                          decoration: const InputDecoration(
                                            border: OutlineInputBorder(),
                                          ),
                                          items: announcementPriorities
                                              .map(
                                                (s) => DropdownMenuItem(
                                                  value: s,
                                                  child: Text(
                                                    s[0].toUpperCase() +
                                                        s.substring(1),
                                                  ),
                                                ),
                                              )
                                              .toList(),
                                          onChanged: (v) =>
                                              setState(() => priority = v!),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Announcement Content',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              TextFormField(
                                controller: body,
                                minLines: 6,
                                maxLines: 10,
                                maxLength: 10000,
                                textAlignVertical: TextAlignVertical.top,
                                decoration: const InputDecoration(
                                  alignLabelWithHint: true,
                                  hintText:
                                      'Write the official advisory details, schedules, or instructions for residents...',
                                  border: OutlineInputBorder(),
                                ),
                                validator: (v) => (v ?? '').trim().length < 10
                                    ? 'Enter at least 10 characters'
                                    : null,
                              ),
                              if (widget.existing?.status == 'published') ...[
                                const SizedBox(height: 8),
                                ActionReason(
                                  codes: const ['R03', 'R05', 'R08', 'R09'],
                                  value: editReason,
                                  onChanged: (value) => setState(() => editReason = value),
                                ),
                                if (editReason == 'R10') TextFormField(
                                  controller: reason,
                                  maxLength: 2000,
                                  maxLines: 3,
                                  decoration: const InputDecoration(
                                    labelText: 'Reason for public edit',
                                    border: OutlineInputBorder(),
                                  ),
                                  validator: (v) => (v ?? '').trim().length < 5
                                      ? 'Enter a reason'
                                      : null,
                                ),
                              ],
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.all(10),
                                color: const Color(0xfff0f3ff),
                                child: const Row(
                                  children: [
                                    Icon(Icons.info_outline, size: 17),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Drafts require publication authority before appearing on the Resident Portal.',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
              const Divider(height: 24),
              if (saveError case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Row(
                children: [
                  TextButton(
                    onPressed: saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: saving
                        ? null
                        : () {
                            if (preview ||
                                form.currentState?.validate() == true) {
                              setState(() => preview = !preview);
                            }
                          },
                    child: Text(preview ? 'Edit' : 'Preview'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: saving ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: _OfficialAnnouncementsPageState.green,
                    ),
                    child: Text(
                      saving
                          ? 'Saving…'
                          : widget.existing == null
                          ? 'Save Draft'
                          : 'Save Changes',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _HistoryDetailsDialog extends StatelessWidget {
  const _HistoryDetailsDialog({required this.record});
  final Map<String, dynamic> record;
  String date(dynamic value) {
    final d = DateTime.tryParse(
      '$value',
    )?.toUtc().add(const Duration(hours: 8));
    if (d == null) return 'Unavailable';
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    final hour = d.hour == 0
        ? 12
        : d.hour > 12
        ? d.hour - 12
        : d.hour;
    return '${months[d.month - 1]} ${d.day}, ${d.year} $hour:${d.minute.toString().padLeft(2, '0')} ${d.hour >= 12 ? 'PM' : 'AM'}';
  }

  @override
  Widget build(BuildContext context) {
    final previous = record['previous_data'];
    final current = record['new_data'];
    final previousSnapshot = previous is Map ? previous : const {};
    final currentSnapshot = current is Map ? current : const {};
    Widget item(String label, dynamic value) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Color(0xff66736c)),
          ),
          const SizedBox(height: 2),
          Text(
            '${value ?? 'Unavailable'}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    return AlertDialog(
      title: Row(
        children: [
          const Expanded(child: Text('Announcement History Details')),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: item(
                      'Announcement',
                      currentSnapshot['title'] ?? record['announcement_title'],
                    ),
                  ),
                  Expanded(
                    child: item('Administrator', record['administrator_name']),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: item(
                      'Action',
                      '${record['action'] ?? 'Unavailable'}',
                    ),
                  ),
                  Expanded(
                    child: item('Date and time', date(record['created_at'])),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: item(
                      'Previous status',
                      record['previous_status'] ?? 'New',
                    ),
                  ),
                  Expanded(
                    child: item('Resulting status', record['new_status']),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: item('Version', currentSnapshot['version'])),
                  Expanded(child: item('Role', record['administrator_role'])),
                ],
              ),
              item('Reason or remarks', record['reason']),
              if (previousSnapshot['body'] case final String body)
                item('Previous content', body),
              if (currentSnapshot['body'] case final String body)
                item('Recorded content', body),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _ViewDialog extends StatelessWidget {
  const _ViewDialog({required this.announcement});
  final OperationsAnnouncement announcement;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(announcement.title),
    content: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${announcement.category} • ${announcement.priority} • ${announcement.status}',
          ),
          const SizedBox(height: 16),
          Text(announcement.body),
          const SizedBox(height: 16),
          Text(
            'Version ${announcement.version}',
            style: const TextStyle(color: Color(0xff66736c)),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.action, required this.title});
  final String action, title;
  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  String? _code;
  final controller = TextEditingController();
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Confirm ${widget.action}'),
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.title),
          Text(
            widget.action == 'publish'
                ? 'This makes the notice available to eligible residents. No mass notification is sent.'
                : 'This removes the notice from active circulation.',
          ),
          ActionReason(
            codes: widget.action == 'publish'
                ? const ['R01', 'R08']
                : const ['R05', 'R08'],
            value: _code,
            onChanged: (v) => setState(() => _code = v),
          ),
          if (_code == 'R10')
            TextFormField(
              controller: controller,
              onChanged: (_) => setState(() {}),
              maxLength: 2000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: widget.action == 'publish'
                    ? 'Publication authorization reference'
                    : 'Archive reason',
              ),
              validator: (v) => (v ?? '').trim().length < 5
                  ? 'Enter at least 5 characters'
                  : null,
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed:
            _code == null || _code == 'R10' && controller.text.trim().length < 5
            ? null
            : () {
                if (form.currentState!.validate() && _code != null) {
                  Navigator.pop(
                    context,
                    decisionReason(_code!, controller.text),
                  );
                }
              },
        child: Text('Confirm ${widget.action}'),
      ),
    ],
  );
}
