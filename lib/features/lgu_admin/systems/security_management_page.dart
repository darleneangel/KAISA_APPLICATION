import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _statuses = ['open','investigating','resolved','dismissed'];
const _categories = ['account_access','permissions','data_privacy','suspicious_activity','other'];
const _severities = ['low','medium','high','critical'];

String _label(Object? value) => (value?.toString() ?? '—').split('_').map(
  (word) => word.isEmpty ? '' : '${word[0].toUpperCase()}${word.substring(1)}',
).join(' ');

String _date(Object? value) {
  final d = DateTime.tryParse(value?.toString() ?? '')?.toUtc().add(const Duration(hours: 8));
  if (d == null) return '—';
  String two(int n) => n.toString().padLeft(2,'0');
  return '${d.year}-${two(d.month)}-${two(d.day)} · ${two(d.hour)}:${two(d.minute)} PHT';
}

class SecurityManagementPage extends StatefulWidget {
  const SecurityManagementPage({super.key, this.callRpc});
  final Future<dynamic> Function(String, Map<String,dynamic>)? callRpc;

  @override
  State<SecurityManagementPage> createState() => _SecurityManagementPageState();
}

class _SecurityManagementPageState extends State<SecurityManagementPage> {
  static const _pageSize=20;
  final _controller=TextEditingController();
  StreamSubscription<AuthState>? _auth;
  Map<String,dynamic>? _data;
  bool _loading=true, _saving=false;
  String? _status, _error;
  String _search='';
  int _page=0, _request=0;

  @override
  void initState() {
    super.initState();
    if (widget.callRpc==null) {
      _auth=Supabase.instance.client.auth.onAuthStateChange.listen((_) {
        if (mounted) unawaited(_load());
      });
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _request++;
    _auth?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<dynamic> _rpc(String name, Map<String,dynamic> params) async {
    final custom=widget.callRpc;
    if (custom!=null) return custom(name,params).timeout(const Duration(seconds:30));
    final client=Supabase.instance.client;
    final uid=client.auth.currentUser?.id;
    if (uid==null) throw StateError('No session');
    final result=await client.rpc<dynamic>(name,params:params).timeout(const Duration(seconds:30));
    if (client.auth.currentUser?.id!=uid) throw StateError('Account changed');
    return result;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final request=++_request;
    setState(() { _loading=true; _error=null; _data=null; });
    try {
      final response=await _rpc('kaisa_systems_incident_list',{
        'p_status':_status, 'p_search':_search.isEmpty ? null : _search,
        'p_limit':_pageSize,'p_offset':_page*_pageSize,
      });
      if (!mounted || request!=_request) return;
      final data=Map<String,dynamic>.from(response as Map);
      if (data['summary'] is! Map || data['rows'] is! List || data['total'] is! num) {
        throw const FormatException('Invalid incident list');
      }
      final total=(data['total'] as num).toInt();
      if (_page>0 && _page*_pageSize>=total) {
        _page=total==0 ? 0 : (total-1)~/_pageSize;
        await _load();
        return;
      }
      setState(() { _data=data; _loading=false; });
    } catch (_) {
      if (!mounted || request!=_request) return;
      setState(() { _loading=false; _data=null;
        _error='Unable to load incidents. Check your Systems access and connection.'; });
    }
  }

  Future<void> _mutate(String name, Map<String,dynamic> params) async {
    if (!mounted || _saving) return;
    setState(() => _saving=true);
    try {
      await _rpc(name,params);
      if (!mounted) return;
      if (name=='kaisa_systems_incident_create') {
        setState(() { _status=null; _search=''; _controller.clear(); _page=0; });
      }
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Incident record saved.')));
    } catch (error) {
      if (!mounted) return;
      final conflict=error is PostgrestException && error.code=='40001';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(conflict
          ? 'This incident changed. Review the latest record before retrying.'
          : 'Save could not be confirmed. Refresh and check the record before retrying.')));
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _saving=false);
      }
    }
  }

  Future<void> _create() async {
    final params=await showDialog<Map<String,dynamic>>(
      context:context,builder:(_)=>const _CreateIncidentDialog(),
    );
    if (!mounted || params==null) return;
    await _mutate('kaisa_systems_incident_create',params);
  }

  List<String> _next(String status)=>switch(status) {
    'open'=>['investigating','dismissed'],
    'investigating'=>['resolved','dismissed'],
    'resolved'||'dismissed'=>['open'],
    _=>const [],
  };

  Future<void> _transition(Map<String,dynamic> row,String status) async {
    final reason=await showDialog<String>(
      context:context,builder:(_)=>_ReasonDialog(status:status),
    );
    if (!mounted || reason==null) return;
    await _mutate('kaisa_systems_incident_transition',{
      'p_id':row['id'],'p_expected_version':row['version'],
      'p_status':status,'p_reason':reason,
    });
  }

  Future<void> _history(Map<String,dynamic> row) async {
    final history=_rpc('kaisa_systems_incident_history',{'p_id':row['id']});
    await showDialog<void>(context:context,builder:(dialogContext)=>AlertDialog(
      title:const Text('Incident history'),
      content:SizedBox(width:620,height:400,child:FutureBuilder<dynamic>(
        future:history,builder:(context,snapshot) {
          if (snapshot.hasError) return const Center(child:Text('Unable to load incident history.'));
          if (!snapshot.hasData) return const Center(child:CircularProgressIndicator());
          if (snapshot.data is! List) return const Text('Invalid history response.');
          final rows=(snapshot.data as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
          if (rows.isEmpty) return const Text('No history recorded.');
          return ListView.separated(itemCount:rows.length,
            separatorBuilder:(_,_)=>const Divider(),
            itemBuilder:(context,index) {
              final h=rows[index];
              return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(h['previous_status']==null ? 'Created · ${_label(h['new_status'])}'
                  : '${_label(h['previous_status'])} → ${_label(h['new_status'])}',
                  style:Theme.of(context).textTheme.titleMedium),
                Text(_date(h['created_at'])),
                SelectableText(h['reason']?.toString() ?? '—'),
                SelectableText('Performed by: ${h['performed_by'] ?? '—'}',
                  style:Theme.of(context).textTheme.bodySmall),
              ]);
            });
        },
      )),
      actions:[TextButton(onPressed:()=>Navigator.of(dialogContext).pop(),child:const Text('Close'))],
    ));
  }

  Widget _badge(String status,Color color)=>Container(
    padding:const EdgeInsets.symmetric(horizontal:10,vertical:5),
    decoration:BoxDecoration(color:color.withValues(alpha:.1),borderRadius:BorderRadius.circular(20)),
    child:Text(_label(status),style:TextStyle(color:color,fontWeight:FontWeight.w600)),
  );

  Widget _metric(String label,Object? value,IconData icon)=>SizedBox(width:190,
    child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Icon(icon,color:Theme.of(context).colorScheme.primary),
        const SizedBox(height:8),
        Text(value?.toString()??'—',style:Theme.of(context).textTheme.headlineMedium),
        Text(label),
      ],
    ))),
  );

  Widget _incident(Map<String,dynamic> row) {
    final status=row['status']?.toString()??'';
    final severity=row['severity']?.toString()??'';
    final severityColor=switch(severity) {
      'critical'=>const Color(0xFFB3261E),
      'high'=>const Color(0xFFAD4B00),
      'medium'=>const Color(0xFF815900),
      _=>const Color(0xFF43665B),
    };
    final statusColor=switch(status) {
      'resolved'=>const Color(0xFF196B49),
      'investigating'=>const Color(0xFF815900),
      _=>const Color(0xFF53616B),
    };
    return Card(child:ExpansionTile(
      title:Text(row['title']?.toString()??'Incident'),
      subtitle:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const SizedBox(height:4),
        Wrap(spacing:8,runSpacing:6,children:[_badge(severity,severityColor),_badge(status,statusColor)]),
        const SizedBox(height:4),
        Text('${_label(row['category'])} · Updated ${_date(row['updated_at'])}'),
      ]),
      childrenPadding:const EdgeInsets.fromLTRB(16,0,16,18),
      expandedCrossAxisAlignment:CrossAxisAlignment.start,
      children:[
        const Divider(),
        SelectableText(row['description']?.toString()??'—'),
        const SizedBox(height:8),
        SelectableText('Incident ID: ${row['id']}'),
        Text('Created: ${_date(row['created_at'])}'),
        if (row['latest_reason']!=null) ...[
          const SizedBox(height:8),const Text('Latest reason'),
          SelectableText(row['latest_reason'].toString()),
        ],
        const SizedBox(height:12),
        Wrap(spacing:8,runSpacing:8,children:[
          OutlinedButton.icon(onPressed:_saving?null:()=>_history(row),
            icon:const Icon(Icons.history),label:const Text('View history')),
          for(final target in _next(status))
            OutlinedButton(onPressed:_saving?null:()=>_transition(row,target),
              child:Text(switch(target) {
                'investigating'=>'Start investigation','resolved'=>'Resolve',
                'dismissed'=>'Dismiss','open'=>'Reopen',_=>_label(target),
              })),
        ]),
      ],
    ));
  }

  void _applySearch() {
    setState(() { _search=_controller.text.trim(); _page=0; });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final summary=_data?['summary'] as Map?;
    final rows=(_data?['rows'] as List? ??[]).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
    final total=(_data?['total'] as num?)?.toInt()??0;
    return LayoutBuilder(builder:(context,constraints)=>ListView(
      padding:EdgeInsets.all(constraints.maxWidth<650?16:24),
      children:[
        Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,
          spacing:12,runSpacing:10,children:[
          Text('Security Management',style:Theme.of(context).textTheme.headlineMedium),
          Wrap(spacing:8,runSpacing:8,children:[
            OutlinedButton.icon(onPressed:_loading||_saving?null:_load,
              icon:const Icon(Icons.refresh),label:const Text('Refresh')),
            FilledButton.icon(onPressed:_loading||_saving||_error!=null?null:_create,
              icon:const Icon(Icons.add),label:const Text('Record incident')),
          ]),
        ]),
        const SizedBox(height:8),
        const Text('Record suspected security concerns, investigate them and document their resolution.'),
        const SizedBox(height:16),
        if(summary!=null)
          Wrap(spacing:8,runSpacing:8,children:[
            _metric('Open',summary['open'],Icons.flag_outlined),
            _metric('Investigating',summary['investigating'],Icons.search),
            _metric('Active critical',summary['critical_active'],Icons.warning_amber_outlined),
            _metric('Resolved',summary['resolved'],Icons.check_circle_outline),
            _metric('Dismissed',summary['dismissed'],Icons.clear),
          ]),
        const SizedBox(height:16),
        Wrap(spacing:12,runSpacing:10,crossAxisAlignment:WrapCrossAlignment.center,children:[
          SizedBox(width:constraints.maxWidth<400?constraints.maxWidth-32:340,
            child:TextField(controller:_controller,maxLength:120,enabled:!_saving,
              onSubmitted:(_)=>_applySearch(),decoration:InputDecoration(
                labelText:'Search title or incident ID',counterText:'',
                border:const OutlineInputBorder(),
                suffixIcon:IconButton(tooltip:'Search incidents',onPressed:_saving?null:_applySearch,icon:const Icon(Icons.search))))),
          SizedBox(width:220,child:DropdownButtonFormField<String>(
            key:ValueKey(_status),initialValue:_status??'',
            decoration:const InputDecoration(labelText:'Status',border:OutlineInputBorder()),
            items:[
              const DropdownMenuItem(value:'',child:Text('All statuses')),
              for(final value in _statuses) DropdownMenuItem(value:value,child:Text(_label(value))),
            ],
            onChanged:_saving?null:(value) {
              setState(() { _status=value==''?null:value; _page=0; });
              unawaited(_load());
            },
          )),
        ]),
        const SizedBox(height:16),
        if (_loading||_saving) const LinearProgressIndicator()
        else if(_error!=null) Card(child:Padding(padding:const EdgeInsets.all(16),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(_error!),TextButton(onPressed:_load,child:const Text('Retry')),
          ])))
        else ...[
          Text('$total matching incidents',style:Theme.of(context).textTheme.titleMedium),
          const SizedBox(height:8),
          if(rows.isEmpty) const Card(child:Padding(padding:EdgeInsets.all(32),
            child:Center(child:Text('No recorded incidents match these filters.')))),
          for(final row in rows) _incident(row),
          Wrap(alignment:WrapAlignment.end,crossAxisAlignment:WrapCrossAlignment.center,spacing:8,children:[
            Text(total==0?'0 incidents':'${_page*_pageSize+1}–${_page*_pageSize+rows.length} of $total'),
            IconButton(tooltip:'Previous page',onPressed:_page==0?null:(){
              setState(()=>_page--);unawaited(_load());
            },icon:const Icon(Icons.chevron_left)),
            IconButton(tooltip:'Next page',onPressed:(_page+1)*_pageSize>=total?null:(){
              setState(()=>_page++);unawaited(_load());
            },icon:const Icon(Icons.chevron_right)),
          ]),
        ],
        const SizedBox(height:16),
        const Text('Incidents are recorded manually. A resolved or dismissed record can be reopened with a reason. Status changes do not automatically modify account access.'),
      ],
    ));
  }
}

class _CreateIncidentDialog extends StatefulWidget {
  const _CreateIncidentDialog();
  @override
  State<_CreateIncidentDialog> createState()=>_CreateIncidentDialogState();
}
class _CreateIncidentDialogState extends State<_CreateIncidentDialog> {
  final _form=GlobalKey<FormState>();
  final _title=TextEditingController(),_description=TextEditingController();
  String _category='account_access',_severity='medium';
  @override
  void dispose(){_title.dispose();_description.dispose();super.dispose();}

  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:const Text('Record security incident'),
    content:SizedBox(width:480,child:SingleChildScrollView(child:Form(key:_form,child:Column(
      mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        TextFormField(controller:_title,maxLength:120,
          decoration:const InputDecoration(labelText:'Incident title',border:OutlineInputBorder()),
          validator:(v)=>(v?.trim().length??0)<5?'Enter at least 5 characters.':null),
        const SizedBox(height:8),
        DropdownButtonFormField<String>(initialValue:_category,
          decoration:const InputDecoration(labelText:'Category',border:OutlineInputBorder()),
          items:[for(final c in _categories)DropdownMenuItem(value:c,child:Text(_label(c)))],
          onChanged:(v){if(v!=null)setState(()=>_category=v);}),
        const SizedBox(height:14),
        DropdownButtonFormField<String>(initialValue:_severity,
          decoration:const InputDecoration(labelText:'Severity',border:OutlineInputBorder()),
          items:[for(final s in _severities)DropdownMenuItem(value:s,child:Text(_label(s)))],
          onChanged:(v){if(v!=null)setState(()=>_severity=v);}),
        const SizedBox(height:14),
        TextFormField(controller:_description,minLines:3,maxLines:5,maxLength:2000,
          decoration:const InputDecoration(labelText:'Incident description',border:OutlineInputBorder()),
          validator:(v)=>(v?.trim().length??0)<10?'Enter at least 10 characters.':null),
        const Text('Record facts and relevant context only. Do not include passwords, tokens, identity documents or unnecessary resident information.'),
      ],
    )))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){
        if(!_form.currentState!.validate())return;
        Navigator.pop(context,<String,dynamic>{
          'p_title':_title.text.trim(),'p_category':_category,
          'p_severity':_severity,'p_description':_description.text.trim(),
        });
      },child:const Text('Save incident')),
    ],
  );
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.status});
  final String status;
  @override
  State<_ReasonDialog> createState()=>_ReasonDialogState();
}
class _ReasonDialogState extends State<_ReasonDialog>{
  final _form=GlobalKey<FormState>();
  final _reason=TextEditingController();
  @override
  void dispose(){_reason.dispose();super.dispose();}
  @override
  Widget build(BuildContext context)=>AlertDialog(
    title:Text('Change status to ${_label(widget.status)}'),
    content:SizedBox(width:440,child:SingleChildScrollView(child:Form(key:_form,child:Column(
      mainAxisSize:MainAxisSize.min,children:[
        const Text('This change and its reason will be recorded in the incident history.'),
        const SizedBox(height:12),
        TextFormField(controller:_reason,minLines:3,maxLines:5,maxLength:2000,
          decoration:const InputDecoration(labelText:'Reason',border:OutlineInputBorder()),
          validator:(v)=>(v?.trim().length??0)<5?'Enter at least 5 characters.':null),
      ],
    )))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){
        if(_form.currentState!.validate())Navigator.pop(context,_reason.text.trim());
      },child:const Text('Confirm status change')),
    ],
  );
}
