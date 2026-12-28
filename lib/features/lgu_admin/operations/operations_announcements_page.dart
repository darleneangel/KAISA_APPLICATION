import '../../../core/widgets/action_reason.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/services/database_reconciler.dart';

class OperationsAnnouncementsPage extends StatefulWidget {
  const OperationsAnnouncementsPage({super.key, this.historyOnly = false});

  final bool historyOnly;

  @override
  State<OperationsAnnouncementsPage> createState() =>
      _OperationsAnnouncementsPageState();
}

class _OperationsAnnouncementsPageState
    extends State<OperationsAnnouncementsPage> {
  final _client = Supabase.instance.client;
  late final DatabaseReconciler _sync;
  late Future<List<Map<String, dynamic>>> _records;
  bool _editing = false;
  bool get _canPublish =>
      _client
          .auth
          .currentUser
          ?.appMetadata['kaisa_can_publish_announcements'] ==
      true;

  @override
  void initState() {
    super.initState();
    _records = _fetch();
    _sync = DatabaseReconciler(
      client: _client,
      tables: const {},
      refresh: () async {
        if (!_editing) await _reload();
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
  }

  @override
  void dispose() {
    _sync.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _fetch({
    bool history = false,
    Object? id,
  }) async {
    final rows = await _client.rpc<List<dynamic>>(
      history || widget.historyOnly
          ? 'kaisa_operations_announcement_history'
          : 'kaisa_operations_announcements_list',
      params: id == null ? null : {'p_announcement_id': id},
    );
    return rows.map((row) => Map<String, dynamic>.from(row as Map)).toList();
  }

  Future<void> _reload() async {
    final request = _fetch();
    setState(() => _records = request);
    try {
      await request;
    } catch (_) {
      /* FutureBuilder handles the error. */
    }
  }

  Future<void> _history(Map<String, dynamic> row) => showDialog<void>(
    context: context,
    builder: (_) => _AnnouncementHistoryDialog(
      title: '${row['title']}',
      records: _fetch(history: true, id: row['id']),
    ),
  );

  Future<void> _edit(String action, [Map<String, dynamic>? row]) async {
    if (_editing) return;
    setState(() => _editing = true);
    try {
      final result = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AnnouncementEditor(action: action, row: row),
      );
      if (mounted && result == true) await _reload();
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Text(
        widget.historyOnly
            ? 'Official Announcement Audit'
            : 'Official Announcements',
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 12,
        children: [
          OutlinedButton(
            onPressed: _editing ? null : _reload,
            child: const Text('Refresh'),
          ),
          if (!widget.historyOnly)
            FilledButton(
              onPressed: _editing ? null : () => _edit('create'),
              child: const Text('New draft'),
            ),
        ],
      ),
      const SizedBox(height: 12),
      FutureBuilder(
        future: _records,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done)
            return const LinearProgressIndicator();
          if (snapshot.hasError)
            return const Text(
              'Unable to load announcements. Check your access and connection.',
            );
          final records = snapshot.data ?? const [];
          if (records.isEmpty) return const Text('No recorded announcements.');
          if (widget.historyOnly)
            return Column(children: records.map(_historyEntry).toList());
          return Column(
            children: [
              for (final row in records)
                Card(
                  child: ListTile(
                    title: Text('${row['title']}'),
                    subtitle: Text(
                      '${row['status']} · ${row['category']}\n${row['body']}',
                    ),
                    trailing: PopupMenuButton<String>(
                      tooltip: 'Announcement actions',
                      enabled: !_editing,
                      onSelected: (action) {
                        if (action == 'history') {
                          _history(row);
                        } else {
                          _edit(action, row);
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'history',
                          child: Text('View history'),
                        ),
                        if (row['status'] == 'draft' ||
                            (_canPublish && row['status'] == 'published'))
                          const PopupMenuItem(
                            value: 'update',
                            child: Text('Edit'),
                          ),
                        if (_canPublish && row['status'] == 'draft')
                          const PopupMenuItem(
                            value: 'publish',
                            child: Text('Publish'),
                          ),
                        if (row['status'] == 'draft' ||
                            (_canPublish && row['status'] == 'published'))
                          const PopupMenuItem(
                            value: 'archive',
                            child: Text('Archive'),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

Widget _historyEntry(Map<String, dynamic> row) => ListTile(
  title: Text('${row['announcement_title']} · ${row['action']}'),
  subtitle: Text(
    [
      '${row['administrator_name']}',
      if (DateTime.tryParse('${row['created_at']}') case final date?)
        '${date.toUtc().add(const Duration(hours: 8)).toIso8601String().substring(0, 16).replaceFirst('T', ' ')} PHT',
      if (row['reason'] is String) row['reason'] as String,
    ].join(' · '),
  ),
);

class _AnnouncementHistoryDialog extends StatelessWidget {
  const _AnnouncementHistoryDialog({
    required this.title,
    required this.records,
  });

  final String title;
  final Future<List<Map<String, dynamic>>> records;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    content: SizedBox(
      width: 570,
      height: 320,
      child: FutureBuilder(
        future: records,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError)
            return const Text('Unable to load announcement history.');
          final rows = snapshot.data ?? const [];
          if (rows.isEmpty)
            return const Text('No audit entries have been recorded.');
          return ListView(children: rows.map(_historyEntry).toList());
        },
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

class _AnnouncementEditor extends StatefulWidget {
  const _AnnouncementEditor({required this.action, required this.row});
  final String action;
  final Map<String, dynamic>? row;

  @override
  State<_AnnouncementEditor> createState() => _AnnouncementEditorState();
}

class _AnnouncementEditorState extends State<_AnnouncementEditor> {
  static const _categories = [
    'General Announcement',
    'Community Advisory',
    'Public Notice',
    'Emergency Advisory',
    'Community Program',
    'Reminder',
  ];
  static const _priorities = ['general', 'important', 'urgent'];
  late final _title = TextEditingController(
    text: widget.row?['title'] as String?,
  );
  late final _body = TextEditingController(
    text: widget.row?['body'] as String?,
  );
  String? _code;
  final _reason = TextEditingController();
  late String _category = _categories.contains(widget.row?['category'])
      ? widget.row!['category'] as String
      : _categories.first;
  late String _priority = _priorities.contains(widget.row?['priority'])
      ? widget.row!['priority'] as String
      : _priorities.first;
  String? _error;
  bool _saving = false;
  bool get _editsContent =>
      widget.action == 'create' || widget.action == 'update';
  bool get _needsReason =>
      !_editsContent || widget.row?['status'] == 'published';

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim(),
        body = _body.text.trim(),
        reason = _reason.text.trim();
    if (_needsReason && _code == null) return;
    if (_editsContent && (title.length < 5 || body.length < 10)) {
      setState(
        () => _error =
            'Enter at least 5 characters for the title and 10 for the content.',
      );
      return;
    }
    if (_needsReason && _code == 'R10' && reason.length < 5) {
      setState(
        () => _error =
            'Enter at least 5 characters for the required explanation.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await Supabase.instance.client.rpc(
        'kaisa_operations_manage_announcement',
        params: {
          'p_action': widget.action,
          'p_id': widget.row?['id'],
          'p_expected_version': widget.row?['version'],
          if (_editsContent) 'p_title': title,
          if (_editsContent) 'p_body': body,
          if (_editsContent) 'p_category': _category,
          if (_editsContent) 'p_priority': _priority,
          if (_needsReason) 'p_reason': decisionReason(_code!, reason),
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is PostgrestException && error.code == '40001'
            ? 'This announcement changed. Close the editor and refresh.'
            : error is PostgrestException && error.code == '42501'
            ? 'Your account lacks permission for this action.'
            : 'Unable to save the announcement. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(switch (widget.action) {
        'create' => 'New announcement draft',
        'update' => 'Edit announcement',
        'publish' => 'Publish announcement',
        _ => 'Archive announcement',
      }),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            spacing: 12,
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_editsContent) ...[
                TextField(
                  controller: _title,
                  maxLength: 200,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Title'),
                ),
                TextField(
                  controller: _body,
                  maxLines: 6,
                  maxLength: 10000,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Announcement'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _category,
                  decoration: const InputDecoration(labelText: 'Category'),
                  items: _categories
                      .map((x) => DropdownMenuItem(value: x, child: Text(x)))
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (x) => setState(() => _category = x!),
                ),
                DropdownButtonFormField<String>(
                  initialValue: _priority,
                  decoration: const InputDecoration(labelText: 'Priority'),
                  items: _priorities
                      .map((x) => DropdownMenuItem(value: x, child: Text(x)))
                      .toList(),
                  onChanged: _saving
                      ? null
                      : (x) => setState(() => _priority = x!),
                ),
              ] else
                Text('${widget.row?['title']}'),
              if (_needsReason)
                ActionReason(
                  codes: widget.action == 'publish'
                      ? const ['R01', 'R08']
                      : const ['R05', 'R08'],
                  value: _code,
                  onChanged: (v) => setState(() => _code = v),
                ),
              if (_needsReason && _code == 'R10')
                TextField(
                  controller: _reason,
                  onChanged: (_) => setState(() {}),
                  enabled: !_saving,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: widget.action == 'publish'
                        ? 'Publication authorization reference'
                        : 'Reason',
                  ),
                ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed:
              _saving ||
                  (_needsReason &&
                      (_code == null ||
                          _code == 'R10' && _reason.text.trim().length < 5))
              ? null
              : _save,
          child: Text(_saving ? 'Saving…' : 'Confirm'),
        ),
      ],
    ),
  );
}
