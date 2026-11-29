import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const _forest = Color(0xFF154E2E);
const _paper = Color(0xFFF5F8F4);

class _Organization {
  const _Organization(this.id, this.name, this.registered);
  final String id, name;
  final bool registered;
}
class _Resident {
  const _Resident(this.id, this.name, this.verified, this.active);
  final String id, name;
  final bool verified, active;
  bool get eligible => verified && active;
}
class _Assignment {
  _Assignment(this.org, this.resident, this.reference, this.reason, this.start);
  final _Organization org;
  final _Resident resident;
  final String reference, reason;
  final DateTime start;
  String status = 'Active';
  String endReason = '';
  DateTime? end;
}
const _orgs = [
  _Organization('DEMO-ORG-001', 'Community Volunteers', true),
  _Organization('DEMO-ORG-002', 'Youth Volunteers', true),
  _Organization('DEMO-ORG-003', 'Coastal Care Alliance', false),
  _Organization('DEMO-ORG-004', 'Community Wellness Network', false),
  _Organization('DEMO-ORG-008', 'Demo Public Service Unit', true),
];
final _residents = List.generate(12, (i) => _Resident('DEMO-${(i+1).toString().padLeft(3,'0')}', 'Demo Resident ${(i+1).toString().padLeft(2,'0')}', [0,5,6,8,10].contains(i), i != 5));

/// Isolated debug fixture; no live account permissions or database writes.
class AdminAssignmentsPreviewPage extends StatefulWidget {
  const AdminAssignmentsPreviewPage({super.key});
  @override
  State<AdminAssignmentsPreviewPage> createState() => _AdminAssignmentsPreviewPageState();
}
class _AdminAssignmentsPreviewPageState extends State<AdminAssignmentsPreviewPage> {
  final _search = TextEditingController();
  final List<_Assignment> _records = [];
  final List<String> _history = [];
  String _filter = 'All';
  bool _empty = false;
  @override
  void initState() { super.initState(); _seed(); }
  @override
  void dispose() { _search.dispose(); super.dispose(); }
  void _seed() {
    _records.clear(); _history.clear();
    _records.add(_Assignment(_orgs[0], _residents[0], 'SAMPLE-AUTH-001', 'Initial sample appointment', DateTime.now().subtract(const Duration(days: 30))));
    _records.add(_Assignment(_orgs[1], _residents[6], 'SAMPLE-AUTH-002', 'Previous sample appointment', DateTime.now().subtract(const Duration(days: 60)))..status = 'Revoked'..end = DateTime.now().subtract(const Duration(days: 5))..endReason = 'Sample term ended');
  }
  _Assignment? _current(_Organization org) {
    for (final a in _records) { if (a.org.id == org.id && a.status == 'Active') return a; }
    return null;
  }
  String _date(DateTime d) => d.toLocal().toString().substring(0,16);
  void _log(String text) => _history.insert(0, '${_date(DateTime.now())} · $text');
  Future<void> _appoint([_Organization? fixed]) async {
    _Organization? org = fixed;
    _Resident? resident;
    String reference = '', reason = '';
    bool confirmed = false;
    String? error;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
      final previous = org == null ? null : _current(org!);
      return AlertDialog(title: Text(previous == null ? 'Assign Organization Admin' : 'Replace Organization Admin'),
        content: SizedBox(width: 540, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('MOCK ONLY · No actual administrative privileges will change.'), const SizedBox(height: 16),
          DropdownButtonFormField<_Organization>(initialValue: org, isExpanded: true, decoration: const InputDecoration(labelText: 'Organization', border: OutlineInputBorder()), items: [for (final o in _orgs) DropdownMenuItem(value: o, child: Text('${o.name}${o.registered ? '' : ' · Not registered'}', overflow: TextOverflow.ellipsis))], onChanged: fixed != null ? null : (v) => update(() { org = v; confirmed = false; error = null; })),
          const SizedBox(height: 12),
          if (previous != null) Card(child: ListTile(leading: const Icon(Icons.info_outline), title: Text('Current admin: ${previous.resident.name}'), subtitle: const Text('Confirming replaces this assignment and retains its history.'))),
          DropdownButtonFormField<_Resident>(initialValue: resident, isExpanded: true, decoration: const InputDecoration(labelText: 'Resident', border: OutlineInputBorder()), items: [for (final r in _residents) DropdownMenuItem(value: r, child: Text('${r.name} · ${!r.active ? 'Restricted' : r.verified ? 'Tier 2' : 'Tier 1'}', overflow: TextOverflow.ellipsis))], onChanged: (v) => update(() { resident = v; confirmed = false; error = null; })),
          const SizedBox(height: 12),
          TextField(onChanged: (v) => reference = v, decoration: const InputDecoration(labelText: 'Sample authorization reference *', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(onChanged: (v) => reason = v, maxLines: 3, decoration: const InputDecoration(labelText: 'Appointment / replacement reason *', border: OutlineInputBorder())),
          CheckboxListTile(contentPadding: EdgeInsets.zero, value: confirmed, title: const Text('I reviewed the sample evidence of representative authority.'), onChanged: (v) => update(() => confirmed = v ?? false)),
          if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
        ]))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () {
          String? problem;
          if (org == null || !org!.registered) { problem = 'Select a registered organization.'; }
          else if (resident == null || !resident!.eligible) { problem = 'Select an active Tier 2 resident.'; }
          else if (_current(org!)?.resident.id == resident!.id) { problem = 'This resident is already the active administrator.'; }
          else if (reference.trim().isEmpty || reason.trim().isEmpty || !confirmed) { problem = 'Provide the authorization reference, reason and review confirmation.'; }
          if (problem != null) { update(() => error = problem); return; }
          setState(() {
            final old = _current(org!);
            if (old != null) { old.status = 'Replaced'; old.end = DateTime.now(); old.endReason = reason.trim(); }
            _records.add(_Assignment(org!, resident!, reference.trim(), reason.trim(), DateTime.now()));
            _log('${old == null ? 'Assigned' : 'Replaced administrator for'} ${org!.name} · ${resident!.name} · ${reason.trim()}');
            _filter = 'All'; _search.clear(); _empty = false;
          });
          Navigator.pop(ctx);
        }, child: Text(previous == null ? 'Confirm mock assignment' : 'Confirm mock replacement'))]);
    }));
  }
  Future<void> _revoke(_Assignment a) async {
    String reason = '';
    String? error;
    await showDialog<void>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(title: const Text('Revoke administrator assignment'), content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, children: [Text('${a.resident.name} · ${a.org.name}'), const Text('Only the sample organization assignment is removed. The resident account remains unchanged.'), const SizedBox(height: 12), TextField(onChanged: (v) => reason = v, maxLines: 3, decoration: const InputDecoration(labelText: 'Required reason', border: OutlineInputBorder())), if (error != null) Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error))])), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')), FilledButton(onPressed: () { if (reason.trim().isEmpty) { update(() => error = 'Enter a reason.'); return; } if (a.status != 'Active') { Navigator.pop(ctx); return; } setState(() { a.status = 'Revoked'; a.end = DateTime.now(); a.endReason = reason.trim(); _log('Revoked ${a.resident.name} · ${a.org.name} · ${a.endReason}'); }); Navigator.pop(ctx); }, child: const Text('Confirm mock revocation'))])));
  }
  void _details(_Assignment a) => showDialog<void>(context: context, builder: (ctx) => AlertDialog(title: Text(a.org.name), content: SizedBox(width: 460, child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [for (final e in <String,String>{'Representative':a.resident.name,'Resident ID':a.resident.id,'Organization ID':a.org.id,'Role':'Primary Organization Admin','Status':a.status,'Authorization reference':a.reference,'Appointment reason':a.reason,'Assigned at':_date(a.start),'Ended at':a.end == null ? '—' : _date(a.end!), 'End reason':a.endReason.isEmpty ? '—' : a.endReason}.entries) Padding(padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(e.key, style: Theme.of(ctx).textTheme.labelMedium), Text(e.value)]))]))), actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]));
  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) return const Center(child: Text('Development preview unavailable.'));
    final rows = _records.where((a) => (_filter == 'All' || a.status == _filter) && '${a.org.name} ${a.org.id} ${a.resident.name} ${a.resident.id}'.toLowerCase().contains(_search.text.trim().toLowerCase())).toList().reversed.toList();
    final unassigned = _empty ? <_Organization>[] : _orgs.where((o) => o.registered && _current(o) == null).toList();
    return Material(color: _paper, child: ListView(padding: const EdgeInsets.all(24), children: [
      const Text('KAISA / ORGANIZATION MANAGEMENT', style: TextStyle(fontSize: 11, letterSpacing: 1, fontWeight: FontWeight.w700, color: _forest)),
      const SizedBox(height: 8),
      Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [const Text('Admin Assignments', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: _forest)), FilledButton.icon(onPressed: () => _appoint(), icon: const Icon(Icons.person_add_alt_1), label: const Text('Assign administrator'))]),
      const Text('Manage authorized organization representatives and leadership transitions.'), const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(12), child: Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [const Icon(Icons.science_outlined, color: _forest), const Text('Mock data · No live permission changes'), TextButton(onPressed: () => setState(() { _seed(); _empty = false; _search.clear(); _filter = 'All'; }), child: const Text('Reset samples')), TextButton(onPressed: () => setState(() { _records.clear(); _history.clear(); _empty = true; _search.clear(); _filter = 'All'; }), child: const Text('Test empty state'))]))),
      Wrap(spacing: 12, runSpacing: 12, children: [for (final entry in <String,int>{'Active assignments':_records.where((a) => a.status == 'Active').length,'Unassigned organizations':unassigned.length,'Replaced':_records.where((a) => a.status == 'Replaced').length,'Revoked':_records.where((a) => a.status == 'Revoked').length}.entries) SizedBox(width: 185, child: Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(entry.key), Text('${entry.value}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: _forest))]))))]),
      const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Organizations awaiting assignment', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), if (unassigned.isEmpty) const Padding(padding: EdgeInsets.all(12), child: Text('No sample organizations awaiting assignment.')), for (final o in unassigned) ListTile(title: Text(o.name), subtitle: Text(o.id), trailing: TextButton(onPressed: () => _appoint(o), child: const Text('Assign')))]))),
      const SizedBox(height: 16),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Assignment directory', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)), const SizedBox(height: 12), TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search resident or organization', border: OutlineInputBorder())), const SizedBox(height: 12), Wrap(spacing: 8, children: [for (final s in ['All','Active','Replaced','Revoked']) ChoiceChip(label: Text(s), selected: _filter == s, onSelected: (_) => setState(() => _filter = s))]), if (rows.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No matching assignments.'))), for (final a in rows) ...[const Divider(), ListTile(contentPadding: EdgeInsets.zero, leading: const CircleAvatar(child: Icon(Icons.admin_panel_settings_outlined)), title: Text(a.org.name), subtitle: Text('${a.resident.name} · ${a.status}\n${_date(a.start)}'), isThreeLine: true, onTap: () => _details(a)), Wrap(spacing: 8, children: [TextButton(onPressed: () => _details(a), child: const Text('View details')), if (a.status == 'Active') ...[OutlinedButton(onPressed: () => _appoint(a.org), child: const Text('Replace')), TextButton(onPressed: () => _revoke(a), child: const Text('Revoke'))]])]]))),
      const SizedBox(height: 16), Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Mock assignment activity', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)), if (_history.isEmpty) const Text('No simulated changes yet.'), for (final log in _history) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(log))]))),
    ]));
  }
}
