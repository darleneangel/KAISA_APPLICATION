import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../core/services/database_reconciler.dart';
import 'operations_announcement_model.dart';
import 'operations_announcement_service.dart';

class OfficialAnnouncementsPage extends StatefulWidget {
  const OfficialAnnouncementsPage({super.key, this.historyOnly = false});
  final bool historyOnly;
  @override
  State<OfficialAnnouncementsPage> createState() =>
      _OfficialAnnouncementsPageState();
}

class _OfficialAnnouncementsPageState extends State<OfficialAnnouncementsPage> {
  static const green = Color(0xff00492c);
  final service = OperationsAnnouncementService.instance;
  List<OperationsAnnouncement> rows = [];
  List<Map<String, dynamic>> history = [];
  bool loading = true, failed = false, busy = false;
  String query = '', filter = 'all';
  int tab = 0;
  late final DatabaseReconciler _sync;
  bool _editing = false, _fetching = false;
  @override
  void initState() {
    super.initState();
    _sync = DatabaseReconciler(
      client: Supabase.instance.client,
      tables: const {},
      refresh: () async {
        if (!_editing && !busy && !_fetching) await load(background: true);
      },
      visible: () => mounted && ModalRoute.isCurrentOf(context) != false,
    );
    load();
  }

  @override
  void dispose() {
    _sync.dispose();
    super.dispose();
  }

  Future<void> load({bool background = false}) async {
    if (!mounted || _fetching) return;
    _fetching = true;
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (!background)
      setState(() {
        loading = true;
        failed = false;
      });
    try {
      final a = widget.historyOnly
          ? <OperationsAnnouncement>[]
          : await service.list();
      final h = await service.history();
      if (!mounted) return;
      if (userId == null ||
          userId != Supabase.instance.client.auth.currentUser?.id) {
        throw StateError('Session changed');
      }
      setState(() {
        rows = a;
        history = h;
        loading = false;
        failed = false;
      });
    } catch (_) {
      if (mounted)
        setState(() {
          rows = [];
          history = [];
          failed = true;
          loading = false;
        });
    } finally {
      _fetching = false;
    }
  }

  String stamp(dynamic value) {
    final d = DateTime.tryParse(
      '$value',
    )?.toUtc().add(const Duration(hours: 8));
    if (d == null) return '—';
    return '${d.toIso8601String().substring(0, 16).replaceFirst('T', ' ')} PHT';
  }

  void message(String s) {
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> save(
    String action, {
    OperationsAnnouncement? existing,
    String? title,
    String? body,
    String? category,
    String? priority,
    String? reason,
  }) async {
    if (busy || _fetching || widget.historyOnly) return;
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
      if (!mounted) return;
      message('Announcement action saved.');
      await load();
    } on PostgrestException catch (e) {
      message(
        e.code == '42501'
            ? 'You do not have permission for this action.'
            : e.code == '40001'
            ? 'Announcement changed. Refresh and try again.'
            : 'Action could not be saved. Refresh before retrying.',
      );
    } catch (_) {
      message('Action result unavailable. Refresh before retrying.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> compose([OperationsAnnouncement? a]) async {
    if (_editing || busy || _fetching || widget.historyOnly) return;
    setState(() => _editing = true);
    try {
      final result = await showDialog<Map<String, String>>(
        context: context,
        builder: (_) => _Composer(existing: a),
      );
      if (!mounted || result == null) return;
      await save(
        a == null ? 'create' : 'update',
        existing: a,
        title: result['title'],
        body: result['body'],
        category: result['category'],
        priority: result['priority'],
        reason: result['reason'],
      );
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Future<void> transition(OperationsAnnouncement a, String action) async {
    if (_editing || busy || _fetching || widget.historyOnly) return;
    setState(() => _editing = true);
    try {
      final reason = await showDialog<String>(
        context: context,
        builder: (_) => _ReasonDialog(action: action, title: a.title),
      );
      if (!mounted || reason == null) return;
      await save(action, existing: a, reason: reason);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  Widget historyPanel() => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Administrative history',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        if (history.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('No recorded actions.'),
          )
        else
          for (final h in history)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "${h['action']} • ${h['announcement_title']}",
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text("${h['previous_status'] ?? 'New'} → ${h['new_status']}"),
                  Text(
                    "${h['administrator_name']} • ${stamp(h['created_at'])}",
                  ),
                  if (h['reason'] != null) Text("${h['reason']}"),
                  const Divider(),
                ],
              ),
            ),
      ],
    ),
  );
  Widget panel(Widget child) => Card(
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xffdde8e0)),
    ),
    child: Padding(padding: const EdgeInsets.all(18), child: child),
  );
  Widget metric(String title, int count, IconData icon) => SizedBox(
    width: 200,
    child: panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: green),
          const SizedBox(height: 12),
          Text(
            '$count',
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.bold,
              color: green,
            ),
          ),
          Text(title),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    if (widget.historyOnly) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Official Announcement Audit',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
                ),
                const Text(
                  'Recorded announcement actions only. Event moderation history remains in Event Management.',
                ),
                OutlinedButton.icon(
                  onPressed: loading ? null : () => load(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Refresh'),
                ),
              ],
            ),
          ),
          if (loading)
            const LinearProgressIndicator()
          else if (failed)
            panel(
              const Text(
                'Unable to retrieve announcement history. Refresh to retry.',
              ),
            )
          else
            historyPanel(),
        ],
      );
    }
    final shown = rows
        .where(
          (a) =>
              (filter == 'all' || a.status == filter) &&
              '${a.title} ${a.body} ${a.category} ${a.priority}'
                  .toLowerCase()
                  .contains(query.toLowerCase()),
        )
        .toList();
    return ColoredBox(
      color: const Color(0xfff5f7f4),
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
                        'KAISA / COMMUNITY OPERATIONS',
                        style: TextStyle(
                          color: green,
                          letterSpacing: 1,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Official Announcements',
                        style: TextStyle(
                          color: green,
                          fontSize: 30,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Text(
                        'Manage official communications and community advisories.',
                      ),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: loading || failed || busy || _editing
                                ? null
                                : () => compose(),
                            icon: const Icon(Icons.add),
                            label: const Text('New announcement'),
                          ),
                          OutlinedButton.icon(
                            onPressed: loading || busy || _editing
                                ? null
                                : () => load(),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Refresh'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        service.canPublish
                            ? 'Publication permission indicated by session; server verifies each action.'
                            : 'Draft management only • Publication authority required.',
                      ),
                    ],
                  ),
                ),
                if (loading)
                  const LinearProgressIndicator()
                else if (failed)
                  panel(
                    Column(
                      children: [
                        const Text(
                          'Unable to retrieve announcements or history.',
                        ),
                        TextButton(
                          onPressed: () => load(),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      metric(
                        'Total announcements',
                        rows.length,
                        Icons.campaign_outlined,
                      ),
                      metric(
                        'Drafts',
                        rows.where((a) => a.status == 'draft').length,
                        Icons.edit_note,
                      ),
                      metric(
                        'Published',
                        rows.where((a) => a.status == 'published').length,
                        Icons.public,
                      ),
                      metric(
                        'Archived',
                        rows.where((a) => a.status == 'archived').length,
                        Icons.archive_outlined,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Directory'),
                        selected: tab == 0,
                        onSelected: (_) => setState(() => tab = 0),
                      ),
                      ChoiceChip(
                        label: const Text('History'),
                        selected: tab == 1,
                        onSelected: (_) => setState(() => tab = 1),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (tab == 0)
                    panel(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            onChanged: (v) => setState(() => query = v),
                            decoration: const InputDecoration(
                              prefixIcon: Icon(Icons.search),
                              labelText: 'Search announcements',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            children: ['all', 'draft', 'published', 'archived']
                                .map(
                                  (s) => ChoiceChip(
                                    label: Text(s),
                                    selected: filter == s,
                                    onSelected: (_) =>
                                        setState(() => filter = s),
                                  ),
                                )
                                .toList(),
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
                            ...shown.map(
                              (a) => panel(
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      a.title,
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                        color: green,
                                      ),
                                    ),
                                    Text(
                                      '${a.category} • ${a.priority} • ${a.status}',
                                    ),
                                    const SizedBox(height: 8),
                                    Text(a.body),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Updated ${stamp(a.updatedAt.toIso8601String())} • Version ${a.version}',
                                    ),
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        if (a.status == 'draft' ||
                                            (a.status == 'published' &&
                                                service.canPublish))
                                          TextButton(
                                            onPressed: busy || _editing
                                                ? null
                                                : () => compose(a),
                                            child: const Text('Edit'),
                                          ),
                                        if (a.status == 'draft')
                                          TextButton(
                                            onPressed:
                                                busy ||
                                                    _editing ||
                                                    !service.canPublish
                                                ? null
                                                : () =>
                                                      transition(a, 'publish'),
                                            child: const Text('Publish'),
                                          ),
                                        if (a.status == 'draft' ||
                                            (a.status == 'published' &&
                                                service.canPublish))
                                          TextButton(
                                            onPressed: busy || _editing
                                                ? null
                                                : () =>
                                                      transition(a, 'archive'),
                                            child: const Text('Archive'),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    )
                  else
                    historyPanel(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Composer extends StatefulWidget {
  const _Composer({this.existing});
  final OperationsAnnouncement? existing;
  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final form = GlobalKey<FormState>();
  late final TextEditingController title, body, reason;
  late String category, priority;
  bool preview = false;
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

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      preview
          ? 'Announcement preview'
          : widget.existing == null
          ? 'Compose announcement'
          : 'Edit announcement',
    ),
    content: SizedBox(
      width: 620,
      child: SingleChildScrollView(
        child: preview
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Official LGU announcement • Preview'),
                  Text('$category • $priority'),
                  const SizedBox(height: 12),
                  Text(
                    title.text,
                    style: const TextStyle(
                      fontSize: 24,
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
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: title,
                      maxLength: 200,
                      decoration: const InputDecoration(labelText: 'Title'),
                      validator: (v) => (v ?? '').trim().length < 5
                          ? 'Enter at least 5 characters'
                          : null,
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(labelText: 'Category'),
                      items: announcementCategories
                          .map(
                            (s) => DropdownMenuItem(value: s, child: Text(s)),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => category = v!),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: priority,
                      decoration: const InputDecoration(labelText: 'Priority'),
                      items: announcementPriorities
                          .map(
                            (s) => DropdownMenuItem(value: s, child: Text(s)),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => priority = v!),
                    ),
                    TextFormField(
                      controller: body,
                      minLines: 5,
                      maxLines: 12,
                      maxLength: 10000,
                      decoration: const InputDecoration(labelText: 'Content'),
                      validator: (v) => (v ?? '').trim().length < 10
                          ? 'Enter at least 10 characters'
                          : null,
                    ),
                    if (widget.existing?.status == 'published')
                      TextFormField(
                        controller: reason,
                        maxLength: 2000,
                        decoration: const InputDecoration(
                          labelText: 'Reason for public edit',
                        ),
                        validator: (v) => (v ?? '').trim().length < 5
                            ? 'Enter a reason'
                            : null,
                      ),
                  ],
                ),
              ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () {
          if (preview || form.currentState!.validate())
            setState(() => preview = !preview);
        },
        child: Text(preview ? 'Edit' : 'Preview'),
      ),
      FilledButton(
        onPressed: () {
          if (preview || form.currentState!.validate())
            Navigator.pop(context, {
              'title': title.text.trim(),
              'body': body.text.trim(),
              'category': category,
              'priority': priority,
              'reason': reason.text.trim(),
            });
        },
        child: Text(widget.existing == null ? 'Save draft' : 'Save changes'),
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
          TextFormField(
            controller: controller,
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
        onPressed: () {
          if (form.currentState!.validate())
            Navigator.pop(context, controller.text.trim());
        },
        child: Text('Confirm ${widget.action}'),
      ),
    ],
  );
}
