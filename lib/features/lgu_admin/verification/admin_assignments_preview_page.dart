import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _green = Color(0xFF154E2E);
const _paper = Color(0xFFF5F8F4);
typedef _Record = Map<String, dynamic>;
List<_Record> _rows(dynamic value) => (value as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
String _str(_Record r, String key) => '${r[key] ?? ''}';
String _error(Object e) => e is PostgrestException ? e.message : 'Request failed. Please retry.';

// Compatibility with the existing shell. No mock or preview records.
class AdminAssignmentsPreviewPage extends CommunityAdminAssignmentsPage {
  const AdminAssignmentsPreviewPage({super.key});
}

class CommunityAdminAssignmentsPage extends StatefulWidget {
  const CommunityAdminAssignmentsPage({super.key});
  @override
  State<CommunityAdminAssignmentsPage> createState() => _CommunityAdminAssignmentsPageState();
}

class _CommunityAdminAssignmentsPageState extends State<CommunityAdminAssignmentsPage> {
  final _client = Supabase.instance.client;
  final _search = TextEditingController();
  List<_Record> _organizations = [];
  bool _loading = true;
  String? _failure;
  String _filter = 'All';
  int _pendingInvites = 0;
  List<_Record> _admins(_Record org) => _rows(org['admins']);
  @override
  void initState() { super.initState(); _load(); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }
  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _failure = null; });
    try {
      final result = Map<String,dynamic>.from(await _client.rpc('kaisa_community_admin_assignments') as Map);
      if (!mounted) return;
      setState(() { _organizations = _rows(result['organizations']); _pendingInvites = (result['pending_invites'] as num).toInt(); _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _failure = _error(e); _loading = false; });
    }
  }
  Future<void> _change(_Record org, {_Record? old, bool revoke = false}) async {
    final result = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _AssignmentDialog(org: org, old: old, revoke: revoke));
    if (!mounted || result != true) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Administrative assignment updated.')));
    await _load();
  }
  Future<void> _history(_Record org) async {
    await showDialog<void>(context: context, builder: (_) => _HistoryDialog(org: org));
  }
  Widget _stat(String label, int value, IconData icon) => SizedBox(width: 220, child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon,color:_green),const SizedBox(height:8),Text('$value',style:const TextStyle(fontSize:26,fontWeight:FontWeight.bold,color:_green)),Text(label)]))));
  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final visible = _organizations.where((o) {
      final a = _admins(o);
      final status = _str(o,'status');
      return (_filter=='All'||(_filter=='Assigned'&&a.isNotEmpty)||(_filter=='Unassigned'&&a.isEmpty)||_filter==status) && '${o['name']} ${o['id']} ${a.map((r)=>r['name']).join(' ')}'.toLowerCase().contains(q);
    }).toList();
    return Material(color:_paper,child:ListView(padding:const EdgeInsets.all(24),children:[
      const Text('KAISA / ORGANIZATION MANAGEMENT',style:TextStyle(color:_green,fontSize:12,fontWeight:FontWeight.w600)),
      Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:12,runSpacing:8,children:[const Text('Admin Assignments',style:TextStyle(fontSize:28,fontWeight:FontWeight.bold,color:_green)),OutlinedButton.icon(onPressed:_loading?null:_load,icon:const Icon(Icons.refresh),label:const Text('Refresh'))]),
      const Text('Appoint authorized representatives and manage organization administrative access.'),
      const SizedBox(height:16),
      if(_loading) const LinearProgressIndicator() else if(_failure!=null) Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(children:[Text(_failure!),TextButton(onPressed:_load,child:const Text('Retry'))]))) else ...[
        Wrap(spacing:8,runSpacing:8,children:[_stat('Organization records',_organizations.length,Icons.business),_stat('Assigned organizations',_organizations.where((o)=>_admins(o).isNotEmpty).length,Icons.verified_user_outlined),_stat('Awaiting appointment',_organizations.where((o)=>['draft','published'].contains(o['status'])&&_admins(o).isEmpty).length,Icons.person_add_alt_1),_stat('Pending Admin invitations',_pendingInvites,Icons.mail_outline)]),
        if(_pendingInvites>0) const Card(child:ListTile(leading:Icon(Icons.info_outline),title:Text('Legacy Admin invitations awaiting review'),subtitle:Text('Invitation review is not connected to this module yet. Coordinate with the authorized administrator.'))),
        const SizedBox(height:16),
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Organization representatives',style:TextStyle(fontSize:20,fontWeight:FontWeight.w600)),const SizedBox(height:12),
          TextField(controller:_search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search organization, representative or UUID',border:OutlineInputBorder())),const SizedBox(height:12),
          Wrap(spacing:8,runSpacing:8,children:[for(final f in ['All','Assigned','Unassigned','draft','published','unpublished','archived']) ChoiceChip(label:Text(f),selected:_filter==f,onSelected:(_)=>setState(()=>_filter=f))]),
          const SizedBox(height:12),Text('${visible.length} matching organizations'),
          if(visible.isEmpty) const Padding(padding:EdgeInsets.all(20),child:Text('No matching organizations.')),
          for(final o in visible) ...[const Divider(),_organization(o)],
        ]))),
      ],
    ]));
  }
  Widget _organization(_Record o) {
    final a = _admins(o); final status = _str(o,'status'); final appointable = ['draft','published'].contains(status);
    return Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      ListTile(contentPadding:EdgeInsets.zero,leading:const CircleAvatar(backgroundColor:Color(0xFFE7F2EC),child:Icon(Icons.business,color:_green)),title:Text(_str(o,'name'),style:const TextStyle(fontWeight:FontWeight.w600)),subtitle:Text('$status · ${a.length} approved Admin membership(s)'),trailing:IconButton(tooltip:'Assignment history',onPressed:()=>_history(o),icon:const Icon(Icons.history))),
      if(status!='published') const Text('Organization workspace access is inactive while not published.',style:TextStyle(color:Colors.black54)),
      if(a.isEmpty) Wrap(spacing:8,children:[if(appointable) FilledButton.icon(onPressed:()=>_change(o),icon:const Icon(Icons.person_add),label:const Text('Assign administrator')) else const Text('Appointments unavailable for this status.')]),
      for(final admin in a) Padding(padding:const EdgeInsets.symmetric(vertical:6),child:Wrap(spacing:12,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[Icon(Icons.verified_user_outlined,color:_green),Text(_str(admin,'name')),if(appointable&&a.length==1) OutlinedButton(onPressed:()=>_change(o,old:admin),child:const Text('Replace')),TextButton(onPressed:()=>_change(o,old:admin,revoke:true),child:const Text('Revoke'))])),
      if(a.length>1) const Text('Multiple existing administrators: review and resolve individually before replacement.'),
    ]));
  }
}

class _AssignmentDialog extends StatefulWidget {
  const _AssignmentDialog({required this.org,required this.old,required this.revoke});
  final _Record org; final _Record? old; final bool revoke;
  @override State<_AssignmentDialog> createState()=>_AssignmentDialogState();
}
class _AssignmentDialogState extends State<_AssignmentDialog> {
  final _client=Supabase.instance.client;
  final _query=TextEditingController(), _reason=TextEditingController(), _reference=TextEditingController();
  List<_Record> _candidates=[]; _Record? _selected;
  bool _confirmed=false,_busy=false,_searching=false;
  String? _failure; bool _searched=false;
  @override void dispose(){_query.dispose();_reason.dispose();_reference.dispose();super.dispose();}
  Future<void> _find() async {
    if(_query.text.trim().length<3){setState(()=>_failure='Enter at least 3 characters.');return;}
    setState((){_searching=true;_failure=null;_selected=null;_candidates=[];});
    try{final r=await _client.rpc('kaisa_community_eligible_representatives',params:{'p_query':_query.text.trim()});if(!mounted)return;setState((){_candidates=_rows(r).where((r)=>r['id']!=widget.old?['id']).toList();_searched=true;});}catch(e){if(mounted)setState(()=>_failure=_error(e));}finally{if(mounted)setState(()=>_searching=false);}
  }
  Future<void> _save() async {
    if(!_confirmed||_reason.text.trim().length<3||(!widget.revoke&&(_selected==null||_reference.text.trim().length<3))){setState(()=>_failure='Complete the required fields and confirmation.');return;}
    setState((){_busy=true;_failure=null;});
    try{await _client.rpc('kaisa_community_change_org_admin',params:{'p_organization_id':widget.org['id'],'p_old_user_id':widget.old?['id'],'p_new_user_id':widget.revoke?null:_selected!['id'],'p_reason':_reason.text.trim(),'p_reference':widget.revoke?null:_reference.text.trim()});if(mounted)Navigator.of(context).pop(true);}catch(e){if(mounted)setState((){_failure=_error(e);_busy=false;});}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:AlertDialog(title:Text(widget.revoke?'Revoke administrator':widget.old!=null?'Replace administrator':'Assign administrator'),content:SizedBox(width:560,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(_str(widget.org,'name'),style:const TextStyle(fontWeight:FontWeight.bold)),
    if(widget.old!=null) Text('Current administrator: ${widget.old!['name']}'),
    if(widget.revoke||widget.old!=null) const Padding(padding:EdgeInsets.symmetric(vertical:8),child:Text('The former administrator becomes an ordinary approved member. Staff grants and pending invitations to that person for this organization are removed or cancelled.')),
    if(!widget.revoke)...[const SizedBox(height:12),TextField(controller:_query,enabled:!_busy&&!_searching,onChanged:(_)=>setState((){_selected=null;_candidates=[];_searched=false;}),onSubmitted:(_){if(!_searching&&!_busy)_find();},decoration:const InputDecoration(labelText:'Search eligible resident name, email or UUID',border:OutlineInputBorder())),const SizedBox(height:8),OutlinedButton(onPressed:_busy||_searching?null:_find,child:const Text('Search verified residents')),
    if(_searching)const LinearProgressIndicator(),if(_searched&&_candidates.isEmpty)const Text('No eligible residents found.'),
    for(final r in _candidates) ListTile(contentPadding:EdgeInsets.zero,title:Text(_str(r,'name')),subtitle:Text('${r['email']??''}\n${r['barangay']??'Barangay not provided'} · ${r['id']}'),leading:Icon(_selected?['id']==r['id']?Icons.radio_button_checked:Icons.radio_button_off,color:_green),onTap:_busy?null:()=>setState(()=>_selected=r)),
    const SizedBox(height:12),TextField(controller:_reference,enabled:!_busy,maxLength:250,decoration:const InputDecoration(labelText:'Authorization evidence reference *',border:OutlineInputBorder())),],
    const SizedBox(height:8),TextField(controller:_reason,enabled:!_busy,maxLength:1000,maxLines:3,decoration:const InputDecoration(labelText:'Reason *',border:OutlineInputBorder())),
    CheckboxListTile(contentPadding:EdgeInsets.zero,value:_confirmed,onChanged:_busy?null:(v)=>setState(()=>_confirmed=v??false),title:Text(widget.revoke?'I confirm this removal of administrative authority.':'I have reviewed the evidence and confirmed the resident’s authority.')),
    if(_failure!=null)Text(_failure!,style:TextStyle(color:Theme.of(context).colorScheme.error)),if(_busy)const LinearProgressIndicator(),
  ]))),actions:[TextButton(onPressed:_busy?null:()=>Navigator.of(context).pop(false),child:const Text('Cancel')),FilledButton(onPressed:_busy||_searching?null:_save,child:Text(widget.revoke?'Confirm revocation':'Confirm appointment'))]));
}
class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog({required this.org});final _Record org;
  @override State<_HistoryDialog> createState()=>_HistoryDialogState();
}
class _HistoryDialogState extends State<_HistoryDialog>{
  late final Future<List<_Record>> _future;
  @override void initState(){super.initState();_future=_load();}
  Future<List<_Record>> _load()async=>_rows(await Supabase.instance.client.rpc('kaisa_community_assignment_history',params:{'p_organization_id':widget.org['id']}));
  @override Widget build(BuildContext context)=>AlertDialog(title:Text('Assignment history — ${widget.org['name']}'),content:SizedBox(width:620,child:FutureBuilder<List<_Record>>(future:_future,builder:(context,s){if(s.hasError)return Text(_error(s.error!));if(!s.hasData)return const Center(child:CircularProgressIndicator());final records=s.data!;return SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[const Text('Records created through the new assignment service.'),if(records.isEmpty)const Text('No recorded assignment changes yet.'),for(final r in records)ListTile(title:Text('${r['action']} · ${r['name']}'),subtitle:Text('${r['previous_role']??'None'} → ${r['new_role']}\n${r['reason']}\nReference: ${r['authorization_reference']??'—'}\n${r['created_at']}\nReviewer: ${r['performed_by']}'))]));})),actions:[TextButton(onPressed:()=>Navigator.of(context).pop(),child:const Text('Close'))]);
}
