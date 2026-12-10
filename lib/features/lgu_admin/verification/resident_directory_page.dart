import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _forest = Color(0xFF154E2E);
const _paper = Color(0xFFF5F8F4);
typedef _Row = Map<String, dynamic>;
class ResidentDirectoryPage extends StatefulWidget {
  const ResidentDirectoryPage({super.key, this.previewOnly = false});
  final bool previewOnly;
  @override
  State<ResidentDirectoryPage> createState() => _ResidentDirectoryPageState();
}
class _ResidentDirectoryPageState extends State<ResidentDirectoryPage> {
  final _search = TextEditingController();
  List<_Row> _records = [];
  bool _loading = true;
  String? _error;
  String _tier = 'All';
  int _page = 0;
  static const _size = 10;
  @override
  void initState() { super.initState(); if (!widget.previewOnly) _load(); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }
  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final data = await Supabase.instance.client.rpc('kaisa_community_resident_directory');
      final rows = (data as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
      if (!mounted) return;
      setState(() { _records = rows; _page = 0; });
    } catch (e) {
      if (mounted) setState(() => _error = e is PostgrestException ? e.message : 'Unable to retrieve resident records.');
    } finally { if (mounted) setState(() => _loading = false); }
  }
  String _value(_Row r,String key) => '${r[key] ?? 'Not provided'}';
  Future<void> _details(_Row r) => showDialog<void>(context: context,builder:(ctx)=>AlertDialog(title:Text(_value(r,'name')),content:SizedBox(width:560,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    for(final item in [('Account ID','id'),('Email','email'),('Barangay','barangay'),('Access tier','tier'),('Identity application','verification'),('Account status','account'),('Profile completed','profile_completed')]) ListTile(contentPadding:EdgeInsets.zero,title:Text(item.$1),subtitle:Text(_value(r,item.$2))),
    const Divider(),const Text('Approved organization memberships',style:TextStyle(fontWeight:FontWeight.bold)),
    if((r['memberships'] as List).isEmpty) const Text('No approved memberships.'),
    for(final m in r['memberships'] as List) ListTile(contentPadding:EdgeInsets.zero,title:Text('${m['name']}'),subtitle:Text('${m['role']} · ${m['status']}')),
    const Text('Access tier and identity application status are separate. Test entitlements are not evidence of identity review.'),
  ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
  Widget _stat(String label,int n)=>SizedBox(width:210,child:Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$n',style:const TextStyle(fontSize:26,fontWeight:FontWeight.bold,color:_forest)),Text(label)]))));
  @override
  Widget build(BuildContext context) {
    if(widget.previewOnly) return const Center(child:Text('Open the authorized Community Affairs workspace.'));
    final q=_search.text.trim().toLowerCase();
    final rows=_records.where((r)=>(_tier=='All'||'${r['tier']}'==_tier)&&['name','email','id','barangay'].any((k)=>_value(r,k).toLowerCase().contains(q))).toList();
    final pages=rows.isEmpty?1:(rows.length/_size).ceil();
    final page=_page.clamp(0,pages-1).toInt();
    return Material(color:_paper,child:ListView(padding:const EdgeInsets.all(24),children:[
      const Text('KAISA / RESIDENT MANAGEMENT',style:TextStyle(color:_forest,fontWeight:FontWeight.w600,fontSize:12)),
      Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,children:[const Text('Resident Directory',style:TextStyle(fontSize:28,color:_forest,fontWeight:FontWeight.bold)),OutlinedButton.icon(onPressed:_loading?null:_load,icon:const Icon(Icons.refresh),label:const Text('Refresh'))]),
      const Text('Review actual accounts, access tiers and organization affiliations.'),const SizedBox(height:16),
      if(_loading) const LinearProgressIndicator() else if(_error!=null) Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(children:[Text(_error!),TextButton(onPressed:_load,child:const Text('Retry'))]))) else ...[
        Wrap(spacing:8,runSpacing:8,children:[_stat('Resident accounts',_records.length),_stat('Tier 1',_records.where((r)=>r['tier']==1).length),_stat('Tier 2',_records.where((r)=>r['tier']==2).length),_stat('Incomplete profiles',_records.where((r)=>r['profile_completed']!=true).length)]),
        const SizedBox(height:12),Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          TextField(controller:_search,onChanged:(_)=>setState(()=>_page=0),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),hintText:'Search name, email, ID or barangay',border:OutlineInputBorder())),const SizedBox(height:12),
          Wrap(spacing:8,children:[for(final t in ['All','1','2']) ChoiceChip(label:Text(t=='All'?'All accounts':'Tier $t'),selected:_tier==t,onSelected:(_)=>setState((){_tier=t;_page=0;}))]),
          Text('${rows.length} matching accounts'),if(rows.isEmpty) const Padding(padding:EdgeInsets.all(16),child:Text('No matching resident accounts.')),
          for(final r in rows.skip(page*_size).take(_size)) ...[const Divider(),ListTile(contentPadding:EdgeInsets.zero,leading:const CircleAvatar(child:Icon(Icons.person_outline)),title:Text(_value(r,'name')),subtitle:Text('${_value(r,'email')}\nTier ${r['tier']} · ${r['account']} · ${r['profile_completed']==true?'Profile complete':'Profile incomplete'}'),isThreeLine:true,trailing:const Icon(Icons.chevron_right),onTap:()=>_details(r))],
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[IconButton(onPressed:page==0?null:()=>setState(()=>_page=page-1),icon:const Icon(Icons.chevron_left)),Text('Page ${page+1} of $pages'),IconButton(onPressed:page+1>=pages?null:()=>setState(()=>_page=page+1),icon:const Icon(Icons.chevron_right))]),
        ]))),
      ],
    ]));
  }
}
