import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _forest = Color(0xFF154E2E);
const _paper = Color(0xFFF5F8F4);
const _muted = Color(0xFF687B70);

class OrganizationRegistryPreviewPage extends StatefulWidget {
  const OrganizationRegistryPreviewPage({super.key, this.previewOnly = true});
  final bool previewOnly;
  @override
  State<OrganizationRegistryPreviewPage> createState() => _RegistryState();
}

class _RegistryState extends State<OrganizationRegistryPreviewPage> {
  final _search = TextEditingController();
  bool _loading = true, _saving = false;
  String? _error;
  String? _category, _status;
  int _page = 0, _request = 0;
  List<Map<String, dynamic>> _rows = [];
  static const _size = 8;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() { _search.dispose(); super.dispose(); }

  String _text(Map<String, dynamic> r, String key) {
    final s = r[key]?.toString().trim() ?? '';
    return s.isEmpty ? 'Not provided' : s;
  }
  bool get _authorized {
    final meta = Supabase.instance.client.auth.currentUser?.appMetadata;
    return meta != null && meta['is_super_admin'] == true && meta['kaisa_lgu_role'] == 'lgu_verification_admin';
  }

  Future<void> _load() async {
    final token = ++_request;
    setState(() { _loading = true; _error = null; _rows = []; _page = 0; _category = null; _status = null; });
    try {
      if (widget.previewOnly || !_authorized) {
        throw StateError('Sign in to the actual Community Affairs workspace.');
      }
      final result = await Supabase.instance.client.rpc('kaisa_community_organization_registry');
      final rows = (result as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
      if (!mounted || token != _request) return;
      setState(() { _rows = rows; _loading = false; });
    } catch (e) {
      if (kDebugMode) debugPrint('Organization registry: $e');
      if (!mounted || token != _request) return;
      setState(() {
        _error = e is PostgrestException && e.code == 'PGRST202'
            ? 'The organization management database service is not installed. Ask your system administrator to install the SQL setup.'
            : 'Unable to load organizations. Check Community Affairs access and retry.';
        _loading = false;
      });
    }
  }

  Future<void> _register([Map<String, dynamic>? record]) async {
    if (_saving || widget.previewOnly || !_authorized) return;
    final values = await showDialog<Map<String, dynamic>>(
      context: context, builder: (_) => _RegistrationDialog(record: record));
    if (!mounted || values == null || !_authorized) return;
    setState(() => _saving = true);
    try {
      await Supabase.instance.client.rpc(record == null ? 'kaisa_community_register_organization' : 'kaisa_community_update_organization', params: values);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Organization saved to KAISA.')));
      _search.clear();
      await _load();
    } catch (e) {
      if (!mounted) return;
      final message = e is PostgrestException && e.code == '23505'
          ? 'An organization with this name already exists.'
          : e is PostgrestException && e.code == '22023' ? e.message : 'Unable to save organization. Check permissions and database setup.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      if (kDebugMode) debugPrint('Organization registration: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _changeStatus(Map<String, dynamic> record, String target) async {
    if (_saving || widget.previewOnly || !_authorized) return;
    final previous = _text(record, 'status');
    final action = target == 'published' ? (previous == 'draft' ? 'Publish' : 'Republish') : target == 'unpublished' ? 'Unpublish' : 'Archive';
    final reason = await showDialog<String>(context: context, builder: (_) => _StatusDialog(action: action, name: _text(record, 'name')));
    if (!mounted || reason == null || _saving || !_authorized) return;
    setState(() => _saving = true);
    try {
      await Supabase.instance.client.rpc('kaisa_community_set_organization_status', params: {
        'p_organization_id': record['id'], 'p_expected_status': previous, 'p_status': target, 'p_reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Organization status updated to $target.')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      if (kDebugMode) debugPrint('Organization status: $e');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is PostgrestException && e.code == '22023' ? e.message : 'Unable to change status. Check authorization and SQL setup.')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _history(Map<String, dynamic> record) async {
    if (widget.previewOnly || !_authorized) return;
    final future = Supabase.instance.client.rpc('kaisa_community_organization_status_history', params: {'p_organization_id': record['id']});
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Status history · ${_text(record, 'name')}'),
      content: SizedBox(width: 570, child: FutureBuilder<dynamic>(future: future, builder: (context, snapshot) {
        if (snapshot.hasError) return const Text('Unable to load status history.');
        if (!snapshot.hasData) return const Center(heightFactor: 2, child: CircularProgressIndicator());
        final rows = snapshot.data as List;
        if (rows.isEmpty) return const Text('No recorded status changes since this feature was installed.');
        return SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final h in rows) ListTile(title: Text("${h['previous_status']} → ${h['new_status']}"), subtitle: Text("${h['reason']}\n${h['created_at']}\nAdministrator: ${h['performed_by']}")),
        ]));
      })),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
    ));
  }

  Widget _statusMenu(Map<String, dynamic> record) => PopupMenuButton<String>(
    tooltip: 'Organization actions', enabled: !_saving && _authorized && !widget.previewOnly,
    onSelected: (action) {
      if (action == 'history') { _history(record); }
      else if (action == 'edit') { _register(record); }
      else { _changeStatus(record, action); }
    },
    itemBuilder: (_) => [
      if (record['status'] != 'archived') const PopupMenuItem(value: 'edit', child: Text('Edit details')),
      if (record['status'] == 'draft') const PopupMenuItem(value: 'published', child: Text('Publish')),
      if (record['status'] == 'published') const PopupMenuItem(value: 'unpublished', child: Text('Unpublish')),
      if (record['status'] == 'unpublished') const PopupMenuItem(value: 'published', child: Text('Republish')),
      if (record['status'] == 'draft' || record['status'] == 'unpublished') const PopupMenuItem(value: 'archived', child: Text('Archive')),
      const PopupMenuItem(value: 'history', child: Text('Status history')),
    ],
  );

  Widget _metric(String label, String value) => SizedBox(width: 180, child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: _forest)), Text(label, style: const TextStyle(color: _muted))]))));
  Widget _field(String label, String value) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(color: _muted, fontSize: 12)), const SizedBox(height: 3), SelectableText(value)]));

  void _details(Map<String, dynamic> r) {
    final future = Supabase.instance.client.rpc(
      'kaisa_community_org_representative', params: {'p_organization_id': r['id']});
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(_text(r, 'name')),
      content: SizedBox(width: 650, child: SingleChildScrollView(child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        const Text('Official organization record', style: TextStyle(color: _muted)),
        const SizedBox(height: 16),
        for (final f in {'Organization ID':'id','Category':'category','Publication status':'status','Location':'location','Description':'description','Mission':'mission'}.entries) _field(f.key,_text(r,f.value)),
        const Divider(),
        const Text('Authorized representative', style: TextStyle(color: _forest, fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        FutureBuilder<dynamic>(future: future, builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) return const LinearProgressIndicator();
          if (snapshot.hasError) return const Text('Unable to load representative. Close and reopen to retry.');
          final rows = (snapshot.data as List).map((v) => Map<String,dynamic>.from(v as Map)).toList();
          if (rows.isEmpty) return const Text('No administrator assigned. Use Admin Assignments to appoint a representative.');
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (rows.length > 1) const Text('Multiple approved administrators found. Review Admin Assignments.', style: TextStyle(color: Colors.red)),
            for (final person in rows) ...[
              _field('Representative name', _text(person,'name')),
              _field('Private account email', _text(person,'email')),
              _field('Resident access tier', _text(person,'tier')),
              _field('Appointment date', _text(person,'reviewed_at')),
              _field('Workspace eligibility', _text(person,'access_status')),
              const Divider(),
            ],
          ]);
        }),
        const SizedBox(height: 8),
        const Text('Private LGU information. Public contact details are managed in the Organization Admin profile. Change representatives through Admin Assignments.', style: TextStyle(color: _muted)),
      ]))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]));
  }

  @override
  Widget build(BuildContext context) {
    final categories = _rows.map((r)=>_text(r,'category')).toSet().toList()..sort();
    final statuses = _rows.map((r)=>_text(r,'status')).toSet().toList()..sort();
    final q = _search.text.trim().toLowerCase();
    final filtered = _rows.where((r) => (_category == null || _text(r,'category') == _category) && (_status == null || _text(r,'status') == _status) && ['name','category','id','location'].any((k)=>_text(r,k).toLowerCase().contains(q))).toList()..sort((a,b)=>_text(a,'name').compareTo(_text(b,'name')));
    final pages = (filtered.length / _size).ceil();
    final page = _page.clamp(0, pages == 0 ? 0 : pages-1).toInt();
    return Material(color: _paper, child: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('KAISA / ORGANIZATION MANAGEMENT',style: TextStyle(color: _forest,fontSize: 11,fontWeight: FontWeight.w700,letterSpacing: 1)),
      const SizedBox(height: 8),
      Wrap(alignment: WrapAlignment.spaceBetween,crossAxisAlignment: WrapCrossAlignment.center,spacing: 16,runSpacing: 10,children: [const Text('Organization Registry',style: TextStyle(color: _forest,fontSize: 28,fontWeight: FontWeight.w800)), OutlinedButton.icon(onPressed: _loading || _saving ? null : _load,icon: const Icon(Icons.refresh),label: const Text('Refresh')), FilledButton.icon(onPressed: _loading || _saving || _error != null || widget.previewOnly || !_authorized ? null : _register, icon: const Icon(Icons.add), label: Text(_saving ? 'Saving...' : 'Register organization'))]),
      const Text('Register and maintain official organization records.'),
      const SizedBox(height: 16),
      if (_loading) const Padding(padding: EdgeInsets.all(32),child: Center(child: CircularProgressIndicator()))
      else if (_error != null) Card(child: Padding(padding: const EdgeInsets.all(20),child: Column(children: [Text(_error!),const SizedBox(height: 12),OutlinedButton(onPressed: _load,child: const Text('Retry'))])))
      else ...[
        Wrap(spacing: 8,runSpacing: 8,children: [_metric('Visible organizations','${_rows.length}'),_metric('Published organizations','${_rows.where((r)=>r['status']=='published').length}'),_metric('Drafts','${_rows.where((r)=>r['status']=='draft').length}'),_metric('Unpublished','${_rows.where((r)=>r['status']=='unpublished').length}'),_metric('Archived','${_rows.where((r)=>r['status']=='archived').length}')]),
        const SizedBox(height: 16),
        Card(child: Padding(padding: const EdgeInsets.all(16),child: Column(crossAxisAlignment: CrossAxisAlignment.start,children: [
          const Text('Organization directory',style: TextStyle(fontSize: 19,fontWeight: FontWeight.bold,color: _forest)),const SizedBox(height: 12),
          TextField(controller: _search,onChanged: (_)=>setState(()=>_page=0),decoration: const InputDecoration(prefixIcon: Icon(Icons.search),hintText: 'Search name, category, ID or location',border: OutlineInputBorder())),const SizedBox(height: 12),
          Wrap(spacing: 12,runSpacing: 8,children: [
            SizedBox(width: 210,child: DropdownButtonFormField<String>(key: ValueKey('cat-$_category'),initialValue: _category ?? '',isExpanded: true,decoration: const InputDecoration(labelText: 'Category',border: OutlineInputBorder()),items: [const DropdownMenuItem(value:'',child: Text('All categories')),for(final c in categories) DropdownMenuItem(value:c,child:Text(c))],onChanged:(v)=>setState((){_category=v==''?null:v;_page=0;}))),
            SizedBox(width: 210,child: DropdownButtonFormField<String>(key: ValueKey('status-$_status'),initialValue: _status ?? '',isExpanded:true,decoration: const InputDecoration(labelText:'Publication status',border:OutlineInputBorder()),items:[const DropdownMenuItem(value:'',child:Text('All statuses')),for(final s in statuses) DropdownMenuItem(value:s,child:Text(s))],onChanged:(v)=>setState((){_status=v==''?null:v;_page=0;}))),
            TextButton(onPressed:()=>setState((){_search.clear();_category=null;_status=null;_page=0;}),child:const Text('Clear filters'))]),
          const SizedBox(height: 12),Text('${filtered.length} matching organizations'),
          if(filtered.isEmpty) const Padding(padding: EdgeInsets.all(24),child: Center(child: Text('No visible matching records.'))),
          for(final r in filtered.skip(page*_size).take(_size)) ...[const Divider(),ListTile(contentPadding: EdgeInsets.zero,leading: const CircleAvatar(backgroundColor:Color(0xFFE7F2EC),child:Icon(Icons.apartment,color:_forest)),title:Text(_text(r,'name'),style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text('${_text(r,'category')} · ${_text(r,'status')}\n${_text(r,'location')}'),isThreeLine:true,trailing: _statusMenu(r),onTap:()=>_details(r))],
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[IconButton(onPressed:page>0?()=>setState(()=>_page=page-1):null,icon:const Icon(Icons.chevron_left)),Text('Page ${page+1} of ${pages==0?1:pages}'),IconButton(onPressed:page+1<pages?()=>setState(()=>_page=page+1):null,icon:const Icon(Icons.chevron_right))]),
        ]))),
      ],
    ]));
  }
}

class _RegistrationDialog extends StatefulWidget {
  const _RegistrationDialog({this.record});
  final Map<String, dynamic>? record;
  @override
  State<_RegistrationDialog> createState() => _RegistrationDialogState();
}
class _RegistrationDialogState extends State<_RegistrationDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _category = TextEditingController(),
      _description = TextEditingController(), _mission = TextEditingController(),
      _location = TextEditingController();
  bool _publish = false, _confirmed = false;
  @override
  void initState() {
    super.initState();
    final r = widget.record;
    if (r == null) return;
    _name.text = r['name']?.toString() ?? '';
    _category.text = r['category']?.toString() ?? '';
    _description.text = r['description']?.toString() ?? '';
    _mission.text = r['mission']?.toString() ?? '';
    _location.text = r['location']?.toString() ?? '';
    _publish = r['status'] == 'published';
  }
  @override
  void dispose() {
    for (final c in [_name, _category, _description, _mission, _location]) { c.dispose(); }
    super.dispose();
  }
  Widget field(TextEditingController c, String label, {int max = 150, int lines = 1, bool mandatory = true, bool email = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextFormField(controller: c, maxLength: max, maxLines: lines,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      validator: (v) {
        final s = (v ?? '').trim();
        if (mandatory && s.isEmpty) return 'Required';
        if (c == _name && s.length < 3) return 'Enter at least 3 characters';
        if (email && s.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s)) return 'Enter a valid email';
        return null;
      }));
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.record == null ? 'Register organization' : 'Edit organization'),
    content: SizedBox(width: 560, child: SingleChildScrollView(child: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Maintain the actual organization record. This does not appoint an administrator or certify legal accreditation.'),
      const SizedBox(height: 16),
      field(_name, 'Official organization name'), field(_category, 'Category', max: 100),
      field(_description, 'Description', max: 4000, lines: 3), field(_mission, 'Mission', max: 4000, lines: 3),
      field(_location, 'Location', max: 250),
      const Text('Public contact email is maintained by the Organization Admin.'),
      if (widget.record == null) SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Publish immediately'), subtitle: const Text('Published records are visible to residents under existing access rules. Otherwise save a draft.'), value: _publish, onChanged: (v) => setState(() { _publish = v; _confirmed = false; })),
      if (widget.record != null) Text("Current status: ${widget.record!['status']}. Use the organization actions menu to change it."),
      if (widget.record == null && _publish) CheckboxListTile(contentPadding: EdgeInsets.zero, title: const Text('I have reviewed the organization information and am authorized to publish it.'), value: _confirmed, onChanged: (v) => setState(() => _confirmed = v ?? false)),
    ])))),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: widget.record == null && _publish && !_confirmed ? null : () {
      if (!_form.currentState!.validate()) return;
      Navigator.pop(context, <String, dynamic>{'p_name': _name.text.trim(), 'p_category': _category.text.trim(), 'p_description': _description.text.trim(), 'p_mission': _mission.text.trim(), 'p_location': _location.text.trim(), 'p_contact_email': '', 'p_publish': _publish, if (widget.record != null) 'p_id': widget.record!['id']});
    }, child: Text(widget.record != null ? 'Save changes' : _publish ? 'Save and publish' : 'Save draft'))]);
}

// Compatibility name retained for existing imports. This page is live-only.
class CommunityOrganizationRegistryPage extends OrganizationRegistryPreviewPage {
  const CommunityOrganizationRegistryPage({Key? key}) : super(key: key, previewOnly: false);
}

class _StatusDialog extends StatefulWidget {
  const _StatusDialog({required this.action, required this.name});
  final String action, name;
  @override
  State<_StatusDialog> createState() => _StatusDialogState();
}
class _StatusDialogState extends State<_StatusDialog> {
  final _reason = TextEditingController();
  bool _confirmed = false;
  @override
  void dispose() { _reason.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.action} organization'),
    content: SizedBox(width: 530, child: SingleChildScrollView(child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.name, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        Text(widget.action == 'Archive' ? 'Archiving retains records and is final through this interface.' : widget.action == 'Unpublish' ? 'Public organization discovery and existing organization workspace access checks will restrict access. Existing records are retained. Upcoming or ongoing published events must be resolved first.' : 'This makes the organization visible to residents and restores access for eligible assigned administrators.'),
        const SizedBox(height: 16),
        TextField(controller: _reason, maxLength: 1000, maxLines: 3, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Reason (required)', border: OutlineInputBorder())),
        CheckboxListTile(contentPadding: EdgeInsets.zero, value: _confirmed, onChanged: (v) => setState(() => _confirmed = v ?? false), title: const Text('I have reviewed the impact and authorize this change.')),
      ],
    ))),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: !_confirmed || _reason.text.trim().length < 3 ? null : () => Navigator.pop(context, _reason.text.trim()), child: Text(widget.action))],
  );
}
