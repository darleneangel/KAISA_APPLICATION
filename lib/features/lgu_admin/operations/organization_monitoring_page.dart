import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _forest = Color(0xFF154E2E);
const _paper = Color(0xFFF5F8F4);
const _muted = Color(0xFF687B70);

class OrganizationMonitoringPage extends StatefulWidget {
  const OrganizationMonitoringPage({super.key, this.previewOnly = false});
  final bool previewOnly;
  @override
  State<OrganizationMonitoringPage> createState() => _MonitoringState();
}

class _MonitoringState extends State<OrganizationMonitoringPage> {
  final _search = TextEditingController();
  bool _mock = false, _loading = true;
  String? _error, _notice;
  String? _category, _status;
  int _page = 0, _request = 0;
  List<Map<String, dynamic>> _rows = [];
  static const _size = 8;

  @override
  void initState() {
    super.initState();
    _mock = widget.previewOnly && kDebugMode;
    _load();
  }

  @override
  void dispose() { _search.dispose(); super.dispose(); }

  String _text(Map<String, dynamic> r, String key) {
    final s = r[key]?.toString().trim() ?? '';
    return s.isEmpty ? 'Not provided' : s;
  }
  String _count(Map<String, dynamic> r, String key) => r[key]?.toString() ?? 'Unavailable';
  bool get _authorized {
    final meta = Supabase.instance.client.auth.currentUser?.appMetadata;
    return meta != null && meta['is_super_admin'] == true && meta['kaisa_lgu_role'] == 'lgu_operations_admin';
  }

  Future<void> _load() async {
    final token = ++_request;
    setState(() { _loading = true; _error = null; _notice = null; _rows = []; _page = 0; _category = null; _status = null; });
    List<Map<String, dynamic>> rows = [];
    String? notice, error;
    try {
      if (widget.previewOnly && !kDebugMode) {
        throw StateError('Development preview is unavailable.');
      } else if (_mock && kDebugMode) {
        rows = _samples();
      } else {
        if (!_authorized) throw StateError('Operations administrator access required.');
        final client = Supabase.instance.client;
        try {
          final result = await client.rpc('kaisa_operations_organization_monitoring');
          rows = (result as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
        } on PostgrestException catch (e) {
          if (e.code != 'PGRST202') rethrow;
          // Existing RLS permits published organizations only. Do not fake totals.
          const batch = 200;
          for (int offset = 0; ; offset += batch) {
            final result = await client.from('kaisa_organizations')
                .select('id,name,category,description,mission,contact_email,location,status,created_at,updated_at')
                .order('id').range(offset, offset + batch - 1);
            rows.addAll(result.map((r) => Map<String, dynamic>.from(r)));
            if (result.length < batch) break;
          }
          notice = 'Directory-only mode: published organizations visible under existing access policies. Install the monitoring RPC to enable aggregate statistics.';
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('Organization monitoring: $e');
      error = 'Unable to load organization records. Check administrator access and the monitoring service, then retry.';
    }
    if (!mounted || token != _request) return;
    setState(() { _rows = error == null ? rows : []; _notice = notice; _error = error; _loading = false; });
  }

  List<Map<String, dynamic>> _samples() => [
    {'id':'DEMO-ORG-001','name':'Community Volunteers','category':'Community','status':'published','description':'Fictional volunteer organization.','mission':'Community service.','location':'Sample Barangay A','approved_members':128,'pending_requests':12,'administrators':1,'followers':210,'staff_designations':5,'events':8,'upcoming_events':2,'registrations':120,'attendance':89,'announcements':4},
    {'id':'DEMO-ORG-002','name':'Youth Volunteers','category':'Youth','status':'published','description':'Fictional youth group.','mission':'Youth leadership.','location':'Sample Barangay B','approved_members':42,'pending_requests':3,'administrators':1,'followers':65,'staff_designations':2,'events':4,'upcoming_events':1,'registrations':50,'attendance':32,'announcements':2},
    {'id':'DEMO-ORG-003','name':'Coastal Care Alliance','category':'Environment','status':'draft','description':'Fictional environmental group.','approved_members':0,'pending_requests':0,'administrators':0,'followers':0,'staff_designations':0,'events':0,'upcoming_events':0,'registrations':0,'attendance':0,'announcements':0},
  ];

  Widget _metric(String label, String value) => SizedBox(width: 180, child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(value, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: _forest)), Text(label, style: const TextStyle(color: _muted))]))));
  Widget _field(String label, String value) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(color: _muted, fontSize: 12)), const SizedBox(height: 3), SelectableText(value)]));

  void _details(Map<String, dynamic> r) {
    showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: Text(_text(r,'name')),
      content: SizedBox(width: 650, child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(_mock ? 'Fictional organization · Read only' : 'Database record · Read only', style: const TextStyle(color: _muted)),
        const SizedBox(height: 16),
        for (final f in {'Organization ID':'id','Category':'category','Publication status':'status','Location':'location','Description':'description','Mission':'mission','Contact email':'contact_email','Website':'website','Vision':'vision'}.entries) _field(f.key,_text(r,f.value)),
        const Divider(),
        const Text('Operational overview',style: TextStyle(fontSize: 18,fontWeight: FontWeight.bold,color: _forest)),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final f in {'Approved membership records':'approved_members','Pending membership requests':'pending_requests','Approved admin roles':'administrators','Followers':'followers','Staff designations':'staff_designations','Linked events':'events','Upcoming published events':'upcoming_events','Registered / attended records':'registrations','Recorded check-ins':'attendance','Announcements':'announcements'}.entries) _metric(f.key,_count(r,f.value))]),
        const SizedBox(height: 12),
        if (r['event_link_ambiguous'] == true) const Text('Event totals unavailable: organization name is not unique.'),
        const Text('Event totals currently use exact organization-name matches. Check-ins are recorded attendance instances, not unique residents. Untracked attendance is unknown. Publication status is not legal registration status.',style: TextStyle(color: _muted,fontSize: 12)),
      ]))), actions: [TextButton(onPressed: () => Navigator.pop(ctx),child: const Text('Close'))]));
  }

  @override
  Widget build(BuildContext context) {
    final categories = _rows.map((r)=>_text(r,'category')).toSet().toList()..sort();
    final statuses = _rows.map((r)=>_text(r,'status')).toSet().toList()..sort();
    final q = _search.text.trim().toLowerCase();
    final filtered = _rows.where((r) => (_category == null || _text(r,'category') == _category) && (_status == null || _text(r,'status') == _status) && ['name','category','id','location'].any((k)=>_text(r,k).toLowerCase().contains(q))).toList()..sort((a,b)=>_text(a,'name').compareTo(_text(b,'name')));
    final pages = (filtered.length / _size).ceil();
    final page = _page.clamp(0, pages == 0 ? 0 : pages-1).toInt();
    String total(String key) => _rows.isEmpty || _rows.any((r)=>r[key] is! num) ? 'Unavailable' : _rows.fold<num>(0,(s,r)=>s+(r[key] as num)).toString();
    return Material(color: _paper, child: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('KAISA / COMMUNITY OPERATIONS',style: TextStyle(color: _forest,fontSize: 11,fontWeight: FontWeight.w700,letterSpacing: 1)),
      const SizedBox(height: 8),
      Wrap(alignment: WrapAlignment.spaceBetween,crossAxisAlignment: WrapCrossAlignment.center,spacing: 16,runSpacing: 10,children: [const Text('Organization Monitoring',style: TextStyle(color: _forest,fontSize: 28,fontWeight: FontWeight.w800)), OutlinedButton.icon(onPressed: _loading ? null : _load,icon: const Icon(Icons.refresh),label: const Text('Refresh'))]),
      const Text('Read-only oversight of organization activities and community engagement.'),
      const SizedBox(height: 16),
      Card(child: ListTile(leading: Icon(_mock ? Icons.science_outlined : Icons.storage_outlined,color: _forest),title: Text(_mock ? 'Mock Data Mode' : 'Live database mode'),subtitle: Text(_mock ? 'Fictional records only' : 'Existing KAISA organization data'),trailing: kDebugMode && !widget.previewOnly ? Switch(value: _mock,onChanged: (v){setState(()=>_mock=v);_load();}) : null)),
      if (_loading) const Padding(padding: EdgeInsets.all(32),child: Center(child: CircularProgressIndicator()))
      else if (_error != null) Card(child: Padding(padding: const EdgeInsets.all(20),child: Column(children: [Text(_error!),const SizedBox(height: 12),OutlinedButton(onPressed: _load,child: const Text('Retry'))])))
      else ...[
        if (_notice != null) Card(child: Padding(padding: const EdgeInsets.all(16),child: Text(_notice!))),
        Wrap(spacing: 8,runSpacing: 8,children: [_metric('Visible organizations','${_rows.length}'),_metric('Published organizations','${_rows.where((r)=>r['status']=='published').length}'),_metric('Approved memberships',total('approved_members')),_metric('Linked events',total('events')),_metric('Recorded check-ins',total('attendance'))]),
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
          for(final r in filtered.skip(page*_size).take(_size)) ...[const Divider(),ListTile(contentPadding: EdgeInsets.zero,leading: const CircleAvatar(backgroundColor:Color(0xFFE7F2EC),child:Icon(Icons.apartment,color:_forest)),title:Text(_text(r,'name'),style:const TextStyle(fontWeight:FontWeight.w700)),subtitle:Text('${_text(r,'category')} · ${_text(r,'status')}\nMembers: ${_count(r,'approved_members')} · Events: ${_count(r,'events')}'),isThreeLine:true,trailing:const Icon(Icons.chevron_right),onTap:()=>_details(r))],
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[IconButton(onPressed:page>0?()=>setState(()=>_page=page-1):null,icon:const Icon(Icons.chevron_left)),Text('Page ${page+1} of ${pages==0?1:pages}'),IconButton(onPressed:page+1<pages?()=>setState(()=>_page=page+1):null,icon:const Icon(Icons.chevron_right))]),
        ]))),
      ],
    ]));
  }
}
