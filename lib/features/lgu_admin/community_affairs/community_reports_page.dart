import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'community_analytics_charts.dart';
import 'community_analytics_export.dart';

class VerificationReportsPage extends StatefulWidget {
  const VerificationReportsPage({super.key});
  @override
  State<VerificationReportsPage> createState() => _VerificationReportsPageState();
}
class _VerificationReportsPageState extends State<VerificationReportsPage> {
  static const forest = Color(0xFF00492C);
  static const paper = Color(0xFFF7F9F6);
  static DateTime get _today {
    final t = DateTime.now().toUtc().add(const Duration(hours: 8));
    return DateTime(t.year,t.month,t.day);
  }
  DateTimeRange _range = DateTimeRange(start: _today.subtract(const Duration(days: 89)), end: _today);
  String? _barangay, _category;
  Map<String,dynamic>? _report;
  bool _loading = true, _exporting = false;
  String? _error;
  int _request = 0;
  String _tab = 'Overview';
  static const _tabs = ['Overview','Residents','Organizations','Activity'];
  String _day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final token = ++_request;
    setState(() { _loading=true; _error=null; _report=null; });
    try {
      final result = await Supabase.instance.client.rpc('kaisa_community_report',params:{'p_from':_day(_range.start),'p_to':_day(_range.end),'p_barangay':_barangay,'p_category':_category});
      if (!mounted || token != _request) return;
      setState(() { _report=Map<String,dynamic>.from(result as Map); _loading=false; });
    } catch(e) {
      debugPrint('Community report: $e');
      if (!mounted || token != _request) return;
      setState(() { _error='Unable to retrieve reports. Check your connection and administrator access.'; _loading=false; });
    }
  }
  Future<void> _chooseDates() async {
    final chosen = await showDateRangePicker(context: context, firstDate: DateTime(2000), lastDate: _today, initialDateRange: _range, builder: (context, child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 580, maxHeight: 720), child: child!)));
    if (!mounted || chosen==null) return;
    if (chosen.end.difference(chosen.start).inDays>366) { _message('Choose a range of at most 367 days.'); return; }
    setState(()=>_range=chosen); await _load();
  }
  void _message(String message) { if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message))); }
  Future<void> _export(bool pdf) async {
    final report=_report;
    if(report==null || _exporting || _loading) return;
    setState(()=>_exporting=true);
    try {
      if(pdf) { await CommunityReportExport.pdf(report); } else { await CommunityReportExport.csv(report); }
      _message('Export request completed. Check your downloads.');
    } catch(e) { debugPrint('Report export: $e'); _message('Export failed. Please try again.'); }
    finally { if(mounted) setState(()=>_exporting=false); }
  }
  Widget _filter(String title,String? value,List<String> options,ValueChanged<String?> change) => SizedBox(width:220,child:DropdownButtonFormField<String>(
    key:ValueKey('$title:$value'), initialValue: options.contains(value)?value:null, isExpanded:true,
    decoration:InputDecoration(labelText:title,border:const OutlineInputBorder(),isDense:true),
    items:[const DropdownMenuItem<String>(value:null,child:Text('All')),for(final option in options) DropdownMenuItem(value:option,child:Text(option,overflow:TextOverflow.ellipsis))],onChanged:change));
  Widget _grid(List<Widget> children, {double minimum=320}) => LayoutBuilder(builder:(_,c){
    final columns=(c.maxWidth/minimum).floor().clamp(1,2).toInt();
    final width=(c.maxWidth-(columns-1)*12)/columns;
    return Wrap(spacing:12,runSpacing:12,children:[for(final child in children) SizedBox(width:width,child:child)]);
  });
  String _snapshot(dynamic raw) {
    final t=DateTime.tryParse('$raw')?.toUtc().add(const Duration(hours:8));
    return t==null?'Unavailable':'${_day(t)} ${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}';
  }
  Widget _heading(String title,String detail) => Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:const TextStyle(fontSize:19,fontWeight:FontWeight.w800,color:forest)),const SizedBox(height:5),Text(detail,style:const TextStyle(fontSize:12,color:Colors.black54))]);
  Widget _metric(String title,dynamic value) => Card(color:Colors.white,margin:EdgeInsets.zero,child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$value',style:const TextStyle(fontSize:30,color:forest,fontWeight:FontWeight.w800)),Text(title,style:const TextStyle(fontWeight:FontWeight.w600))])));
  @override
  Widget build(BuildContext context) {
    final report=_report;
    final rows=(report?['groups'] as List? ?? []).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
    final metrics=Map<String,dynamic>.from(report?['metrics'] as Map? ?? {});
    final sections = switch (_tab) {
      'Residents' => ['Resident tiers','Barangay distribution','New resident profiles by month'],
      'Organizations' => ['Publication status','Representative coverage','Organization categories','New organizations by month'],
      'Activity' => ['Administrative activity'],
      _ => ['Resident tiers','Representative coverage','New resident profiles by month','New organizations by month'],
    };
    final current = switch (_tab) {
      'Residents' => ['Resident profiles','Tier 2 residents'],
      'Organizations' => ['Registered organizations','Organizations with assigned admin'],
      'Activity' => <String>[],
      _ => ['Resident profiles','Tier 2 residents','Registered organizations','Organizations with assigned admin'],
    };
    final period = switch (_tab) {
      'Residents' => ['New resident profiles in period'],
      'Organizations' => ['New organizations in period'],
      'Activity' => <String>[],
      _ => ['New resident profiles in period','New organizations in period'],
    };
    return ColoredBox(color:paper,child:ListView(padding:const EdgeInsets.all(20),children:[Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:1260),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Container(width:double.infinity,padding:const EdgeInsets.all(24),decoration:BoxDecoration(color:forest,borderRadius:BorderRadius.circular(20)),child:const Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('KAISA / COMMUNITY AFFAIRS / GOVERNANCE',style:TextStyle(color:Color(0xFFFBBA16),fontWeight:FontWeight.w700,fontSize:11)),SizedBox(height:10),Text('Reports & Analytics',style:TextStyle(color:Colors.white,fontSize:28,fontWeight:FontWeight.w800)),SizedBox(height:8),Text('Resident profiles, organization registry and recorded administrative activity.',style:TextStyle(color:Colors.white70))])),
      const SizedBox(height:16),
      Card(color:Colors.white,child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Wrap(spacing:12,runSpacing:12,crossAxisAlignment:WrapCrossAlignment.center,children:[
          PopupMenuButton<int>(enabled:!_loading&&!_exporting,tooltip:'Quick date presets',onSelected:(days){setState(()=>_range=DateTimeRange(start:_today.subtract(Duration(days:days-1)),end:_today));_load();},itemBuilder:(_)=>[for(final days in [7,30,90,365]) PopupMenuItem(value:days,child:Text('Last $days days'))],child:const Padding(padding:EdgeInsets.all(10),child:Text('Quick ranges ▾'))),
          OutlinedButton.icon(onPressed:_loading||_exporting?null:_chooseDates,icon:const Icon(Icons.date_range),label:Text('${_day(_range.start)} - ${_day(_range.end)}')),
          if(report!=null) _filter('Resident barangay',_barangay,List<String>.from(report['barangays'] as List),(v){if(_exporting)return;setState(()=>_barangay=v);_load();}),
          if(report!=null) _filter('Organization category',_category,List<String>.from(report['categories'] as List),(v){if(_exporting)return;setState(()=>_category=v);_load();}),
          TextButton(onPressed:_loading||_exporting?null:(){setState((){_barangay=null;_category=null;_range=DateTimeRange(start:_today.subtract(const Duration(days:89)),end:_today);});_load();},child:const Text('Reset')),
          IconButton(onPressed:_loading||_exporting?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh live data'),
        ]),const SizedBox(height:10),const Text('Current totals are snapshots. Dates filter new records and activity only (Philippine time). Barangay applies to residents; category applies to organizations. Activity is citywide.',style:TextStyle(fontSize:12,color:Colors.black54)),
      ]))),
      const SizedBox(height:16),
      if(_loading) const Center(child:Padding(padding:EdgeInsets.all(32),child:CircularProgressIndicator()))
      else if(_error!=null) Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(children:[Text(_error!),TextButton(onPressed:_load,child:const Text('Retry'))])))
      else if(report!=null) ...[
        Text('Updated: ${_snapshot(report['generated_at'])} (PHT)',style:const TextStyle(fontSize:12,color:Colors.black54)),const SizedBox(height:12),
        Wrap(spacing:8,runSpacing:8,children:[for(final tab in _tabs) ChoiceChip(label:Text(tab),selected:_tab==tab,onSelected:(_)=>setState(()=>_tab=tab))]),
        const SizedBox(height:20),
        if(current.isNotEmpty) ...[
          _heading('Current snapshot','Current records matching the barangay and category filters, regardless of date range.'),
          const SizedBox(height:12),
          _grid([for(final key in current) _metric(key,metrics[key])],minimum:240),
          const SizedBox(height:20),
        ],
        _heading('Reporting period','${_day(_range.start)} to ${_day(_range.end)} • Philippine time'),
        const SizedBox(height:12),
        if(period.isNotEmpty) _grid([for(final key in period) _metric(key,metrics[key])],minimum:240),
        if(_tab=='Activity') _metric('Recorded administrative actions',rows.where((r)=>r['section']=='Administrative activity').fold<int>(0,(n,r)=>n+(r['count'] as num).toInt())),
        const SizedBox(height:20),
        _grid([for(final section in sections) CommunityAggregateChart(title:section,rows:rows.where((r)=>r['section']==section).toList())]),const SizedBox(height:18),
        Card(color:Colors.white,child:Padding(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Export current report',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),const SizedBox(height:8),const Text('Exports include ALL report sections for the selected filters, regardless of the active tab. Aggregate counts only.'),const SizedBox(height:12),Wrap(spacing:12,runSpacing:8,children:[OutlinedButton.icon(onPressed:_exporting?null:()=>_export(false),icon:const Icon(Icons.download),label:const Text('Export CSV')),FilledButton.icon(onPressed:_exporting?null:()=>_export(true),icon:const Icon(Icons.picture_as_pdf),label:const Text('Export PDF'))]),if(_exporting) const LinearProgressIndicator()]))),
        const SizedBox(height:12),const Text('Tier 2 is based on current entitlements. Representative coverage counts organizations with an approved Admin membership, including unpublished organizations. Historical verification outcomes are not included until the live review workflow is available. Activity counts are recorded actions, not unique organizations.',style:TextStyle(fontSize:12,color:Colors.black54)),
      ],
    ]))) ]));
  }
}
